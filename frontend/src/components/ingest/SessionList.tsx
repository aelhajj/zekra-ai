import { ChevronRight } from 'lucide-react'

import type { IngestSession } from '@/lib/api'
import { Badge } from '@/components/ui/badge'
import { Separator } from '@/components/ui/separator'

interface SessionListProps {
  sessions: IngestSession[]
  onSelect?: (threadId: string) => void
}

const statusVariant: Record<string, string> = {
  done: 'bg-green-500/15 text-green-700 dark:text-green-400',
  awaiting_review: 'bg-yellow-500/15 text-yellow-700 dark:text-yellow-400',
  failed: 'bg-red-500/15 text-red-700 dark:text-red-400',
}

export function SessionList({ sessions, onSelect }: SessionListProps) {
  if (sessions.length === 0) return null

  return (
    <div className="space-y-3">
      <Separator />
      <h3 className="text-sm font-medium text-muted-foreground">
        Past sessions
      </h3>
      <div className="space-y-2">
        {sessions.map((s) => (
          <button
            key={s.thread_id}
            type="button"
            className="flex w-full items-center justify-between rounded-md border px-3 py-2 text-left text-sm transition-colors hover:bg-accent"
            onClick={() =>
              (s.status === 'done' || s.status === 'awaiting_review') &&
              onSelect?.(s.thread_id)
            }
            disabled={s.status !== 'done' && s.status !== 'awaiting_review'}
          >
            <div className="space-y-0.5">
              <p className="font-mono text-xs text-muted-foreground">
                {s.thread_id.slice(0, 8)}
              </p>
              <p>
                {s.photo_count} photo{s.photo_count !== 1 ? 's' : ''} —{' '}
                {new Date(s.updated_at).toLocaleDateString()}
              </p>
            </div>
            <div className="flex items-center gap-2">
              <Badge
                variant="secondary"
                className={statusVariant[s.status] ?? ''}
              >
                {s.status.replace('_', ' ')}
              </Badge>
              {(s.status === 'done' || s.status === 'awaiting_review') && (
                <ChevronRight className="h-4 w-4 text-muted-foreground" />
              )}
            </div>
          </button>
        ))}
      </div>
    </div>
  )
}
