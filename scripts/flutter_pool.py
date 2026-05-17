"""Spawn N isolated Flutter instances for parallel scenario probes.

Each instance:
  - Has its own ObjectBox dir (`/tmp/zekra-pool/instance_<N>/objectbox/`),
    so concurrent writes don't corrupt the shared production store.
  - Skips Gemma init (`ZEKRA_NO_GEMMA=1`) since the HF probe doesn't need
    on-device inference. Boots in ~30s instead of ~5 min.
  - Gets its own DDS port (Flutter assigns) and its own log file.

Workers acquire/release instances via a thread-safe queue. Per-scenario
isolation = wipe + pre_setup runs against the worker's instance, no cross-
worker interference.

This relies on `flutter/lib/main.dart` honoring ZEKRA_OBJECTBOX_DIR and
ZEKRA_NO_GEMMA env vars (added 2026-05-09).
"""

from __future__ import annotations

import dataclasses
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from queue import Queue

import websocket

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
from macos_chat_harness import Vm, connect  # noqa: E402

POOL_DIR = Path("/tmp/zekra-pool")
DDS_REGEX = re.compile(r"Dart VM Service on macOS is available at: (http://127\.0\.0\.1:\d+/[A-Za-z0-9_=\-]+/)")


@dataclasses.dataclass
class FlutterInstance:
    idx: int
    proc: subprocess.Popen
    log_path: Path
    store_dir: Path
    ws_url: str
    vm: Vm


class FlutterPool:
    """Pool of isolated `flutter run` instances. Use as a context manager so
    the child processes get cleaned up on exit (otherwise they keep running
    after the script does)."""

    def __init__(self, n: int, flutter_dir: Path | None = None,
                 base_dir: Path = POOL_DIR,
                 seed_profiles: list[str] | None = None):
        """
        seed_profiles — one profile name per instance (or None to skip
            seeding). When set, the pool writes the name to
            `<instance_dir>/zekra-pool-profile.txt` BEFORE spawning so
            main.dart's `_readSeedProfileFile()` picks it up at startup
            (and via the env-var fallback we also set ZEKRA_SEED_POOL).
        """
        self.n = n
        self.flutter_dir = flutter_dir or (REPO_ROOT / "flutter")
        self.base_dir = base_dir
        self.seed_profiles = seed_profiles or []
        self.instances: list[FlutterInstance] = []
        self.queue: Queue[FlutterInstance] = Queue()

    def __enter__(self) -> "FlutterPool":
        self.start()
        return self

    def __exit__(self, *exc):
        self.stop()

    def start(self) -> None:
        # Wipe prior pool dirs so we don't inherit stale ObjectBox state.
        if self.base_dir.exists():
            shutil.rmtree(self.base_dir)
        self.base_dir.mkdir(parents=True, exist_ok=True)

        # xcodebuild can't tolerate two concurrent builds in the same flutter
        # dir (build.db is locked). Spawn instance 0 first, wait until it has
        # FULLY built and is mid-launch, THEN spawn the rest in parallel so they
        # reuse the warm build cache without contending.
        spawn_descriptors: list[tuple[int, Path, Path, str]] = []
        for i in range(self.n):
            inst_dir = self.base_dir / f"instance_{i:02d}"
            store_dir = inst_dir / "objectbox"
            log_path = inst_dir / "run.log"
            inst_dir.mkdir(parents=True, exist_ok=True)
            store_dir.mkdir(parents=True, exist_ok=True)
            log_path.write_text("")
            # Per-instance seed file at <instance_dir>/zekra-pool-profile.txt
            # — main.dart's `_readSeedProfileFile()` resolves this via the
            # `<ZEKRA_OBJECTBOX_DIR>/../zekra-pool-profile.txt` fallback the
            # macOS agent added.
            profile = (
                self.seed_profiles[i]
                if i < len(self.seed_profiles)
                else ""
            )
            if profile:
                (inst_dir / "zekra-pool-profile.txt").write_text(profile)
            spawn_descriptors.append((i, log_path, store_dir, profile))

        spawned: list[tuple[int, subprocess.Popen, Path, Path]] = []

        def _spawn(i: int, log_path: Path, store_dir: Path, profile: str) -> tuple[int, subprocess.Popen, Path, Path]:
            env = os.environ.copy()
            # flutter_gemma 0.15.1 added macOS Metal support, so each pool
            # instance can load its own Gemma 4 process now. Only set
            # ZEKRA_NO_GEMMA=1 if explicitly requested (legacy non-LLM probes).
            if os.environ.get("ZEKRA_POOL_NO_GEMMA") == "1":
                env["ZEKRA_NO_GEMMA"] = "1"
            env["ZEKRA_OBJECTBOX_DIR"] = str(store_dir)
            if profile:
                env["ZEKRA_SEED_POOL"] = profile
            # Per-instance model bundle: ZEKRA_POOL_MODELS is a comma-separated
            # list of absolute .litertlm paths, one per instance (in order).
            # Lets us test multiple exports in parallel without symlink games.
            models_env = os.environ.get("ZEKRA_POOL_MODELS", "")
            if models_env:
                models = [m.strip() for m in models_env.split(",") if m.strip()]
                if i < len(models):
                    env["ZEKRA_MODEL_PATH"] = models[i]
            # --no-hot looked like a fix for the "Lost connection to device"
            # crashes, but it strips the Dart compilation service that we
            # need for DDS evaluate-from-source. Reverted 2026-05-15.
            cmd = ["flutter", "run", "-d", "macos", "--debug"]
            log_fh = open(log_path, "wb")
            proc = subprocess.Popen(
                cmd, cwd=str(self.flutter_dir), env=env,
                stdout=log_fh, stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL, start_new_session=True,
            )
            print(f"[pool] spawned instance {i} (pid {proc.pid})", flush=True)
            return (i, proc, log_path, store_dir)

        # Spawn instances sequentially: each waits for its build phase to
        # clear before the next one starts. xcodebuild's build.db lock is
        # held during EVERY flutter run's build verification, even with cache
        # warm — so concurrent spawns hit the lock even after the first.
        # With cache warm, subsequent builds are ~5-10s each; cost is amortized.
        for (i, lp, sd, profile) in spawn_descriptors:
            spawned.append(_spawn(i, lp, sd, profile))
            # Each instance has to clear xcodebuild before the next can start.
            self._wait_for_build_complete(i, lp, timeout_s=240)

        # Wait for all DDS URLs (instance 0 might still be in launch phase).
        with ThreadPoolExecutor(max_workers=max(2, self.n)) as ex:
            futures = {
                ex.submit(self._wait_and_connect, i, proc, log_path, store_dir): i
                for i, proc, log_path, store_dir in spawned
            }
            for fut in as_completed(futures):
                try:
                    inst = fut.result()
                    self.instances.append(inst)
                    self.queue.put(inst)
                except Exception as exc:
                    print(f"[pool] WARN instance startup failed: {exc}", flush=True)

        self.instances.sort(key=lambda x: x.idx)
        print(f"[pool] {len(self.instances)}/{self.n} instances ready", flush=True)
        if not self.instances:
            raise RuntimeError("no Flutter instances came up")

    def _wait_for_build_complete(self, idx: int, log_path: Path, timeout_s: int = 240) -> None:
        """Block until xcodebuild has finished for this instance — marker is
        the 'Built build/macos/...zekra.app' line. Until then, build.db is
        locked and any concurrent flutter run will fail."""
        deadline = time.time() + timeout_s
        marker = "Built build/macos/Build/Products/Debug/zekra.app"
        while time.time() < deadline:
            text = log_path.read_text(errors="ignore")
            if marker in text:
                print(f"[pool] instance {idx} build complete; safe to spawn rest", flush=True)
                return
            if "BUILD FAILED" in text or "Error: Build process failed" in text:
                raise RuntimeError(f"instance {idx} build failed; check {log_path}")
            time.sleep(2)
        raise TimeoutError(f"instance {idx} build didn't complete in {timeout_s}s; check {log_path}")

    def _wait_and_connect(self, idx: int, proc: subprocess.Popen,
                          log_path: Path, store_dir: Path,
                          timeout_s: int = 240) -> FlutterInstance:
        ws_url = self._wait_for_dds(idx, log_path, timeout_s)
        vm = connect(ws_url=ws_url)
        return FlutterInstance(idx=idx, proc=proc, log_path=log_path,
                               store_dir=store_dir, ws_url=ws_url, vm=vm)

    def _wait_for_dds(self, idx: int, log_path: Path, timeout_s: int) -> str:
        deadline = time.time() + timeout_s
        while time.time() < deadline:
            text = log_path.read_text(errors="ignore")
            m = DDS_REGEX.search(text)
            if m:
                http_url = m.group(1)
                ws_url = http_url.replace("http://", "ws://") + "ws"
                print(f"[pool] instance {idx} DDS up: {ws_url}", flush=True)
                return ws_url
            if "BUILD FAILED" in text or "Error: Build process failed" in text:
                raise RuntimeError(f"instance {idx} build failed; check {log_path}")
            time.sleep(2)
        raise TimeoutError(f"instance {idx} no DDS in {timeout_s}s; check {log_path}")

    def acquire(self) -> FlutterInstance:
        """Block until a free instance is available."""
        return self.queue.get()

    def release(self, inst: FlutterInstance) -> None:
        self.queue.put(inst)

    def stop(self) -> None:
        for inst in self.instances:
            try:
                # Kill the whole process group — flutter run forks children.
                os.killpg(os.getpgid(inst.proc.pid), signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
        # Give them a moment to exit gracefully.
        time.sleep(2)
        for inst in self.instances:
            try:
                if inst.proc.poll() is None:
                    os.killpg(os.getpgid(inst.proc.pid), signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
        # Also kill any stray zekra.app instances bound to our env vars.
        # (Best-effort — pkill matches by command line.)
        try:
            subprocess.run(["pkill", "-f", "zekra.app"], check=False)
        except FileNotFoundError:
            pass
        print(f"[pool] stopped {self.n} instances", flush=True)


def _smoke_test():
    """Quick sanity check: spawn N instances, evaluate `objectboxStore.toString()`
    against each, print results, shut down."""
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 2
    print(f"[smoke] spawning pool of {n}...", flush=True)
    with FlutterPool(n=n) as pool:
        for inst in pool.instances:
            res = inst.vm.evaluate("buildZekraTools().length.toString()")
            tools_count = res.get("result", {}).get("valueAsString", "?")
            res = inst.vm.evaluate("appDocumentsPath")
            docs = res.get("result", {}).get("valueAsString", "?")
            print(f"[smoke] instance {inst.idx}: tools={tools_count}, "
                  f"appDocsPath={docs}, store={inst.store_dir}", flush=True)


if __name__ == "__main__":
    _smoke_test()
