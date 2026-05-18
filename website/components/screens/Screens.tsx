"use client";
import Image from "next/image";
import React from "react";

// Real screenshots captured from the running Zekra app — sourced from
// repo-root screenshots/website/ and copied into public/screens/.

type ScreenshotProps = {
  src: string;
  alt: string;
  priority?: boolean;
};

function Screenshot({ src, alt, priority = false }: ScreenshotProps) {
  return (
    <div className="relative h-full w-full overflow-hidden bg-[#fbf7f1]">
      <Image
        src={src}
        alt={alt}
        fill
        sizes="(min-width: 1024px) 400px, 80vw"
        priority={priority}
        className="object-cover object-top"
      />
    </div>
  );
}

export function PatientHomeScreen() {
  return <Screenshot src="/screens/today.png" alt="Zekra Today screen — greeting, voice tap, medications" priority />;
}

export function TodayDetailScreen() {
  return <Screenshot src="/screens/today_scrolled.png" alt="Zekra Today screen scrolled — reminders and who's with you today" />;
}

export function StoriesScreen() {
  return <Screenshot src="/screens/stories.png" alt="Zekra Stories screen — featured memory and timeline" />;
}

export function StoriesTimelineScreen() {
  return <Screenshot src="/screens/stories_scrolled.png" alt="Zekra Stories screen scrolled — older memories from decades past" />;
}

export function MemoryDetailScreen() {
  return <Screenshot src="/screens/memory.png" alt="Zekra memory detail — Lucas's first birthday, 2025" />;
}

export type ScreenKey = "home" | "today_more" | "stories" | "timeline" | "memory";

export const SCREENS: Record<ScreenKey, { label: string; el: () => React.ReactNode }> = {
  home:       { label: "Today",        el: () => <PatientHomeScreen /> },
  today_more: { label: "Your day",     el: () => <TodayDetailScreen /> },
  stories:    { label: "Stories",      el: () => <StoriesScreen /> },
  timeline:   { label: "Years ago",    el: () => <StoriesTimelineScreen /> },
  memory:     { label: "A memory",     el: () => <MemoryDetailScreen /> },
};
