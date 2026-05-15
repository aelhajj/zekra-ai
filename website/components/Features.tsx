"use client";
import { motion } from "framer-motion";
import { Brain, Camera, Lock, MessageSquareHeart, Pill, Users } from "lucide-react";

const features = [
  {
    icon: Camera,
    title: "Recognize the people you love",
    body: "A photo is enough. Gemma 4 vision + an on-device face graph put a name and a relationship behind every familiar face.",
    accent: "from-rose-300 to-zekra-400",
  },
  {
    icon: Brain,
    title: "A Knowledge Graph of a life",
    body: "Not just faces. Events, places, shared memories, relationships through time. The graph grows with the family, never with the cloud.",
    accent: "from-zekra-300 to-fuchsia-300",
  },
  {
    icon: MessageSquareHeart,
    title: "Gentle, never quizzing",
    body: "Zekra describes, never tests. \"This is Sarah,\" never \"Do you know who this is?\" Built on hours of caregiver research.",
    accent: "from-amber-200 to-rose-300",
  },
  {
    icon: Pill,
    title: "Medications, kindly",
    body: "Reminders for doses, side-effects logged, missed pills surfaced for the caregiver, without alarms that startle.",
    accent: "from-emerald-300 to-teal-300",
  },
  {
    icon: Users,
    title: "Two modes, one app",
    body: "A simple patient view that never overwhelms. A full caregiver view, behind a PIN, for the people building the graph.",
    accent: "from-sky-300 to-zekra-400",
  },
  {
    icon: Lock,
    title: "Private by architecture",
    body: "Faces, names, memories all stay on the phone. No cloud account. No data partnership. The graph is yours.",
    accent: "from-zekra-300 to-cream",
  },
];

export function Features() {
  return (
    <section id="features" className="relative overflow-hidden bg-ink-950 py-28">
      <div className="mx-auto max-w-7xl px-6 lg:px-10">
        <div className="max-w-2xl">
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">What's inside</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl">
            The whole day, gently held.
          </h2>
          <p className="mt-4 text-cream/70">
            Zekra isn't a single feature. It's the small interventions, woven together,
            designed for the moments families told us about over and over.
          </p>
        </div>

        <div className="mt-16 grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
          {features.map((f, i) => (
            <motion.div
              key={f.title}
              initial={{ opacity: 0, y: 24 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true, amount: 0.3 }}
              transition={{ duration: 0.6, delay: i * 0.05 }}
              className="group relative overflow-hidden rounded-3xl border border-white/10 bg-white/[0.03] p-7 transition hover:bg-white/[0.06]"
            >
              <div
                className={`pointer-events-none absolute -right-20 -top-20 h-44 w-44 rounded-full bg-gradient-to-br ${f.accent} opacity-20 blur-3xl transition group-hover:opacity-40`}
              />
              <div className={`relative grid h-12 w-12 place-items-center rounded-2xl bg-gradient-to-br ${f.accent} text-ink-950 shadow-lg`}>
                <f.icon className="h-6 w-6" strokeWidth={2.2} />
              </div>
              <h3 className="relative mt-5 font-display text-xl font-semibold text-cream">{f.title}</h3>
              <p className="relative mt-2 text-sm leading-relaxed text-cream/70">{f.body}</p>
            </motion.div>
          ))}
        </div>
      </div>
    </section>
  );
}
