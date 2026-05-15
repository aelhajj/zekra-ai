import { ArrowUpRight, Clock, Sparkles } from "lucide-react";

const MEDIUM_HANDLE = "amanieelhajj"; // TODO: confirm — change to your Medium @handle
const MEDIUM_TAG = "zekra";

type MediumPost = {
  title: string;
  link: string;
  pubDate: string;
  categories: string[];
  excerpt: string;
  readingMinutes: number;
  coverImage: string | null;
};

async function fetchMediumPosts(): Promise<MediumPost[]> {
  try {
    const res = await fetch(`https://medium.com/feed/@${MEDIUM_HANDLE}`, {
      next: { revalidate: 3600 },
      headers: { "User-Agent": "Mozilla/5.0 (zekra-website)" },
    });
    if (!res.ok) return [];
    const xml = await res.text();
    return parseItems(xml).filter((p) =>
      p.categories.some((c) => c.toLowerCase() === MEDIUM_TAG.toLowerCase()),
    );
  } catch {
    return [];
  }
}

function parseItems(xml: string): MediumPost[] {
  const items: MediumPost[] = [];
  const itemRegex = /<item>([\s\S]*?)<\/item>/g;
  let match: RegExpExecArray | null;
  while ((match = itemRegex.exec(xml)) !== null) {
    const block = match[1];
    const contentHtml = pick(block, "content:encoded") ?? pick(block, "description") ?? "";
    const text = stripHtml(contentHtml);
    items.push({
      title: pick(block, "title") ?? "Untitled",
      link: pick(block, "link") ?? "#",
      pubDate: pick(block, "pubDate") ?? "",
      categories: pickAll(block, "category"),
      excerpt: truncate(text, 240),
      readingMinutes: Math.max(1, Math.round(text.split(/\s+/).length / 220)),
      coverImage: firstImage(contentHtml),
    });
  }
  return items;
}

function pick(block: string, tag: string): string | null {
  const m = block.match(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`));
  return m ? stripCdata(m[1]).trim() : null;
}

function pickAll(block: string, tag: string): string[] {
  const out: string[] = [];
  const re = new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, "g");
  let m: RegExpExecArray | null;
  while ((m = re.exec(block)) !== null) out.push(stripCdata(m[1]).trim());
  return out;
}

function stripCdata(s: string): string {
  return s.replace(/^<!\[CDATA\[/, "").replace(/\]\]>$/, "");
}

function stripHtml(html: string): string {
  return html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
}

function truncate(text: string, max: number): string {
  return text.length > max ? text.slice(0, max).trimEnd() + "…" : text;
}

function firstImage(html: string): string | null {
  const m = html.match(/<img[^>]+src=["']([^"']+)["']/i);
  return m ? m[1] : null;
}

function formatDate(iso: string): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  return d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

export async function Blog() {
  const posts = await fetchMediumPosts();

  return (
    <section id="blog" className="relative overflow-hidden bg-ink-950 py-32">
      <Backdrop />
      <div className="mx-auto max-w-6xl px-6 lg:px-10">
        {posts.length === 0 ? (
          <ComingSoon />
        ) : (
          <PostList posts={posts} />
        )}
      </div>
    </section>
  );
}

function PostList({ posts }: { posts: MediumPost[] }) {
  const [featured, ...rest] = posts;
  return (
    <>
      <div className="flex flex-col items-start gap-6 sm:flex-row sm:items-end sm:justify-between">
        <Heading />
        <a
          href={`https://medium.com/@${MEDIUM_HANDLE}`}
          target="_blank"
          rel="noreferrer"
          className="group inline-flex shrink-0 items-center gap-2 rounded-full border border-white/15 bg-white/[0.04] px-4 py-2 text-sm font-semibold text-cream/90 backdrop-blur transition hover:border-white/30 hover:bg-white/[0.08]"
        >
          All posts on Medium
          <ArrowUpRight className="h-4 w-4 transition group-hover:translate-x-0.5 group-hover:-translate-y-0.5" />
        </a>
      </div>

      <FeaturedCard post={featured} />

      {rest.length > 0 && (
        <div className="mt-6 grid gap-5 md:grid-cols-2 lg:grid-cols-3">
          {rest.map((p, i) => (
            <PostCard key={p.link} post={p} index={i} />
          ))}
        </div>
      )}
    </>
  );
}

function ComingSoon() {
  return (
    <div className="mx-auto max-w-2xl text-center">
      <Heading center />

      <div className="relative mx-auto mt-12 overflow-hidden rounded-[28px] p-[1px]">
        <span
          aria-hidden
          className="absolute inset-0 rounded-[28px] bg-gradient-to-br from-zekra-400/50 via-fuchsia-400/25 to-warm/30 opacity-80"
        />
        <div className="relative rounded-[27px] bg-ink-900/95 p-10 backdrop-blur-xl sm:p-14">
          <div className="mx-auto inline-flex items-center gap-2 rounded-full bg-zekra-500/15 px-3 py-1 text-[10px] font-semibold uppercase tracking-[0.2em] text-zekra-100 ring-1 ring-zekra-300/30">
            <LivePing />
            In the works
          </div>
          <h3 className="mt-5 font-display text-3xl font-semibold leading-tight text-cream sm:text-4xl">
            Stories coming soon.
          </h3>
          <p className="mx-auto mt-4 max-w-lg text-[15px] leading-relaxed text-cream/70">
            I&apos;m writing up the research, the design decisions, and the
            lessons from putting a multimodal model on a phone. The first
            posts land here shortly.
          </p>
          <a
            href={`https://medium.com/@${MEDIUM_HANDLE}`}
            target="_blank"
            rel="noreferrer"
            className="group mt-8 inline-flex items-center gap-2 rounded-full border border-white/15 bg-white/[0.04] px-4 py-2 text-sm font-semibold text-cream/90 backdrop-blur transition hover:border-white/30 hover:bg-white/[0.08]"
          >
            Follow on Medium
            <ArrowUpRight className="h-4 w-4 transition group-hover:translate-x-0.5 group-hover:-translate-y-0.5" />
          </a>
        </div>
      </div>
    </div>
  );
}

function Heading({ center = false }: { center?: boolean }) {
  return (
    <div className={center ? "" : "max-w-2xl"}>
      <div className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/[0.04] px-3 py-1 text-[10px] font-semibold uppercase tracking-[0.22em] text-zekra-200 backdrop-blur">
        <Sparkles className="h-3.5 w-3.5" />
        Field notes
      </div>
      <h2 className="mt-5 font-display text-5xl font-semibold leading-[1.05] tracking-tight text-cream sm:text-6xl">
        From the{" "}
        <span className="relative inline-block">
          <span className="bg-gradient-to-r from-zekra-200 via-fuchsia-200 to-warm bg-clip-text text-transparent">
            blog.
          </span>
          <span
            aria-hidden
            className="absolute -bottom-1 left-0 right-0 h-[3px] rounded-full bg-gradient-to-r from-zekra-400/0 via-zekra-300/80 to-fuchsia-300/0"
          />
        </span>
      </h2>
      {!center && (
        <p className="mt-5 max-w-xl text-[15px] leading-relaxed text-cream/70">
          Notes from building Zekra — the research, the design choices, and
          the messy parts of putting a multimodal model on a phone.
        </p>
      )}
    </div>
  );
}

function Backdrop() {
  return (
    <>
      <div
        aria-hidden
        className="absolute inset-0 -z-10 opacity-70"
        style={{
          backgroundImage:
            "radial-gradient(ellipse at 85% -10%, rgba(124,77,193,0.30), transparent 55%), radial-gradient(ellipse at 0% 110%, rgba(255,200,170,0.10), transparent 55%), radial-gradient(ellipse at 50% 50%, rgba(154,115,208,0.08), transparent 70%)",
        }}
      />
      <div
        aria-hidden
        className="absolute inset-0 -z-10 opacity-[0.04]"
        style={{
          backgroundImage:
            "linear-gradient(rgba(255,255,255,0.6) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.6) 1px, transparent 1px)",
          backgroundSize: "56px 56px",
          maskImage: "radial-gradient(ellipse at center, black 40%, transparent 80%)",
        }}
      />
    </>
  );
}

function LivePing() {
  return (
    <span className="relative flex h-1.5 w-1.5">
      <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-zekra-300 opacity-60" />
      <span className="relative inline-flex h-1.5 w-1.5 rounded-full bg-zekra-200" />
    </span>
  );
}

function FeaturedCard({ post }: { post: MediumPost }) {
  return (
    <a
      href={post.link}
      target="_blank"
      rel="noreferrer"
      className="group relative mt-14 block overflow-hidden rounded-[28px] p-[1px] transition"
    >
      <span
        aria-hidden
        className="absolute inset-0 rounded-[28px] bg-gradient-to-br from-zekra-400/60 via-fuchsia-400/30 to-warm/40 opacity-70 transition group-hover:opacity-100"
      />
      <div className="relative grid overflow-hidden rounded-[27px] bg-ink-900/95 backdrop-blur-xl lg:grid-cols-[1.15fr_1fr]">
        <div className="relative flex flex-col justify-between p-8 sm:p-12">
          <div>
            <div className="inline-flex items-center gap-2 rounded-full bg-zekra-500/15 px-3 py-1 text-[10px] font-semibold uppercase tracking-[0.2em] text-zekra-100 ring-1 ring-zekra-300/30">
              <LivePing />
              Latest
            </div>
            <h3 className="mt-5 font-display text-3xl font-semibold leading-tight text-cream sm:text-4xl">
              {post.title}
            </h3>
            <p className="mt-4 text-[15px] leading-relaxed text-cream/70">
              {post.excerpt}
            </p>
          </div>
          <div className="mt-8 flex flex-wrap items-center justify-between gap-4">
            <Meta date={post.pubDate} minutes={post.readingMinutes} large />
            <span className="inline-flex items-center gap-1.5 text-sm font-semibold text-zekra-200 transition group-hover:text-cream">
              Read on Medium
              <ArrowUpRight className="h-4 w-4 transition group-hover:translate-x-0.5 group-hover:-translate-y-0.5" />
            </span>
          </div>
        </div>

        <div className="relative min-h-[260px] overflow-hidden lg:min-h-full">
          {post.coverImage ? (
            <>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img
                src={post.coverImage}
                alt=""
                className="absolute inset-0 h-full w-full object-cover transition duration-700 group-hover:scale-105"
              />
              <div
                aria-hidden
                className="absolute inset-0 bg-gradient-to-br from-ink-900/60 via-ink-900/10 to-transparent"
              />
              <div
                aria-hidden
                className="absolute inset-0 bg-gradient-to-r from-ink-900 via-ink-900/30 to-transparent"
              />
            </>
          ) : (
            <PlaceholderArt />
          )}
        </div>
      </div>
    </a>
  );
}

const CARD_TONES = [
  "from-zekra-400/40 via-zekra-500/20 to-transparent",
  "from-fuchsia-400/30 via-zekra-400/15 to-transparent",
  "from-warm/30 via-zekra-400/15 to-transparent",
  "from-emerald-300/25 via-zekra-400/15 to-transparent",
];

function PostCard({ post, index }: { post: MediumPost; index: number }) {
  const tone = CARD_TONES[index % CARD_TONES.length];
  return (
    <a
      href={post.link}
      target="_blank"
      rel="noreferrer"
      className="group relative flex flex-col overflow-hidden rounded-3xl border border-white/10 bg-white/[0.03] p-6 transition duration-500 hover:-translate-y-1 hover:border-white/20 hover:bg-white/[0.06] hover:shadow-2xl hover:shadow-zekra-900/40"
    >
      <span
        aria-hidden
        className={`pointer-events-none absolute -right-16 -top-16 h-48 w-48 rounded-full bg-gradient-to-br ${tone} blur-2xl opacity-70 transition duration-500 group-hover:opacity-100 group-hover:scale-110`}
      />

      <Meta date={post.pubDate} minutes={post.readingMinutes} />

      <h3 className="relative mt-3 font-display text-xl font-semibold leading-snug text-cream transition group-hover:text-zekra-100">
        {post.title}
      </h3>
      <p className="relative mt-3 line-clamp-4 text-[13.5px] leading-relaxed text-cream/65">
        {post.excerpt}
      </p>

      <div className="relative mt-auto pt-5 inline-flex items-center gap-1.5 text-xs font-semibold text-zekra-200">
        Read on Medium
        <ArrowUpRight className="h-3.5 w-3.5 transition group-hover:translate-x-0.5 group-hover:-translate-y-0.5" />
      </div>
    </a>
  );
}

function Meta({ date, minutes, large = false }: { date: string; minutes: number; large?: boolean }) {
  const size = large ? "text-[11px]" : "text-[10px]";
  return (
    <div className={`relative flex items-center gap-2 uppercase tracking-[0.18em] text-cream/45 ${size}`}>
      <span>{formatDate(date)}</span>
      <span className="h-0.5 w-0.5 rounded-full bg-cream/30" />
      <span className="inline-flex items-center gap-1">
        <Clock className="h-3 w-3" />
        {minutes} min read
      </span>
    </div>
  );
}

function PlaceholderArt() {
  return (
    <div
      aria-hidden
      className="absolute inset-0 overflow-hidden bg-gradient-to-br from-zekra-700 via-ink-800 to-ink-900"
    >
      <div
        className="absolute inset-0 opacity-60"
        style={{
          backgroundImage:
            "radial-gradient(circle at 30% 30%, rgba(184,154,223,0.45), transparent 50%), radial-gradient(circle at 70% 70%, rgba(244,234,216,0.25), transparent 55%)",
        }}
      />
      <div className="absolute inset-0 grid place-items-center">
        <div className="grid h-24 w-24 place-items-center rounded-3xl bg-gradient-to-br from-zekra-400 to-zekra-700 font-display text-5xl text-cream shadow-2xl shadow-zekra-900/50">
          ذ
        </div>
      </div>
    </div>
  );
}
