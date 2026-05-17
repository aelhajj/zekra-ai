"use client";
import { Github, Heart } from "lucide-react";

export function Footer() {
  return (
    <footer className="relative overflow-hidden bg-ink-950 py-16">
      <div className="mx-auto max-w-7xl px-6 lg:px-10">
        <div className="grid gap-12 sm:grid-cols-2 lg:grid-cols-4">
          <div>
            <div className="flex items-center gap-2 text-cream">
              <div className="grid h-9 w-9 place-items-center rounded-xl bg-gradient-to-br from-zekra-400 to-zekra-700 font-display text-lg font-bold">
                ذ
              </div>
              <span className="font-display text-lg font-semibold">Zekra</span>
            </div>
            <p className="mt-4 max-w-xs text-sm text-cream/60">
              <span className="font-display italic">Zekra (ذكرة)</span>: Arabic for "a keepsake" or "a small memory."
              Memory care, built on-device with Gemma 4.
            </p>
          </div>

          <FooterCol title="Product">
            <FooterLink href="#story">Story</FooterLink>
            <FooterLink href="#how">How it works</FooterLink>
            <FooterLink href="#features">Features</FooterLink>
            <FooterLink href="#engineering">Under the hood</FooterLink>
            <FooterLink href="#download">Download</FooterLink>
          </FooterCol>

          <FooterCol title="Open source">
            <FooterLink href="https://github.com/aelhajj/zekra-ai" external>GitHub repo</FooterLink>
            <FooterLink href="https://github.com/aelhajj/zekra-ai/releases" external>Releases</FooterLink>
            <FooterLink href="https://github.com/aelhajj/zekra-ai/blob/master/LICENSE" external>License</FooterLink>
          </FooterCol>

          <FooterCol title="Built with">
            <li className="text-sm text-cream/60">Gemma 4 (Google)</li>
            <li className="text-sm text-cream/60">LiteRT-LM · Unsloth</li>
            <li className="text-sm text-cream/60">Flutter · Dart</li>
            <li className="text-sm text-cream/60">ObjectBox</li>
            <li className="text-sm text-cream/60">On-device, always</li>
          </FooterCol>
        </div>

        <div className="mt-14 flex flex-col items-start justify-between gap-4 border-t border-white/5 pt-6 sm:flex-row sm:items-center">
          <div className="flex items-center gap-2 text-xs text-cream/50">
            <Heart className="h-3.5 w-3.5 text-rose-300" />
            <span>Made for grandmothers, and the people who love them.</span>
          </div>
          <a
            href="https://github.com/aelhajj/zekra-ai"
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-2 text-xs text-cream/60 hover:text-cream"
          >
            <Github className="h-3.5 w-3.5" /> aelhajj/zekra-ai
          </a>
        </div>
      </div>
    </footer>
  );
}

function FooterCol({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div>
      <div className="text-xs uppercase tracking-wider text-cream/40">{title}</div>
      <ul className="mt-4 space-y-2">{children}</ul>
    </div>
  );
}
function FooterLink({ href, external, children }: { href: string; external?: boolean; children: React.ReactNode }) {
  return (
    <li>
      <a
        href={href}
        target={external ? "_blank" : undefined}
        rel={external ? "noreferrer" : undefined}
        className="text-sm text-cream/70 transition hover:text-cream"
      >
        {children}
      </a>
    </li>
  );
}
