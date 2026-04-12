import { useCallback, useEffect, useState } from 'react'
import { AlertCircle, CheckCircle2, Loader2 } from 'lucide-react'

import type { IngestResponse, IngestSession, Person, ReviewPayload } from '@/lib/api'
import {
  getReviewPayload,
  listPeople,
  listSessions,
  submitLabels,
  uploadPhotos,
} from '@/lib/api'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { ReviewPanel } from './ReviewPanel'
import { SessionDetail } from './SessionDetail'
import { SessionList } from './SessionList'
import { UploadArea } from './UploadArea'

type State = 'idle' | 'uploading' | 'review' | 'submitting' | 'done' | 'detail' | 'error'

export function IngestPage() {
  const [state, setState] = useState<State>('idle')
  const [error, setError] = useState<string | null>(null)
  const [threadId, setThreadId] = useState<string | null>(null)
  const [reviewPayload, setReviewPayload] = useState<ReviewPayload | null>(null)
  const [photoCount, setPhotoCount] = useState(0)
  const [people, setPeople] = useState<Person[]>([])
  const [sessions, setSessions] = useState<IngestSession[]>([])
  const [detailThreadId, setDetailThreadId] = useState<string | null>(null)

  // Load sessions + people on mount
  useEffect(() => {
    const load = async () => {
      try {
        const [sessionList, personList] = await Promise.all([
          listSessions(),
          listPeople(),
        ])
        setSessions(sessionList)
        setPeople(personList)
      } catch {
        // Non-critical — page still works without session history
      }
    }
    load()
  }, [])

  const handleResult = useCallback((res: IngestResponse) => {
    setThreadId(res.thread_id)
    setPhotoCount(res.photo_count)

    if (res.status === 'awaiting_review' && res.review_payload) {
      setReviewPayload(res.review_payload)
      setState('review')
    } else if (res.status === 'done') {
      setState('done')
    } else {
      setError(res.status === 'failed' ? 'Ingest pipeline failed' : 'Unexpected status')
      setState('error')
    }
  }, [])

  const handleUpload = useCallback(
    async (files: File[], label?: string) => {
      setState('uploading')
      setError(null)
      try {
        const res = await uploadPhotos(files, label)
        const updatedPeople = await listPeople()
        setPeople(updatedPeople)
        handleResult(res)
      } catch (err) {
        setError(err instanceof Error ? err.message : 'Upload failed')
        setState('error')
      }
    },
    [handleResult],
  )

  const handleSubmitLabels = useCallback(
    async (labels: Record<string, string>, merges: [string, string][] = []) => {
      if (!threadId) return
      setState('submitting')
      setError(null)
      try {
        const res = await submitLabels(threadId, labels, merges)
        handleResult(res)
        const [sessionList, personList] = await Promise.all([
          listSessions(),
          listPeople(),
        ])
        setSessions(sessionList)
        setPeople(personList)
      } catch (err) {
        setError(err instanceof Error ? err.message : 'Submit failed')
        setState('error')
      }
    },
    [threadId, handleResult],
  )

  const handleSelectSession = useCallback(
    async (tid: string) => {
      const session = sessions.find((s) => s.thread_id === tid)
      if (session?.status === 'awaiting_review') {
        // Resume review: fetch the interrupt payload from the graph checkpoint
        setError(null)
        try {
          const res = await getReviewPayload(tid)
          setThreadId(res.thread_id)
          setPhotoCount(res.photo_count)
          setReviewPayload(res.review_payload)
          setState('review')
        } catch (err) {
          setError(err instanceof Error ? err.message : 'Failed to load review')
          setState('error')
        }
        return
      }
      setDetailThreadId(tid)
      setState('detail')
    },
    [sessions],
  )

  const reset = () => {
    setState('idle')
    setError(null)
    setThreadId(null)
    setDetailThreadId(null)
    setReviewPayload(null)
    setPhotoCount(0)
  }

  return (
    <div className="flex-1 overflow-y-auto p-4">
      <div className="mx-auto max-w-5xl space-y-6">
        {/* Session detail view */}
        {state === 'detail' && detailThreadId && (
          <SessionDetail threadId={detailThreadId} onBack={reset} />
        )}

        {/* Error banner */}
        {state === 'error' && error && (
          <Alert variant="destructive">
            <AlertCircle className="h-4 w-4" />
            <AlertDescription className="flex items-center justify-between">
              {error}
              <button className="text-sm underline" onClick={reset}>
                Try again
              </button>
            </AlertDescription>
          </Alert>
        )}

        {/* Uploading spinner */}
        {state === 'uploading' && (
          <div className="flex flex-col items-center gap-3 py-16">
            <Loader2 className="h-8 w-8 animate-spin text-primary" />
            <p className="text-lg font-medium">Processing photos...</p>
            <p className="text-sm text-muted-foreground">
              Detecting faces, matching against known people, clustering
            </p>
          </div>
        )}

        {/* Upload area — shown in idle state */}
        {(state === 'idle' || state === 'error') && (
          <UploadArea onUpload={handleUpload} disabled={state !== 'idle'} />
        )}

        {/* Review */}
        {(state === 'review' || state === 'submitting') && reviewPayload && (
          <ReviewPanel
            payload={reviewPayload}
            people={people}
            onSubmit={handleSubmitLabels}
            submitting={state === 'submitting'}
          />
        )}

        {/* Done */}
        {state === 'done' && (
          <div className="flex flex-col items-center gap-3 py-16">
            <CheckCircle2 className="h-10 w-10 text-green-500" />
            <p className="text-lg font-medium">
              {photoCount} photo{photoCount > 1 ? 's' : ''} processed
              successfully
            </p>
            <div className="flex gap-3">
              {threadId && (
                <button
                  className="text-sm text-primary underline"
                  onClick={() => handleSelectSession(threadId)}
                >
                  View results
                </button>
              )}
              <button
                className="text-sm text-primary underline"
                onClick={reset}
              >
                Upload more photos
              </button>
            </div>
          </div>
        )}

        {/* Session history — hidden when viewing detail */}
        {state !== 'detail' && (
          <SessionList sessions={sessions} onSelect={handleSelectSession} />
        )}
      </div>
    </div>
  )
}
