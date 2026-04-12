import { useState } from 'react'
import { CheckCircle, Loader2 } from 'lucide-react'

import type { Person, ReviewPayload } from '@/lib/api'
import { Button } from '@/components/ui/button'
import { ClusterCard } from './ClusterCard'
import { MergeHint } from './MergeHint'

interface ReviewPanelProps {
  payload: ReviewPayload
  people: Person[]
  onSubmit: (labels: Record<string, string>) => void
  submitting?: boolean
}

export function ReviewPanel({
  payload,
  people,
  onSubmit,
  submitting,
}: ReviewPanelProps) {
  const [labels, setLabels] = useState<Record<string, string>>(() => {
    const initial: Record<string, string> = {}
    for (const c of payload.clusters) {
      initial[c.cluster_id] = ''
    }
    return initial
  })

  const handleChange = (clusterId: string, label: string) => {
    setLabels((prev) => ({ ...prev, [clusterId]: label }))
  }

  // A cluster is labeled if it has a non-empty value
  const labeledCount = Object.values(labels).filter((v) => v !== '').length
  const totalCount = payload.clusters.length
  const allLabeled = labeledCount === totalCount

  const handleSubmit = () => {
    // Default unlabeled clusters to "skip"
    const resolved: Record<string, string> = {}
    for (const [id, val] of Object.entries(labels)) {
      resolved[id] = val || 'skip'
    }
    onSubmit(resolved)
  }

  // Build display names for merge hints
  const clusterLabels: Record<string, string> = {}
  for (const c of payload.clusters) {
    const label = labels[c.cluster_id]
    if (label && label !== 'skip') {
      if (label.startsWith('new:')) {
        clusterLabels[c.cluster_id] = label.slice(4)
      } else {
        const person = people.find((p) => p.id === label)
        clusterLabels[c.cluster_id] = person?.name ?? label.slice(0, 8)
      }
    }
  }

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h2 className="text-lg font-semibold">Review Clusters</h2>
          <p className="text-sm text-muted-foreground">
            {labeledCount} of {totalCount} cluster
            {totalCount > 1 ? 's' : ''} labeled
          </p>
        </div>
        <Button onClick={handleSubmit} disabled={submitting}>
          {submitting ? (
            <Loader2 className="mr-2 h-4 w-4 animate-spin" />
          ) : (
            <CheckCircle className="mr-2 h-4 w-4" />
          )}
          {allLabeled ? 'Submit labels' : 'Submit (unlabeled → skip)'}
        </Button>
      </div>

      {/* Merge hints */}
      {payload.merge_hints.length > 0 && (
        <div className="space-y-2">
          {payload.merge_hints
            .sort((a, b) => b.score - a.score)
            .map((hint) => (
              <MergeHint
                key={`${hint.cluster_a_id}-${hint.cluster_b_id}`}
                hint={hint}
                clusterLabels={clusterLabels}
              />
            ))}
        </div>
      )}

      {/* Cluster cards */}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {payload.clusters.map((cluster) => (
          <ClusterCard
            key={cluster.cluster_id}
            cluster={cluster}
            candidates={payload.cluster_candidates[cluster.cluster_id] ?? []}
            people={people}
            value={labels[cluster.cluster_id] ?? ''}
            onChange={handleChange}
          />
        ))}
      </div>
    </div>
  )
}
