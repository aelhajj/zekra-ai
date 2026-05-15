"use client";
import { motion } from "framer-motion";

export function Story() {
  return (
    <section id="story" className="relative overflow-hidden bg-ink-950 py-28 lg:py-40">
      <div
        aria-hidden
        className="absolute inset-0 -z-10 opacity-40"
        style={{
          backgroundImage:
            "radial-gradient(ellipse at 20% 0%, rgba(124,77,193,0.30), transparent 50%), radial-gradient(ellipse at 80% 100%, rgba(255,200,150,0.10), transparent 50%)",
        }}
      />
      <div className="mx-auto max-w-3xl px-6 lg:px-10">
        <motion.div
          initial={{ opacity: 0, y: 30 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.3 }}
          transition={{ duration: 0.8 }}
        >
          <div className="text-xs uppercase tracking-[0.2em] text-zekra-300">Why we built this</div>
          <h2 className="mt-3 font-display text-4xl font-semibold leading-tight text-cream sm:text-5xl">
            For Teta,<br className="hidden sm:block"/>
            <span className="gradient-text">who knew every face in the album.</span>
          </h2>
        </motion.div>

        <div className="mt-12 space-y-7 font-display text-lg leading-relaxed text-cream/85 sm:text-xl">
          <motion.p
            initial={{ opacity: 0, y: 12 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true }}
            transition={{ duration: 0.7, delay: 0.05 }}
          >
            She made kibbeh for thirty people on Christmas. She remembered every grandchild's
            birthday, every neighbor's quarrel, every recipe her own mother had taught her in
            a village that no longer exists.
          </motion.p>
          <motion.p
            initial={{ opacity: 0, y: 12 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true }}
            transition={{ duration: 0.7, delay: 0.1 }}
          >
            The last time I visited, she couldn't place me. The room went quiet, and my
            family tried to coax it out of her. <span className="italic">"Teta, you know who this is. Look. Tell us who she is."</span>{" "}
            She searched my face. I watched her search, and I watched it hurt. The shame
            of not knowing is its own grief, and it was happening to her in front of all of us.
          </motion.p>
          <motion.p
            initial={{ opacity: 0, y: 12 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true }}
            transition={{ duration: 0.7, delay: 0.15 }}
          >
            Later, someone brought down the old photo albums. And there I was, in her arms,
            a baby, and she knew. She named every face on the page. The girl in the white
            dress, the wedding in 1985, the cousin in Beirut. The faces hadn't been lost.
            The bridge to them had.
          </motion.p>
          <motion.p
            initial={{ opacity: 0, y: 12 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true }}
            transition={{ duration: 0.7, delay: 0.2 }}
            className="border-l-2 border-zekra-400 pl-6 text-cream"
          >
            Zekra is the companion I wish she'd had. A phone in her pocket that knew our faces,
            held our stories, and never made her feel ashamed for asking. It can't bring her
            back. But for the next family, maybe it can keep a little more of the warmth in
            the room.
          </motion.p>
          <motion.div
            initial={{ opacity: 0 }}
            whileInView={{ opacity: 1 }}
            viewport={{ once: true }}
            transition={{ duration: 0.8, delay: 0.3 }}
            className="pt-6 text-sm text-cream/60"
          >
            Amanie, founder
          </motion.div>
        </div>
      </div>
    </section>
  );
}
