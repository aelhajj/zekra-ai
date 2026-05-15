"use client";
import { motion } from "framer-motion";
import { PhoneFrame } from "./PhoneFrame";
import { IdentifyMockup, PatientHomeMockup, ChatMockup } from "./screens/Screens";

const steps = [
  {
    n: "01",
    title: "Someone is at the door",
    body:
      "Maybe it's your daughter. Maybe it's a neighbor. When the face doesn't quite click, you don't have to guess, and you don't have to ask.",
    screen: <IdentifyMockup />,
    accent: "from-rose-400 to-zekra-500",
  },
  {
    n: "02",
    title: "Snap a photo",
    body:
      "One tap. Gemma 4 looks at the photo on the phone, not in the cloud, and matches the face against the people the family has added.",
    screen: <PatientHomeMockup />,
    accent: "from-amber-300 to-rose-400",
  },
  {
    n: "03",
    title: "Their story comes back",
    body:
      "\"This is Sarah, your daughter. She brings her kids on Sundays. You danced at her wedding.\" The shared memory, surfaced gently, in the right moment.",
    screen: <ChatMockup />,
    accent: "from-zekra-300 to-emerald-300",
  },
];

export function HowItWorks() {
  return (
    <section id="how" className="relative overflow-hidden bg-ink-900 py-28">
      <div className="mx-auto max-w-7xl px-6 lg:px-10">
        <div className="max-w-2xl">
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">How it works</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl">
            One photo. Their whole story.
          </h2>
          <p className="mt-4 text-cream/70">
            Zekra is built around a moment most families know: a familiar face, a name that won't come.
            We designed for that moment, and the dozen other small ones that make up the day.
          </p>
        </div>

        <div className="mt-20 space-y-32">
          {steps.map((s, i) => (
            <motion.div
              key={s.n}
              initial={{ opacity: 0, y: 40 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true, amount: 0.25 }}
              transition={{ duration: 0.7 }}
              className={`grid items-center gap-12 lg:grid-cols-2 lg:gap-20 ${
                i % 2 === 1 ? "lg:[&>*:first-child]:order-2" : ""
              }`}
            >
              <div>
                <div className={`inline-block bg-gradient-to-r ${s.accent} bg-clip-text font-display text-7xl font-semibold text-transparent`}>
                  {s.n}
                </div>
                <h3 className="mt-4 font-display text-3xl font-semibold text-cream sm:text-4xl">
                  {s.title}
                </h3>
                <p className="mt-4 max-w-md text-cream/70 leading-relaxed">{s.body}</p>
              </div>
              <div className="relative">
                <PhoneFrame>{s.screen}</PhoneFrame>
              </div>
            </motion.div>
          ))}
        </div>
      </div>
    </section>
  );
}
