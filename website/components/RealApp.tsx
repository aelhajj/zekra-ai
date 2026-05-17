"use client";
import { motion } from "framer-motion";
import Image from "next/image";
import { PhoneFrame } from "./PhoneFrame";

// Showcases the actual on-device app — real captured screenshot, no mockup.
export function RealApp() {
  return (
    <section className="relative overflow-hidden bg-ink-900 py-28">
      <div
        aria-hidden
        className="absolute inset-0 -z-10"
        style={{
          backgroundImage:
            "radial-gradient(ellipse at 80% 50%, rgba(184,154,223,0.18), transparent 60%)",
        }}
      />
      <div className="mx-auto grid max-w-7xl items-center gap-16 px-6 lg:grid-cols-2 lg:gap-24 lg:px-10">
        <div>
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">Live on-device</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl">
            This is the real app, running on a Pixel.
          </h2>
          <p className="mt-5 max-w-md text-cream/70">
            No marketing render. That's the patient home screen captured from a real device.
            The whole flow ships in a single Flutter app: face recognition, the agent, the
            knowledge graph, medication tracking, and the caregiver console.
          </p>
          <ul className="mt-6 space-y-3 text-sm text-cream/80">
            <Bullet>Gemma 4 E2B runs on-device via LiteRT-LM, no cloud roundtrips.</Bullet>
            <Bullet>ArcFace embeddings for face recognition, stored locally.</Bullet>
            <Bullet>ObjectBox + an embedded graph layer for people, memories, and events.</Bullet>
            <Bullet>Native Gemma 4 tool-call parsing — twelve patient-facing tools, all offline.</Bullet>
          </ul>
        </div>

        <motion.div
          initial={{ opacity: 0, scale: 0.95, y: 30 }}
          whileInView={{ opacity: 1, scale: 1, y: 0 }}
          viewport={{ once: true, amount: 0.3 }}
          transition={{ duration: 0.8, ease: [0.2, 0.8, 0.2, 1] }}
          className="relative"
        >
          <PhoneFrame>
            <div className="relative h-full w-full overflow-hidden">
              <Image
                src="/screens/patient_home.png"
                alt="Zekra patient home screen, captured live on macOS desktop instance"
                fill
                sizes="(min-width: 1024px) 400px, 80vw"
                priority
                className="object-cover object-top"
              />
            </div>
          </PhoneFrame>
          <div className="absolute -bottom-4 left-1/2 -translate-x-1/2 rounded-full border border-emerald-400/30 bg-emerald-500/10 px-3 py-1 text-[11px] font-semibold text-emerald-300 backdrop-blur">
            ● captured live
          </div>
        </motion.div>
      </div>
    </section>
  );
}

function Bullet({ children }: { children: React.ReactNode }) {
  return (
    <li className="flex items-start gap-3">
      <span className="mt-1.5 h-1.5 w-1.5 flex-none rounded-full bg-zekra-400 shadow-[0_0_8px_rgba(124,77,193,0.6)]" />
      <span>{children}</span>
    </li>
  );
}
