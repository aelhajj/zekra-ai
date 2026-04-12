import { useCallback, useEffect, useState } from 'react'
import { ArrowLeft, Loader2 } from 'lucide-react'

import type { PhotoDetail, SessionDetail as SessionDetailType } from '@/lib/api'
import { getSessionDetail, thumbnailUrl } from '@/lib/api'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Separator } from '@/components/ui/separator'
import { PhotoCard } from './PhotoCard'

interface SessionDetailProps {
  threadId: string
  onBack: () => void
}

export function SessionDetail({ threadId, onBack }: SessionDetailProps) {
  const [detail, setDetail] = useState<SessionDetailType | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    setLoading(true)
    setError(null)
    getSessionDetail(threadId)
      .then(setDetail)
      .catch((err) => setError(err.message))
      .finally(() => setLoading(false))
  }, [threadId])

  const handlePhotoUpdated = useCallback(
    (updated: PhotoDetail) => {
      setDetail((prev) => {
        if (!prev) return prev
        return {
          ...prev,
          photos: prev.photos.map((p) =>
            p.photo_id === updated.photo_id ? updated : p,
          ),
        }
      })
    },
    [],
  )

  if (loading) {
    return (
      <div className="flex flex-col items-center gap-3 py-16">
        <Loader2 className="h-8 w-8 animate-spin text-primary" />
        <p className="text-sm text-muted-foreground">Loading session...</p>
      </div>
    )
  }

  if (error || !detail) {
    return (
      <div className="py-8 text-center">
        <p className="text-sm text-destructive">{error || 'Session not found'}</p>
        <Button variant="link" onClick={onBack} className="mt-2">
          Back to sessions
        </Button>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex items-center gap-3">
        <Button variant="ghost" size="icon" onClick={onBack}>
          <ArrowLeft className="h-4 w-4" />
        </Button>
        <div>
          <h2 className="text-lg font-semibold">
            Session {detail.thread_id.slice(0, 8)}
          </h2>
          <p className="text-sm text-muted-foreground">
            {detail.photo_count} photo{detail.photo_count !== 1 ? 's' : ''} —{' '}
            {new Date(detail.updated_at).toLocaleDateString()}
          </p>
        </div>
      </div>

      {/* Cluster results */}
      {detail.clusters.length > 0 && (
        <div className="space-y-3">
          <h3 className="text-sm font-medium">Cluster Results</h3>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {detail.clusters.map((cluster) => (
              <Card key={cluster.cluster_id}>
                <CardHeader className="pb-2">
                  <CardTitle className="flex items-center justify-between text-sm">
                    <span>
                      {cluster.face_count} face
                      {cluster.face_count > 1 ? 's' : ''}
                    </span>
                    {cluster.label === 'skip' ? (
                      <Badge variant="secondary">Skipped</Badge>
                    ) : cluster.cluster_id.startsWith('auto_') ? (
                      <Badge className="bg-blue-500/15 text-blue-700 dark:text-blue-400">
                        Auto-assigned
                      </Badge>
                    ) : (
                      <Badge className="bg-green-500/15 text-green-700 dark:text-green-400">
                        Labeled
                      </Badge>
                    )}
                  </CardTitle>
                </CardHeader>
                <CardContent className="space-y-2">
                  {/* Thumbnails */}
                  <div className="flex gap-1.5">
                    {cluster.thumbnails.map((path) => (
                      <img
                        key={path}
                        src={thumbnailUrl(path)}
                        alt="Face"
                        className="h-16 w-14 rounded border object-cover"
                      />
                    ))}
                  </div>

                  {/* Person assignment */}
                  {cluster.person_name && (
                    <p className="text-sm font-medium">{cluster.person_name}</p>
                  )}

                  {cluster.date_range && (
                    <p className="text-xs text-muted-foreground">
                      {cluster.date_range[0]} — {cluster.date_range[1]}
                    </p>
                  )}
                </CardContent>
              </Card>
            ))}
          </div>
        </div>
      )}

      <Separator />

      {/* Photo annotations */}
      {detail.photos.length > 0 && (
        <div className="space-y-3">
          <h3 className="text-sm font-medium">Photos</h3>
          <div className="grid gap-3 lg:grid-cols-2">
            {detail.photos.map((photo) => (
              <PhotoCard
                key={photo.photo_id}
                photo={photo}
                onUpdated={handlePhotoUpdated}
              />
            ))}
          </div>
        </div>
      )}
    </div>
  )
}
