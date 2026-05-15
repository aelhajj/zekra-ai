"use client";
import React from "react";

type Props = {
  children: React.ReactNode;
  className?: string;
  /** Inner aspect — defaults to a Pixel-ish 9:19.5. */
  glow?: boolean;
};

export function PhoneFrame({ children, className = "", glow = true }: Props) {
  return (
    <div className={`relative ${className}`}>
      {glow && (
        <div
          aria-hidden
          className="absolute -inset-10 -z-10 blur-3xl opacity-70 animate-glow"
          style={{
            background:
              "radial-gradient(50% 50% at 50% 50%, rgba(124,77,193,0.55) 0%, rgba(184,154,223,0.25) 50%, transparent 80%)",
          }}
        />
      )}
      <div
        className="relative mx-auto rounded-[2.5rem] p-[10px] shadow-[0_50px_120px_-20px_rgba(124,77,193,0.45),0_30px_60px_-30px_rgba(0,0,0,0.6)]"
        style={{
          background: "linear-gradient(160deg, #2b2240 0%, #0e0820 50%, #1a1230 100%)",
          width: "min(320px, 80vw)",
        }}
      >
        {/* Side buttons */}
        <div className="absolute left-[-2px] top-24 h-12 w-[3px] rounded-l-md bg-zinc-700/80" />
        <div className="absolute left-[-2px] top-40 h-20 w-[3px] rounded-l-md bg-zinc-700/80" />
        <div className="absolute right-[-2px] top-28 h-16 w-[3px] rounded-r-md bg-zinc-700/80" />

        <div className="relative overflow-hidden rounded-[2rem] bg-[#fbf7f1]" style={{ aspectRatio: "9 / 19.5" }}>
          {/* Status bar */}
          <div className="absolute inset-x-0 top-0 z-10 flex items-center justify-between px-6 pt-2 text-[10px] font-semibold text-zinc-800">
            <span>9:41</span>
            <div className="flex items-center gap-1">
              <SignalIcon />
              <WifiIcon />
              <BatteryIcon />
            </div>
          </div>
          {/* Dynamic island */}
          <div className="absolute left-1/2 top-1.5 z-20 h-5 w-20 -translate-x-1/2 rounded-full bg-black" />

          <div className="absolute inset-0 pt-7">{children}</div>
        </div>
      </div>
    </div>
  );
}

function SignalIcon() {
  return (
    <svg width="14" height="10" viewBox="0 0 14 10" fill="currentColor"><rect x="0" y="6" width="2" height="4" rx="0.5"/><rect x="3" y="4" width="2" height="6" rx="0.5"/><rect x="6" y="2" width="2" height="8" rx="0.5"/><rect x="9" y="0" width="2" height="10" rx="0.5"/></svg>
  );
}
function WifiIcon() {
  return (
    <svg width="14" height="10" viewBox="0 0 14 10" fill="currentColor"><path d="M7 9.5a1 1 0 100-2 1 1 0 000 2zm0-3.7a3 3 0 012 .8.6.6 0 00.85-.85 4.2 4.2 0 00-5.7 0 .6.6 0 00.85.85 3 3 0 012-.8zm0-3a6 6 0 014.2 1.74.6.6 0 00.85-.85 7.2 7.2 0 00-10.1 0 .6.6 0 00.85.85A6 6 0 017 2.8z"/></svg>
  );
}
function BatteryIcon() {
  return (
    <svg width="22" height="10" viewBox="0 0 22 10" fill="none"><rect x="0.5" y="0.5" width="18" height="9" rx="2" stroke="currentColor"/><rect x="2" y="2" width="14" height="6" rx="1" fill="currentColor"/><rect x="19.5" y="3" width="1.5" height="4" rx="0.5" fill="currentColor"/></svg>
  );
}
