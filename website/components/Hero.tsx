"use client";
import { motion, AnimatePresence } from "framer-motion";
import { useEffect, useState } from "react";
import { PhoneFrame } from "./PhoneFrame";
import { SCREENS, ScreenKey } from "./screens/Screens";
import { ArrowDown, Github, Heart } from "lucide-react";
// Nav is mounted in app/page.tsx so it stays sticky across all sections.

const ORDER: ScreenKey[] = ["home", "identify", "chat", "people", "memory", "meds"];

export function Hero() {
  const [idx, setIdx] = useState(0);
  useEffect(() => {
    const id = setInterval(() => setIdx((i) => (i + 1) % ORDER.length), 3800);
    return () => clearInterval(id);
  }, []);
  const key = ORDER[idx];

  return (
    <section className="relative isolate min-h-[100svh] overflow-hidden gradient-aurora">
      {/* Animated background orbs */}
      <motion.div
        className="absolute -left-32 top-32 -z-10 h-[40rem] w-[40rem] rounded-full bg-zekra-600/30 blur-[120px]"
        animate={{ x: [0, 40, 0], y: [0, -20, 0] }}
        transition={{ duration: 18, repeat: Infinity, ease: "easeInOut" }}
      />
      <motion.div
        className="absolute -right-40 bottom-10 -z-10 h-[30rem] w-[30rem] rounded-full bg-fuchsia-500/20 blur-[100px]"
        animate={{ x: [0, -30, 0], y: [0, 30, 0] }}
        transition={{ duration: 22, repeat: Infinity, ease: "easeInOut" }}
      />

      <div className="mx-auto grid max-w-7xl grid-cols-1 items-center gap-12 px-6 pb-20 pt-28 lg:grid-cols-[1.1fr_1fr] lg:gap-16 lg:px-10 lg:pt-32">
        <motion.div
          initial={{ opacity: 0, y: 24 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.8, ease: [0.2, 0.8, 0.2, 1] }}
        >
          <div className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/5 px-3 py-1 text-xs text-zekra-100 backdrop-blur">
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-400 shadow-[0_0_10px_rgba(52,211,153,0.8)]" />
            <span>Kaggle Gemma 4 Good Hackathon · Health & Sciences</span>
          </div>

          <h1 className="mt-5 text-balance font-display text-5xl font-semibold leading-[0.95] tracking-tight sm:text-6xl lg:text-7xl">
            <span className="block text-cream/95">A photo. A name.</span>
            <span className="block gradient-text">A memory returns.</span>
          </h1>

          <p className="mt-6 max-w-xl text-pretty text-lg leading-relaxed text-zekra-100/80">
            Zekra <span className="font-display italic text-cream/90">(ذكرة, "a keepsake")</span> is a gentle companion for people living
            with Alzheimer's. Snap a photo of the person at the door. Zekra recognizes them,
            shares your shared story, and helps you through the day. Runs on-device with
            Gemma 4. Nothing leaves the phone.
          </p>

          <div className="mt-8 flex flex-wrap items-center gap-3">
            <a
              href="#download"
              className="group relative inline-flex items-center gap-2 overflow-hidden rounded-full bg-zekra-500 px-6 py-3 text-sm font-semibold text-white shadow-[0_20px_50px_-10px_rgba(124,77,193,0.7)] transition hover:bg-zekra-400"
            >
              <span className="absolute inset-0 -z-10 bg-gradient-to-r from-zekra-400 via-fuchsia-400 to-zekra-400 bg-[length:200%_100%] opacity-0 transition group-hover:opacity-100 group-hover:animate-shimmer" />
              Download for Android
              <ArrowDown className="h-4 w-4 transition group-hover:translate-y-0.5" />
            </a>
            <a
              href="https://github.com/aelhajj/zekra-ai"
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-2 rounded-full border border-white/15 bg-white/5 px-5 py-3 text-sm font-medium text-cream backdrop-blur transition hover:bg-white/10"
            >
              <Github className="h-4 w-4" /> View on GitHub
            </a>
          </div>

          <div className="mt-8 flex items-center gap-3 text-xs text-zekra-100/60">
            <Heart className="h-3.5 w-3.5 text-rose-300" />
            <span>Dedicated to my grandmother, and to every family living this</span>
          </div>
        </motion.div>

        <div className="relative mx-auto w-full max-w-md">
          {/* Floating screen labels */}
          <div className="pointer-events-none absolute -top-6 left-1/2 z-10 -translate-x-1/2 rounded-full border border-white/10 bg-black/40 px-3 py-1 text-[11px] uppercase tracking-wider text-cream/80 backdrop-blur">
            {SCREENS[key].label}
          </div>

          <motion.div animate={{ y: [0, -10, 0] }} transition={{ duration: 8, repeat: Infinity, ease: "easeInOut" }}>
            <PhoneFrame>
              <AnimatePresence mode="wait">
                <motion.div
                  key={key}
                  initial={{ opacity: 0, scale: 0.98, y: 12 }}
                  animate={{ opacity: 1, scale: 1, y: 0 }}
                  exit={{ opacity: 0, scale: 0.98, y: -8 }}
                  transition={{ duration: 0.5, ease: [0.2, 0.8, 0.2, 1] }}
                  className="h-full w-full"
                >
                  {SCREENS[key].el()}
                </motion.div>
              </AnimatePresence>
            </PhoneFrame>
          </motion.div>

          {/* Indicator dots */}
          <div className="mt-6 flex justify-center gap-1.5">
            {ORDER.map((k, i) => (
              <button
                key={k}
                aria-label={k}
                onClick={() => setIdx(i)}
                className={`h-1.5 rounded-full transition-all ${
                  i === idx ? "w-6 bg-cream" : "w-1.5 bg-cream/30 hover:bg-cream/50"
                }`}
              />
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}

