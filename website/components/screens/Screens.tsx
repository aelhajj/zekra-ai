"use client";
import { motion } from "framer-motion";
import Image from "next/image";
import React from "react";

// Design-faithful HTML mockups of Zekra app screens. Colors and layout mirror
// flutter/lib/ui/shared/theme.dart so they look like the real running app.

const screenBg = "bg-[#fbf7f1] text-zinc-900 h-full w-full overflow-hidden flex flex-col";

export function PatientHomeMockup() {
  // Uses the actual captured screenshot — most authentic representation
  return (
    <div className="relative h-full w-full overflow-hidden bg-[#fbf7f1]">
      <Image
        src="/screens/patient_home.png"
        alt="Zekra patient home, captured live"
        fill
        sizes="(min-width: 1024px) 400px, 80vw"
        priority
        className="object-cover object-top"
      />
    </div>
  );
}

function Tile({ icon, title, subtitle }: { icon: string; title: string; subtitle: string }) {
  return (
    <div className="flex items-center gap-3 rounded-2xl bg-white px-3 py-3 shadow-sm ring-1 ring-zekra-100">
      <div className="grid h-9 w-9 place-items-center rounded-xl bg-zekra-50 text-lg">{icon}</div>
      <div className="leading-tight">
        <div className="text-sm font-semibold">{title}</div>
        <div className="text-[11px] text-zinc-500">{subtitle}</div>
      </div>
    </div>
  );
}

function PillTile({ icon, title, status, tone }: { icon: string; title: string; status: string; tone: "ok" | "muted" }) {
  const dot = tone === "ok" ? "bg-emerald-500" : "bg-zinc-400";
  return (
    <div className="flex items-center gap-3 rounded-2xl bg-white px-3 py-2.5 ring-1 ring-zekra-100">
      <div className="grid h-9 w-9 place-items-center rounded-xl bg-zekra-50 text-lg">{icon}</div>
      <div className="flex-1 leading-tight">
        <div className="text-[13px] font-semibold">{title}</div>
        <div className="flex items-center gap-1 text-[11px] text-zinc-500">
          <span className={`h-1.5 w-1.5 rounded-full ${dot}`} /> {status}
        </div>
      </div>
    </div>
  );
}

export function IdentifyMockup() {
  return (
    <div className={`${screenBg} relative`}>
      {/* Photo viewfinder area */}
      <div className="absolute inset-x-3 top-4 bottom-[42%] overflow-hidden rounded-[28px] shadow-inner">
        {/* Layered gradient to simulate a warm photo */}
        <div className="absolute inset-0" style={{
          background: "radial-gradient(ellipse at 50% 35%, #f7d4b2 0%, #e7a587 30%, #b06b8a 65%, #6b4889 100%)"
        }} />
        <div className="absolute inset-0" style={{
          background: "radial-gradient(circle at 50% 40%, rgba(255,235,210,0.6) 0%, transparent 35%)"
        }} />
        {/* Silhouette */}
        <div className="absolute inset-0 grid place-items-center">
          <div className="relative">
            <div className="h-28 w-28 rounded-full bg-gradient-to-br from-amber-100/80 to-rose-200/60 shadow-2xl ring-4 ring-white/20"/>
            <div className="absolute inset-x-3 -bottom-8 h-16 rounded-t-[3rem] bg-gradient-to-b from-rose-300/70 to-rose-400/40"/>
          </div>
        </div>
        {/* Bounding box detection */}
        <motion.div
          initial={{ opacity: 0, scale: 0.85 }}
          animate={{ opacity: 1, scale: 1 }}
          transition={{ delay: 0.2, duration: 0.5 }}
          className="absolute left-[28%] top-[18%] h-[55%] w-[44%] rounded-2xl ring-2 ring-emerald-300/90 shadow-[0_0_0_4px_rgba(16,185,129,0.15)]"
        >
          <span className="absolute -top-7 left-0 rounded-md bg-emerald-500 px-2 py-0.5 text-[10px] font-bold tracking-wide text-white shadow">SARAH · 94%</span>
        </motion.div>
        {/* Capture controls */}
        <div className="absolute inset-x-0 bottom-3 flex items-center justify-between px-5">
          <div className="grid h-9 w-9 place-items-center rounded-full bg-white/30 text-white backdrop-blur">⟳</div>
          <div className="grid h-12 w-12 place-items-center rounded-full bg-white/90 shadow-lg ring-4 ring-white/40">
            <div className="h-9 w-9 rounded-full bg-white ring-2 ring-zekra-500"/>
          </div>
          <div className="grid h-9 w-9 place-items-center rounded-full bg-white/30 text-white backdrop-blur">⚡</div>
        </div>
      </div>

      {/* Identification card */}
      <motion.div
        initial={{ y: 40, opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        transition={{ delay: 0.45, duration: 0.6 }}
        className="absolute inset-x-3 bottom-3 rounded-[28px] bg-white p-4 shadow-[0_-10px_40px_-10px_rgba(0,0,0,0.15)] ring-1 ring-zekra-100"
      >
        <div className="flex items-center gap-2">
          <span className="grid h-2 w-2 place-items-center rounded-full bg-emerald-500 shadow-[0_0_8px_rgba(16,185,129,0.6)]"/>
          <div className="text-[10px] font-semibold uppercase tracking-wider text-emerald-700">High confidence · 94%</div>
        </div>
        <div className="mt-1.5 text-[11px] font-medium uppercase tracking-wider text-zekra-600">This is</div>
        <div className="font-display text-xl font-semibold leading-tight">Sarah, your daughter</div>
        <div className="mt-1.5 text-[12px] leading-relaxed text-zinc-600">
          She lives nearby and visits often. You danced with Omar at her village wedding in <span className="font-semibold text-zinc-800">1995</span>.
        </div>
        <div className="mt-3 flex gap-2">
          <button className="flex-1 rounded-xl bg-zekra-500 py-2 text-[11px] font-semibold text-white shadow-md shadow-zekra-500/30">See memories</button>
          <button className="rounded-xl bg-zekra-50 px-3 py-2 text-[11px] font-semibold text-zekra-700 ring-1 ring-zekra-100">Call</button>
        </div>
      </motion.div>
    </div>
  );
}

export function ChatMockup() {
  return (
    <div className={`${screenBg}`}>
      {/* Header with avatar */}
      <div className="flex items-center gap-3 border-b border-zekra-100/70 bg-white/60 px-4 pb-3 pt-3 backdrop-blur">
        <div className="grid h-9 w-9 place-items-center rounded-full bg-gradient-to-br from-zekra-400 to-zekra-700 text-xs font-bold text-white shadow">ذ</div>
        <div className="leading-tight">
          <div className="text-sm font-semibold">Zekra</div>
          <div className="flex items-center gap-1 text-[10px] text-emerald-600">
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-500 shadow-[0_0_6px_rgba(16,185,129,0.6)]"/>
            on-device
          </div>
        </div>
        <div className="ml-auto text-zinc-400">⋯</div>
      </div>

      <div className="flex-1 space-y-2.5 overflow-hidden px-3 py-3.5">
        <Bubble who="zekra">Good afternoon, Nora. ☀️ Sarah is coming over at 3. You'll have tea on the balcony.</Bubble>
        <Bubble who="me">Sarah? Remind me who she is.</Bubble>
        <Bubble who="zekra">Sarah is your daughter. She brings her two little ones. Layla loves your kibbeh.</Bubble>
        <Bubble who="me">Did I take my morning pill?</Bubble>
        <Bubble who="zekra">Not yet. Your Donepezil is on the kitchen counter, next to the breakfast plate.</Bubble>
        {/* Typing indicator */}
        <div className="flex">
          <div className="flex items-center gap-1 rounded-2xl bg-white px-3 py-2 ring-1 ring-zekra-100">
            <span className="h-1.5 w-1.5 animate-bounce rounded-full bg-zekra-400 [animation-delay:0ms]"/>
            <span className="h-1.5 w-1.5 animate-bounce rounded-full bg-zekra-400 [animation-delay:150ms]"/>
            <span className="h-1.5 w-1.5 animate-bounce rounded-full bg-zekra-400 [animation-delay:300ms]"/>
          </div>
        </div>
      </div>

      <div className="px-3 pb-3">
        <div className="flex items-center gap-2 rounded-full bg-white px-3 py-2 ring-1 ring-zekra-100 shadow-sm">
          <span className="text-zinc-400 text-base">＋</span>
          <span className="text-[12px] text-zinc-400">Say something…</span>
          <div className="ml-auto grid h-8 w-8 place-items-center rounded-full bg-zekra-500 text-white shadow-md shadow-zekra-500/40">🎙</div>
        </div>
      </div>
    </div>
  );
}

function Bubble({ who, children }: { who: "me" | "zekra"; children: React.ReactNode }) {
  const mine = who === "me";
  return (
    <div className={`flex ${mine ? "justify-end" : "justify-start"}`}>
      <div
        className={`max-w-[80%] rounded-2xl px-3 py-2 text-[12px] leading-snug shadow-sm ${
          mine
            ? "rounded-br-md bg-zekra-500 text-white shadow-zekra-500/20"
            : "rounded-bl-md bg-white text-zinc-800 ring-1 ring-zekra-100"
        }`}
      >
        {children}
      </div>
    </div>
  );
}

export function CaregiverPeopleMockup() {
  const people = [
    { name: "Omar",      role: "Husband · met 1968",           hue: "from-amber-200 to-rose-300",    initials: "O" },
    { name: "Sarah",     role: "Daughter · visits Sundays",    hue: "from-rose-300 to-pink-400",     initials: "S", recent: true },
    { name: "Mike",      role: "Son-in-law",                   hue: "from-sky-200 to-indigo-300",    initials: "M" },
    { name: "Layla",     role: "Sister · in Paris",            hue: "from-violet-300 to-fuchsia-400",initials: "L" },
    { name: "Dr. Khoury",role: "Family doctor · 12 yrs",       hue: "from-emerald-300 to-teal-400",  initials: "K" },
  ];
  return (
    <div className={`${screenBg}`}>
      <div className="bg-white/70 px-5 pb-3 pt-4 backdrop-blur">
        <div className="flex items-center gap-2">
          <span className="rounded-full bg-zekra-100 px-2 py-0.5 text-[9px] font-bold uppercase tracking-wider text-zekra-700">caregiver</span>
        </div>
        <div className="mt-1 font-display text-[22px] font-semibold leading-tight">People in Nora's life</div>
        <div className="text-[11px] text-zinc-500">5 connections · 3 with photos</div>
        {/* Search */}
        <div className="mt-3 flex items-center gap-2 rounded-full bg-zekra-50 px-3 py-1.5 text-[12px] text-zinc-500 ring-1 ring-zekra-100">
          <span>🔍</span> Search by name or relation
        </div>
      </div>
      <div className="flex-1 space-y-2 overflow-hidden px-3 pt-3">
        {people.map((p) => (
          <div key={p.name} className="group flex items-center gap-3 rounded-2xl bg-white px-3 py-2.5 ring-1 ring-zekra-100 shadow-sm">
            <div className={`grid h-12 w-12 place-items-center rounded-full bg-gradient-to-br ${p.hue} font-display text-lg font-bold text-white shadow-inner`}>
              {p.initials}
            </div>
            <div className="flex-1 leading-tight">
              <div className="flex items-center gap-1.5 text-sm font-semibold">
                {p.name}
                {p.recent && <span className="rounded-full bg-emerald-100 px-1.5 py-0.5 text-[9px] font-bold text-emerald-700">recent</span>}
              </div>
              <div className="text-[11px] text-zinc-500">{p.role}</div>
            </div>
            <span className="text-zinc-400">›</span>
          </div>
        ))}
        <button className="mt-1 w-full rounded-2xl border-2 border-dashed border-zekra-200 py-2.5 text-[13px] font-medium text-zekra-700">
          + Add someone new
        </button>
      </div>
      {/* Tab bar */}
      <div className="flex items-center justify-around border-t border-zekra-100 bg-white/80 py-2 text-[10px] backdrop-blur">
        <TabIcon icon="👥" label="People" active />
        <TabIcon icon="💊" label="Meds" />
        <TabIcon icon="📅" label="Events" />
        <TabIcon icon="💭" label="Memories" />
        <TabIcon icon="⚙" label="Settings" />
      </div>
    </div>
  );
}

function TabIcon({ icon, label, active }: { icon: string; label: string; active?: boolean }) {
  return (
    <div className={`flex flex-col items-center gap-0.5 ${active ? "text-zekra-700" : "text-zinc-400"}`}>
      <span className="text-base">{icon}</span>
      <span className="text-[9px] font-semibold">{label}</span>
    </div>
  );
}

export function MemoryMockup() {
  return (
    <div className={`${screenBg}`}>
      {/* Hero image */}
      <div className="relative overflow-hidden">
        <div className="aspect-[5/4] w-full relative" style={{
          background: "linear-gradient(135deg, #fde8c8 0%, #f4b186 35%, #d97380 65%, #8a4a86 100%)"
        }}>
          <div className="absolute inset-0" style={{
            background: "radial-gradient(circle at 30% 70%, rgba(255,235,200,0.5) 0%, transparent 40%)"
          }}/>
          {/* Vintage photo vignette */}
          <div className="absolute inset-0 shadow-[inset_0_0_60px_rgba(0,0,0,0.3)]"/>
          <div className="absolute left-1/2 top-[55%] -translate-x-1/2 -translate-y-1/2 grid place-items-center">
            <div className="flex flex-col items-center">
              <div className="text-5xl">💒</div>
              <div className="mt-2 flex items-center gap-1.5 text-3xl">👰🏻🤵🏻</div>
            </div>
          </div>
          {/* Date stamp */}
          <div className="absolute right-3 top-3 rounded-md bg-black/30 px-2 py-0.5 font-mono text-[10px] text-amber-100 backdrop-blur">
            18 · 07 · 1995
          </div>
          {/* Sticker pill */}
          <div className="absolute left-3 bottom-3 flex items-center gap-1 rounded-full bg-white/80 px-2 py-1 text-[10px] font-semibold text-zekra-700 backdrop-blur">
            <span>📍</span> The village
          </div>
        </div>
      </div>

      <div className="flex-1 px-4 pt-3">
        <div className="text-[10px] font-semibold uppercase tracking-wider text-zekra-700">Memory · with 3 people</div>
        <div className="mt-1 font-display text-xl font-semibold leading-tight">Sarah's wedding, 1995</div>
        <p className="mt-2 text-[12px] leading-relaxed text-zinc-700">
          A summer afternoon in the village. Mike wore the cream suit, Sarah carried jasmine.
          You danced with Omar to the dabke. The band played until the candles burned low.
        </p>

        {/* Linked people */}
        <div className="mt-3 flex items-center gap-2">
          <div className="flex -space-x-2">
            {[
              "from-amber-200 to-rose-300",
              "from-rose-300 to-pink-400",
              "from-sky-200 to-indigo-300",
            ].map((g, i) => (
              <div key={i} className={`h-7 w-7 rounded-full bg-gradient-to-br ${g} ring-2 ring-[#fbf7f1]`} />
            ))}
          </div>
          <div className="text-[11px] text-zinc-500">Omar, Sarah, Mike</div>
        </div>

        <div className="mt-2.5 flex flex-wrap gap-1.5">
          {["jasmine", "dabke", "village", "1995"].map((t) => (
            <span key={t} className="rounded-full bg-zekra-50 px-2 py-0.5 text-[10px] text-zekra-700 ring-1 ring-zekra-100">#{t}</span>
          ))}
        </div>
      </div>
    </div>
  );
}

export function MedsMockup() {
  return (
    <div className={`${screenBg}`}>
      <div className="px-5 pt-4">
        <div className="text-[11px] uppercase tracking-wider text-zekra-700">Caregiver</div>
        <div className="text-2xl font-display font-semibold">Medications</div>
      </div>
      <div className="mt-4 flex-1 space-y-2 overflow-hidden px-4">
        <MedCard name="Donepezil" dose="5 mg" times="9:00 AM" note="Take with breakfast" tone="ok" />
        <MedCard name="Vitamin D" dose="1000 IU" times="9:00 AM" note="With breakfast" tone="ok" />
        <MedCard name="Amlodipine" dose="5 mg" times="8:00 PM" note="Evening, after dinner" tone="warn" />
        <div className="mt-3 rounded-2xl bg-zekra-500/10 px-3 py-3 ring-1 ring-zekra-200">
          <div className="text-[11px] font-semibold text-zekra-800">Adherence this week</div>
          <div className="mt-2 flex gap-1">
            {[1,1,1,0,1,1,1].map((v,i)=>(
              <div key={i} className={`h-8 flex-1 rounded ${v? "bg-zekra-500" : "bg-zekra-100"}`}/>
            ))}
          </div>
          <div className="mt-2 text-[10px] text-zinc-500">M T W T F S S</div>
        </div>
      </div>
    </div>
  );
}

function MedCard({ name, dose, times, note, tone }: { name: string; dose: string; times: string; note: string; tone: "ok"|"warn" }) {
  return (
    <div className="rounded-2xl bg-white p-3 ring-1 ring-zekra-100">
      <div className="flex items-center justify-between">
        <div className="text-sm font-semibold">{name}</div>
        <span className={`rounded-full px-2 py-0.5 text-[10px] ${tone==="ok"?"bg-emerald-100 text-emerald-700":"bg-amber-100 text-amber-700"}`}>
          {tone==="ok"?"on schedule":"due soon"}
        </span>
      </div>
      <div className="mt-1 text-[11px] text-zinc-500">{dose} · {times}</div>
      <div className="mt-2 text-[11px] text-zinc-600">{note}</div>
    </div>
  );
}

export type ScreenKey = "home" | "identify" | "chat" | "people" | "memory" | "meds";

export const SCREENS: Record<ScreenKey, { label: string; el: () => React.ReactNode }> = {
  home:     { label: "Today",     el: () => <PatientHomeMockup /> },
  identify: { label: "Identify",  el: () => <IdentifyMockup /> },
  chat:     { label: "Chat",      el: () => <ChatMockup /> },
  people:   { label: "People",    el: () => <CaregiverPeopleMockup /> },
  memory:   { label: "Memory",    el: () => <MemoryMockup /> },
  meds:     { label: "Meds",      el: () => <MedsMockup /> },
};
