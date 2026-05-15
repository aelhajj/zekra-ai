# Zekra — marketing site

Next.js 14 + Tailwind + Framer Motion. Static-friendly, deploys to Vercel or Railway with no config.

## Run locally

```bash
cd website
npm install
npm run dev      # http://localhost:3000
npm run build    # static-ish optimized build
npm start        # serves the production build
```

## Deploy

### Vercel (recommended)

```bash
npx vercel --prod    # from this directory
```

The root `vercel.json` already declares the Next.js framework + commands.
Vercel auto-detects everything else.

### Railway

Railway picks up `railway.json` automatically. From the dashboard:

1. **New Project → Deploy from GitHub repo** → choose `zekra-ai`.
2. Set **Root Directory** to `website/`.
3. Hit deploy. Nixpacks builds with `npm ci && npm run build`, runs `npm start`.

Or via CLI:

```bash
railway link
railway up
```

## Updating

- **Real app screenshot** lives at [public/screens/patient_home.png](public/screens/patient_home.png). Replace with a fresh capture and rebuild.
- **HTML mockup screens** live in [components/screens/Screens.tsx](components/screens/Screens.tsx). Update the JSX to keep them visually aligned with the actual Flutter UI in `flutter/lib/ui/`.
- **Download URLs** are constants at the top of [components/Download.tsx](components/Download.tsx). Point `APK_URL` at the GitHub release once you publish one.
- **Story copy** in [components/Story.tsx](components/Story.tsx) — change the name/dedication if needed.

## Stack

- Next.js 14 (App Router, RSC)
- Tailwind CSS 3.4
- Framer Motion 11 for animation
- Lucide icons
- Custom `PhoneFrame` component + Tailwind-only mockup screens (no external image libraries)
