import type { IngestSession } from '@/lib/api'
import { Badge } from '@/components/ui/badge'
import { Separator } from '@/components/ui/separator'

interface SessionListProps {
  sessions: IngestSession[]
}

const statusVariant: Record<string, string> = {
  done: 'bg-green-500/15 text-green-700 dark:text-green-400',
  awaiting_review: 'bg-yellow-500/15 text-yellow-700 dark:text-yellow-400',
  failed: 'bg-red-500/15 text-red-700 dark:text-red-400',
}

export function SessionList({ sessions }: SessionListProps) {
  if (sessions.length === 0) return null

  return (
    <div className="space-y-3">
      <Separator />
      <h3 className="text-sm font-medium text-muted-foreground">
        Past sessions
      </h3>
      <div className="space-y-2">
        {sessions.map((s) => (
          <div
            key={s.thread_id}
            className="flex items-center justify-between rounded-md border px-3 py-2 text-sm"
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
            <Badge
              variant="secondary"
              className={statusVariant[s.status] ?? ''}
            >
              {s.status.replace('_', ' ')}
            </Badge>
          </div>
        ))}
      </div>
    </div>
  )
}
