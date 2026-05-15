"use client";
import { motion } from "framer-motion";
import { BookOpen, Brain, HeartPulse, ShieldCheck, Sparkles } from "lucide-react";

// Sources distilled from docs/research-literature-review.md. Every claim on
// this section is anchored to a peer-reviewed source so the page can stand
// up to scrutiny from clinicians and Kaggle judges alike.

export function Science() {
  return (
    <section id="science" className="relative overflow-hidden bg-ink-900 py-28">
      <div
        aria-hidden
        className="absolute inset-0 -z-10 opacity-60"
        style={{
          backgroundImage:
            "radial-gradient(ellipse at 0% 30%, rgba(124,77,193,0.18), transparent 60%), radial-gradient(ellipse at 100% 80%, rgba(255,200,170,0.08), transparent 60%)",
        }}
      />

      <div className="mx-auto max-w-6xl px-6 lg:px-10">
        <div className="max-w-2xl">
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">Science & design</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl">
            Built on the evidence, <br className="hidden sm:block"/>
            <span className="gradient-text">not on a hunch.</span>
          </h2>
          <p className="mt-5 text-cream/70">
            Zekra is grounded in 30+ years of dementia care research. Every interaction
            choice (what we show, what we don't, how we frame it) traces back to a
            specific Cochrane review, RCT, or clinical guideline. Below: the three
            non-negotiable principles that shaped the app.
          </p>
        </div>

        {/* Three foundational principles */}
        <div className="mt-14 grid gap-5 md:grid-cols-3">
          <PrincipleCard
            icon={HeartPulse}
            tone="rose"
            tag="Therapy"
            title="Reminiscence works."
            evidence={[
              { stat: "22 RCTs", note: "Cochrane review, 1,972 participants" },
              { stat: "0 adverse effects", note: "across all 22 trials" },
              { stat: "SMD −0.54", note: "for depressive symptoms (Huang 2015)" },
            ]}
            body="Sharing personal photos and stories is one of the most validated non-pharmacological interventions in dementia care. Zekra is, at its heart, an AI-powered digital life-story book, activated by a photo instead of a flip-through."
            source="Cochrane Library · Woods et al., 2018"
          />
          <PrincipleCard
            icon={Brain}
            tone="violet"
            tag="Tone"
            title="Tell, never quiz."
            evidence={[
              { stat: "Avoid", note: "\"Do you know who this is?\"" },
              { stat: "Use", note: "\"This is Sarah, your daughter\"" },
              { stat: "Why", note: "testing recall causes guilt, fear, agitation" },
            ]}
            body="Every dementia authority (Alzheimer's Association, NIA, DAWN Method, Kitwood's person-centred care) explicitly warns against testing recognition. Zekra's agent prompts are tuned, fine-tuned, and red-team-evaluated to describe and share, never to interrogate."
            source="Alzheimer's Association · NIA · Kitwood (1997)"
          />
          <PrincipleCard
            icon={ShieldCheck}
            tone="emerald"
            tag="Privacy"
            title="Stay on the device."
            evidence={[
              { stat: "GDPR Art. 9", note: "faces are special-category data" },
              { stat: "On-device", note: "Gemma 4 + ArcFace, never cloud" },
              { stat: "No account", note: "no telemetry, no sync server" },
            ]}
            body="Biometric data of a vulnerable population is the single most sensitive category in EU and US privacy law. Zekra processes faces, names, and memories entirely on the phone. There is no Zekra cloud to compromise."
            source="GDPR Art. 9 · HIPAA · NIH ethical AI in dementia care"
          />
        </div>

        {/* Design system from research */}
        <motion.div
          initial={{ opacity: 0, y: 24 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.3 }}
          transition={{ duration: 0.7 }}
          className="mt-14 overflow-hidden rounded-3xl border border-white/10 bg-white/[0.025] p-8 sm:p-10"
        >
          <div className="flex items-center gap-3 text-xs uppercase tracking-[0.2em] text-zekra-300">
            <BookOpen className="h-4 w-4" /> Design grammar
          </div>
          <h3 className="mt-3 font-display text-2xl font-semibold text-cream sm:text-3xl">
            We didn't pick the design. The literature did.
          </h3>
          <p className="mt-3 max-w-2xl text-sm text-cream/70">
            AbilityNet's <em>Designing for Dementia</em> guidelines and the PMC Concept
            Analysis of dementia usability define a remarkably specific visual + interaction
            grammar. Zekra implements it line for line.
          </p>

          <div className="mt-8 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            <DesignToken k="48 × 48 px" v="minimum touch target" />
            <DesignToken k="4.5 : 1" v="contrast ratio on body text" />
            <DesignToken k="Sans-serif" v="no italics, no all-caps" />
            <DesignToken k="One task" v="per screen, no juggling" />
            <DesignToken k="Persistent labels" v="never placeholder-only" />
            <DesignToken k="No auto-play" v="no surprise videos or carousels" />
            <DesignToken k="Linear nav" v="no deep menus to get lost in" />
            <DesignToken k="No login wall" v="patient opens straight to today" />
            <DesignToken k="Warm narrative" v="instead of fact retrieval" />
          </div>
        </motion.div>

        {/* What makes Zekra unique */}
        <div className="mt-14 grid gap-5 lg:grid-cols-[1.2fr_1fr]">
          <motion.div
            initial={{ opacity: 0, y: 24 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.3 }}
            transition={{ duration: 0.7 }}
            className="rounded-3xl border border-white/10 bg-gradient-to-br from-zekra-500/10 to-fuchsia-500/5 p-8 sm:p-10"
          >
            <div className="flex items-center gap-3 text-xs uppercase tracking-[0.2em] text-zekra-200">
              <Sparkles className="h-4 w-4" /> Why this exists
            </div>
            <h3 className="mt-3 font-display text-2xl font-semibold text-cream sm:text-3xl">
              No system today combines all four.
            </h3>
            <p className="mt-3 text-cream/70">
              A literature scan of adjacent products turned up several memory
              aids, medication assistants, and life-story apps. Each gets one or
              two of these right. None gets all four. That's the gap Zekra
              fills.
            </p>

            <ul className="mt-6 space-y-3">
              <Capability label="Cross-age face matching" detail="A photo from 1985 still finds your husband today." />
              <Capability label="Knowledge graph of a life" detail="People, events, places, shared memories, through time." />
              <Capability label="Warm narrative retrieval" detail={'A story, not a name tag. "You danced with Omar at the wedding."'} />
              <Capability label="Fully offline-first" detail="No cloud, no account, no telemetry. The graph is the family's." />
            </ul>
          </motion.div>

          <motion.div
            initial={{ opacity: 0, y: 24 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.3 }}
            transition={{ duration: 0.7, delay: 0.1 }}
            className="rounded-3xl border border-white/10 bg-white/[0.03] p-8 sm:p-10"
          >
            <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">Stack</div>
            <h3 className="mt-3 font-display text-2xl font-semibold text-cream">
              How it actually runs.
            </h3>

            <dl className="mt-6 space-y-4 text-sm">
              <StackRow k="Vision + reasoning" v="Gemma 4 E2B, LiteRT-LM on Android GPU" />
              <StackRow k="Face embeddings" v="ArcFace R50 ONNX, 83 MB fp16 (or 42 MB int8, 0.5 pp behind)" />
              <StackRow k="Storage" v="ObjectBox for entities and edges, all on-device" />
              <StackRow k="Agent" v="LangGraph-style tool loop, fine-tuned care-dialogue corpus (SFT v9)" />
              <StackRow k="Fine-tuning" v="Unsloth LoRA on Gemma 4, exported to LiteRT-LM for on-device inference" />
              <StackRow k="Languages" v="Bilingual: Arabic + English, for diaspora families" />
              <StackRow k="Frontend" v="Flutter, one codebase, Android first, iOS planned" />
            </dl>

            <a
              href="https://github.com/aelhajj/zekra-ai/tree/master/docs"
              target="_blank"
              rel="noreferrer"
              className="mt-7 inline-flex items-center gap-2 text-sm font-semibold text-zekra-200 transition hover:text-cream"
            >
              Read the full research review →
            </a>
          </motion.div>
        </div>

        <p className="mt-10 max-w-3xl text-xs text-cream/40">
          Sources: Cochrane CDSR (Woods et al. 2018), Huang et al. 2015, Lök et al. 2019,
          Kitwood <em>Dementia Reconsidered</em> (1997), Alzheimer's Association
          communication guidelines, NIA, DAWN Method, AbilityNet Designing for Dementia,
          PMC ethical-AI-in-dementia reviews, DEMENTIA-PLAN (arXiv 2503.20950). Full
          citations in <a className="underline underline-offset-2 hover:text-cream" href="https://github.com/aelhajj/zekra-ai/blob/master/docs/research-literature-review.md" target="_blank" rel="noreferrer">docs/research-literature-review.md</a>.
        </p>
      </div>
    </section>
  );
}

function PrincipleCard({
  icon: Icon, tone, tag, title, evidence, body, source,
}: {
  icon: typeof BookOpen;
  tone: "rose" | "violet" | "emerald";
  tag: string;
  title: string;
  evidence: { stat: string; note: string }[];
  body: string;
  source: string;
}) {
  const accents = {
    rose:    "from-rose-300/30 to-zekra-500/10 ring-rose-300/20",
    violet:  "from-zekra-400/30 to-fuchsia-500/10 ring-zekra-300/20",
    emerald: "from-emerald-300/30 to-teal-500/10 ring-emerald-300/20",
  } as const;
  const iconHue = {
    rose: "text-rose-200",
    violet: "text-zekra-100",
    emerald: "text-emerald-200",
  } as const;
  return (
    <motion.div
      initial={{ opacity: 0, y: 24 }}
      whileInView={{ opacity: 1, y: 0 }}
      viewport={{ once: true, amount: 0.3 }}
      transition={{ duration: 0.6 }}
      className={`relative overflow-hidden rounded-3xl bg-gradient-to-br p-7 ring-1 ${accents[tone]}`}
    >
      <div className="flex items-center gap-2 text-[10px] font-semibold uppercase tracking-[0.18em] text-cream/60">
        <Icon className={`h-4 w-4 ${iconHue[tone]}`} />
        <span>{tag}</span>
      </div>
      <h3 className="mt-3 font-display text-2xl font-semibold leading-tight text-cream">{title}</h3>
      <p className="mt-3 text-sm leading-relaxed text-cream/70">{body}</p>

      <div className="mt-5 space-y-2 rounded-2xl bg-black/20 p-3 ring-1 ring-white/5">
        {evidence.map((e) => (
          <div key={e.stat} className="flex items-baseline gap-3">
            <span className="font-display text-base font-semibold text-cream">{e.stat}</span>
            <span className="text-[11px] text-cream/60">{e.note}</span>
          </div>
        ))}
      </div>
      <div className="mt-3 text-[10px] uppercase tracking-wider text-cream/40">{source}</div>
    </motion.div>
  );
}

function DesignToken({ k, v }: { k: string; v: string }) {
  return (
    <div className="rounded-2xl bg-black/30 p-4 ring-1 ring-white/5">
      <div className="font-display text-xl font-semibold text-cream">{k}</div>
      <div className="mt-1 text-[12px] text-cream/60">{v}</div>
    </div>
  );
}

function Capability({ label, detail }: { label: string; detail: string }) {
  return (
    <li className="flex items-start gap-3">
      <span className="mt-1.5 h-2 w-2 flex-none rounded-full bg-gradient-to-br from-zekra-300 to-fuchsia-400 shadow-[0_0_10px_rgba(184,154,223,0.7)]" />
      <div>
        <div className="text-sm font-semibold text-cream">{label}</div>
        <div className="text-[12px] text-cream/60">{detail}</div>
      </div>
    </li>
  );
}

function StackRow({ k, v }: { k: string; v: string }) {
  return (
    <div className="grid grid-cols-[120px_1fr] items-baseline gap-3 border-b border-white/5 pb-3 last:border-0 last:pb-0">
      <dt className="text-[11px] uppercase tracking-wider text-cream/40">{k}</dt>
      <dd className="text-sm text-cream/85">{v}</dd>
    </div>
  );
}
