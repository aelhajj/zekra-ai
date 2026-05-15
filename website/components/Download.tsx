"use client";
import { motion } from "framer-motion";
import { Github, Download as DLIcon } from "lucide-react";

const GITHUB_URL = "https://github.com/aelhajj/zekra-ai";
const APK_URL = "https://github.com/aelhajj/zekra-ai/releases";

export function Download() {
  return (
    <section id="download" className="relative overflow-hidden bg-ink-900 py-28">
      <div
        aria-hidden
        className="absolute inset-0 -z-10 opacity-70"
        style={{
          backgroundImage:
            "radial-gradient(ellipse 60% 50% at 50% 0%, rgba(124,77,193,0.35), transparent 70%), radial-gradient(ellipse 80% 40% at 50% 100%, rgba(200,150,255,0.10), transparent 70%)",
        }}
      />

      <div className="mx-auto max-w-5xl px-6 text-center lg:px-10">
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true }}
          transition={{ duration: 0.7 }}
        >
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">Try it</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl lg:text-6xl">
            Carry the memory in your pocket.
          </h2>
          <p className="mx-auto mt-5 max-w-xl text-cream/70">
            Zekra is open source and available now for Android. iOS and Play Store distribution
            are coming next. Free, forever, for every family who needs it.
          </p>
        </motion.div>

        <div className="mx-auto mt-12 grid max-w-4xl gap-4 sm:grid-cols-3">
          {/* Android - available */}
          <motion.a
            href={APK_URL}
            target="_blank"
            rel="noreferrer"
            initial={{ opacity: 0, y: 20 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true }}
            transition={{ duration: 0.5, delay: 0 }}
            className="group relative flex flex-col items-start gap-3 overflow-hidden rounded-3xl border border-zekra-300/30 bg-gradient-to-br from-zekra-500/20 to-fuchsia-500/10 p-6 text-left transition hover:border-zekra-300/60"
          >
            <span className="absolute right-3 top-3 rounded-full bg-emerald-500/20 px-2 py-0.5 text-[10px] font-semibold text-emerald-300">
              available
            </span>
            <div className="flex items-center gap-3">
              <AndroidIcon className="h-9 w-9 text-emerald-300" />
              <div>
                <div className="text-[11px] uppercase tracking-wider text-cream/60">Download for</div>
                <div className="font-display text-2xl font-semibold text-cream">Android</div>
              </div>
            </div>
            <div className="mt-1 text-sm text-cream/70">Get the latest APK from GitHub Releases.</div>
            <div className="mt-auto inline-flex items-center gap-2 text-sm font-semibold text-zekra-200 transition group-hover:text-cream">
              <DLIcon className="h-4 w-4" /> Download APK →
            </div>
          </motion.a>

          {/* Play Store - coming soon */}
          <ComingSoonCard
            icon={<PlayIcon className="h-9 w-9 text-cream/80" />}
            label="Coming to"
            title="Play Store"
            note="Submission in progress."
            delay={0.1}
          />

          {/* App Store - coming soon */}
          <ComingSoonCard
            icon={<AppleIcon className="h-9 w-9 text-cream/80" />}
            label="Coming to"
            title="App Store"
            note="iOS build planned."
            delay={0.2}
          />
        </div>

        <motion.a
          href={GITHUB_URL}
          target="_blank"
          rel="noreferrer"
          initial={{ opacity: 0 }}
          whileInView={{ opacity: 1 }}
          viewport={{ once: true }}
          transition={{ duration: 0.6, delay: 0.3 }}
          className="mt-10 inline-flex items-center gap-2 rounded-full border border-white/15 bg-white/5 px-5 py-2.5 text-sm font-medium text-cream backdrop-blur transition hover:bg-white/10"
        >
          <Github className="h-4 w-4" /> Browse the code on GitHub
        </motion.a>

        <p className="mx-auto mt-6 max-w-md text-xs text-cream/40">
          Side-loading on Android: enable "Install unknown apps" for your browser, then open
          the downloaded .apk. The app needs camera + notifications.
        </p>
      </div>
    </section>
  );
}

function ComingSoonCard({
  icon, label, title, note, delay,
}: { icon: React.ReactNode; label: string; title: string; note: string; delay: number }) {
  return (
    <motion.div
      initial={{ opacity: 0, y: 20 }}
      whileInView={{ opacity: 1, y: 0 }}
      viewport={{ once: true }}
      transition={{ duration: 0.5, delay }}
      className="relative flex flex-col items-start gap-3 overflow-hidden rounded-3xl border border-white/10 bg-white/[0.03] p-6 text-left opacity-90"
    >
      <span className="absolute right-3 top-3 rounded-full bg-amber-500/20 px-2 py-0.5 text-[10px] font-semibold text-amber-300">
        coming soon
      </span>
      <div className="flex items-center gap-3">
        {icon}
        <div>
          <div className="text-[11px] uppercase tracking-wider text-cream/60">{label}</div>
          <div className="font-display text-2xl font-semibold text-cream">{title}</div>
        </div>
      </div>
      <div className="mt-1 text-sm text-cream/60">{note}</div>
      <div className="mt-auto text-sm text-cream/40">stay tuned</div>
    </motion.div>
  );
}

function AndroidIcon(props: React.SVGProps<SVGSVGElement>) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" {...props}>
      <path d="M17.523 15.341A1.31 1.31 0 1018.835 14.03a1.31 1.31 0 00-1.312 1.311m-11.046 0A1.31 1.31 0 105.165 14.03a1.31 1.31 0 001.312 1.311m11.273-6.937l1.745-3.023a.363.363 0 00-.629-.362l-1.766 3.058A10.97 10.97 0 0012 7.05c-1.508 0-2.93.31-4.1.978L6.134 4.97a.363.363 0 00-.628.362L7.25 8.355C4.193 9.971 2 13.029 2 16.668c0 .247.018.49.05.728h19.9c.032-.238.05-.481.05-.728 0-3.639-2.193-6.697-5.25-8.313" />
    </svg>
  );
}
function AppleIcon(props: React.SVGProps<SVGSVGElement>) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" {...props}>
      <path d="M17.05 20.28c-.98.95-2.05.8-3.08.35-1.09-.46-2.09-.48-3.24 0-1.44.62-2.2.44-3.06-.35C2.79 15.25 3.51 7.59 9.05 7.31c1.35.07 2.29.74 3.08.8 1.18-.24 2.31-.93 3.57-.84 1.51.12 2.65.72 3.4 1.8-3.12 1.87-2.38 5.98.48 7.13-.57 1.5-1.31 2.99-2.54 4.08zM12.03 7.25c-.15-2.23 1.66-4.07 3.74-4.25.29 2.58-2.34 4.5-3.74 4.25z" />
    </svg>
  );
}
function PlayIcon(props: React.SVGProps<SVGSVGElement>) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" {...props}>
      <path d="M3 2.27v19.46c0 .77.85 1.23 1.5.81L21 13.04a1 1 0 000-1.71L4.5 1.46C3.85 1.04 3 1.5 3 2.27z" />
    </svg>
  );
}
