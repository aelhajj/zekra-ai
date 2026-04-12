# Frontend — Claude Instructions

These supplement the root `CLAUDE.md`. Read that first.

## Stack

- React 19 + Vite + TypeScript
- Tailwind CSS v4 + shadcn/ui + Radix primitives
- lucide-react for icons
- `@ai-sdk/react` for chat streaming (`useChat` hook)
- No router library — tab-based nav in `App.tsx`
- No state management library — React hooks only (`useState`, `useMemo`, `useCallback`)

## Component patterns

- Functional components with hooks, no class components
- Props-based composition — state lifted to parent, children receive via props
- `useMemo` for expensive computed values (cluster merges, redirects)
- TypeScript interfaces for all props and domain models
- Components in `src/components/`, shadcn primitives in `src/components/ui/`
- Feature directories for complex features: `src/components/ingest/`

## Styling

- Tailwind utility classes, never inline styles or CSS modules
- `cn()` utility from `lib/utils.ts` for conditional classes (clsx + tailwind-merge)
- shadcn/ui `buttonVariants` CVA for component variants
- Theme variables in `index.css` — dark/light mode via `next-themes`
- Colors use CSS custom properties: `--primary`, `--background`, etc.

## Accessibility (critical for this app)

- **Target audience: elderly users with cognitive impairment**
- Minimum 48px touch targets on all interactive elements
- 4.5:1 contrast ratio minimum (WCAG AA)
- Sans-serif fonts, large text
- Linear navigation — no complex nested menus
- Clear, simple labels — no jargon or ambiguity

## API client

- All API calls in `src/lib/api.ts` — typed request/response interfaces
- Fetch-based, no axios
- Error handling: `if (!res.ok) throw new Error(...)`
- Helper functions: `thumbnailUrl()`, `photoUrl()` for asset paths
- Dev proxy in `vite.config.ts`: `/api`, `/thumbnails`, `/photos` → `localhost:8000`

## Available API endpoints

| Method | Path | Description |
|--------|------|-------------|
| POST | `/api/v1/ingest` | Upload photos, start ingestion pipeline |
| POST | `/api/v1/ingest/review` | Submit caregiver labels for review |
| GET | `/api/v1/ingest/sessions` | List recent ingest sessions |
| GET | `/api/v1/ingest/sessions/{thread_id}` | Get session detail (clusters + photos) |
| PUT | `/api/v1/photos/{photo_id}` | Update photo annotations |
| POST | `/api/v1/identify` | Upload photo → face match → person profile |
| POST | `/api/v1/chat/stream` | Chat with agent (SSE streaming) |
| GET | `/api/v1/people` | List all people |
| GET | `/api/v1/people/{person_id}` | Get person profile |
| POST | `/api/v1/meds/schedules` | Create medication schedule |
| POST | `/api/v1/meds/confirm` | Confirm a dose taken |
| GET | `/api/v1/meds/pending` | Pending doses for today |

## Chat

- Uses Vercel AI SDK: `useChat` hook with `TextStreamChatTransport`
- Streams from `/api/v1/chat/stream` via SSE
- Messages typed as user/assistant roles
