"use client";
import { useEffect, useState } from "react";
import { Github } from "lucide-react";

export function Nav() {
  const [scrolled, setScrolled] = useState(false);
  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  return (
    <header
      className={`fixed inset-x-0 top-0 z-50 transition-colors duration-300 ${
        scrolled ? "border-b border-white/10 bg-ink-950/70 backdrop-blur-xl" : "bg-transparent"
      }`}
    >
      <div className="mx-auto flex max-w-7xl items-center justify-between px-6 py-4 lg:px-10">
        <a href="#" className="flex items-center gap-2 text-cream">
          <div className="grid h-9 w-9 place-items-center rounded-xl bg-gradient-to-br from-zekra-400 to-zekra-700 font-display text-lg font-bold shadow-lg shadow-zekra-500/30">
            ذ
          </div>
          <span className="font-display text-lg font-semibold tracking-tight">Zekra</span>
        </a>
        <nav className="hidden items-center gap-7 text-sm text-cream/70 md:flex">
          <a href="#story" className="hover:text-cream">Story</a>
          <a href="#how" className="hover:text-cream">How it works</a>
          <a href="#features" className="hover:text-cream">Features</a>
          <a href="#science" className="hover:text-cream">Science</a>
          <a href="#blog" className="hover:text-cream">Blog</a>
          <a href="#download" className="hover:text-cream">Download</a>
        </nav>
        <a
          href="https://github.com/aelhajj/zekra-ai"
          target="_blank"
          rel="noreferrer"
          className="hidden items-center gap-2 rounded-full border border-white/15 bg-white/5 px-3 py-1.5 text-sm text-cream/90 backdrop-blur hover:bg-white/10 md:inline-flex"
        >
          <Github className="h-4 w-4" /> GitHub
        </a>
      </div>
    </header>
  );
}
