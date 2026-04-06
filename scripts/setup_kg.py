"""Build a .kgl pack from profile data.

Idempotent — always rebuilds from scratch to avoid duplicates.

Usage:
    uv run python scripts/setup_kg.py
    make setup-kg
"""

from pathlib import Path

from backend.config import settings
from backend.data.graph_builder import build_graph


def main() -> None:
    # Build graph from profile data
    graph = build_graph(settings.data_dir)

    # Save as .kgl pack
    packs_dir = Path(settings.packs_dir)
    packs_dir.mkdir(parents=True, exist_ok=True)
    pack_path = packs_dir / "zekra.kgl"
    graph.save(str(pack_path))

    print(f"Pack saved to {pack_path}")
    print(graph.describe())


if __name__ == "__main__":
    main()
