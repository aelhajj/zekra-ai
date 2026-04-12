import { useMemo, useState } from 'react'
import { CheckCircle, GitMerge, Loader2, X } from 'lucide-react'

import type { Cluster, FaceCandidate, Person, ReviewPayload } from '@/lib/api'
import { Button } from '@/components/ui/button'
import { ClusterCard } from './ClusterCard'
import { MergeHint } from './MergeHint'

/** A cluster augmented with merge tracking info for display. */
interface DisplayCluster extends Cluster {
  /** IDs of the original clusters that were merged into this one. */
  sourceClusterIds: string[]
}

interface ReviewPanelProps {
  payload: ReviewPayload
  people: Person[]
  onSubmit: (labels: Record<string, string>, merges: [string, string][]) => void
  submitting?: boolean
}

/** Resolve a cluster ID through the redirect map to its root. */
function resolveRoot(id: string, redirect: Record<string, string>): string {
  let current = id
  while (redirect[current]) {
    current = redirect[current]
  }
  return current
}

/** Merge two date ranges, taking the min start and max end. */
function mergeDateRanges(
  ranges: ([string, string] | null)[],
): [string, string] | null {
  const valid = ranges.filter((r): r is [string, string] => r !== null)
  if (valid.length === 0) return null
  const starts = valid.map((r) => r[0])
  const ends = valid.map((r) => r[1])
  return [starts.sort()[0], ends.sort().reverse()[0]]
}

export function ReviewPanel({
  payload,
  people,
  onSubmit,
  submitting,
}: ReviewPanelProps) {
  // Labels: cluster_id → label value (references post-merge cluster IDs)
  const [labels, setLabels] = useState<Record<string, string>>(() => {
    const initial: Record<string, string> = {}
    for (const c of payload.clusters) {
      initial[c.cluster_id] = ''
    }
    return initial
  })

  // Merge tracking: [surviving_id, absorbed_id] pairs
  const [merges, setMerges] = useState<[string, string][]>([])

  // Manual merge selection: cluster IDs the caregiver has clicked to merge
  const [selected, setSelected] = useState<Set<string>>(new Set())

  // Build redirect map from merges for fast lookups
  const redirect = useMemo(() => {
    const map: Record<string, string> = {}
    for (const [surviving, absorbed] of merges) {
      map[absorbed] = surviving
    }
    // Resolve transitive chains
    for (const key of Object.keys(map)) {
      map[key] = resolveRoot(key, map)
    }
    return map
  }, [merges])

  // Compute display clusters by applying merges client-side
  const displayClusters = useMemo((): DisplayCluster[] => {
    const groups: Record<string, Cluster[]> = {}
    for (const c of payload.clusters) {
      const root = resolveRoot(c.cluster_id, redirect)
      if (!groups[root]) groups[root] = []
      groups[root].push(c)
    }

    return Object.entries(groups).map(([rootId, members]) => {
      if (members.length === 1) {
        return { ...members[0], sourceClusterIds: [members[0].cluster_id] }
      }

      // Combine members into a single display cluster
      return {
        cluster_id: rootId,
        face_ids: members.flatMap((m) => m.face_ids),
        representative_thumbnails: members
          .flatMap((m) => m.representative_thumbnails)
          .slice(0, 6),
        date_range: mergeDateRanges(members.map((m) => m.date_range)),
        sourceClusterIds: members.map((m) => m.cluster_id),
      }
    })
  }, [payload.clusters, redirect])

  // Compute merged candidates per display cluster
  const displayCandidates = useMemo((): Record<string, FaceCandidate[]> => {
    const result: Record<string, FaceCandidate[]> = {}
    for (const dc of displayClusters) {
      // Aggregate candidates from all source clusters, best score per person
      const seen: Record<string, FaceCandidate> = {}
      for (const sourceId of dc.sourceClusterIds) {
        for (const cand of payload.cluster_candidates[sourceId] ?? []) {
          if (!seen[cand.person_id] || cand.score > seen[cand.person_id].score) {
            seen[cand.person_id] = cand
          }
        }
      }
      result[dc.cluster_id] = Object.values(seen).sort(
        (a, b) => b.score - a.score,
      )
    }
    return result
  }, [displayClusters, payload.cluster_candidates])

  // Filter merge hints: hide if both clusters resolved to the same root
  const activeHints = useMemo(() => {
    return payload.merge_hints
      .filter((h) => {
        const rootA = resolveRoot(h.cluster_a_id, redirect)
        const rootB = resolveRoot(h.cluster_b_id, redirect)
        // Keep the hint visible even if merged (to show "Merged" badge)
        // but only if both clusters still exist in the original payload
        return rootA !== rootB || merges.some(
          ([s, a]) =>
            (s === h.cluster_a_id && a === h.cluster_b_id) ||
            (s === h.cluster_b_id && a === h.cluster_a_id),
        )
      })
      .sort((a, b) => b.score - a.score)
  }, [payload.merge_hints, redirect, merges])

  // Check if a hint pair is already merged
  const isMerged = (hintA: string, hintB: string): boolean => {
    const rootA = resolveRoot(hintA, redirect)
    const rootB = resolveRoot(hintB, redirect)
    return rootA === rootB
  }

  const handleChange = (clusterId: string, label: string) => {
    setLabels((prev) => ({ ...prev, [clusterId]: label }))
  }

  const handleMerge = (clusterAId: string, clusterBId: string) => {
    // Resolve to roots in case of chained merges
    const rootA = resolveRoot(clusterAId, redirect)
    const rootB = resolveRoot(clusterBId, redirect)
    if (rootA === rootB) return

    setMerges((prev) => [...prev, [rootA, rootB]])

    // Carry over label from A to the merged cluster (if B had one, A takes precedence)
    setLabels((prev) => {
      const next = { ...prev }
      // If A has no label but B does, adopt B's
      if (!next[rootA] && next[rootB]) {
        next[rootA] = next[rootB]
      }
      return next
    })
  }

  const handleUnmerge = (displayClusterId: string) => {
    // Remove all merges that point to this display cluster
    setMerges((prev) =>
      prev.filter(([surviving]) => {
        const root = resolveRoot(surviving, redirect)
        return root !== displayClusterId
      }),
    )
  }

  const handleToggleSelect = (clusterId: string) => {
    setSelected((prev) => {
      const next = new Set(prev)
      if (next.has(clusterId)) {
        next.delete(clusterId)
      } else {
        next.add(clusterId)
      }
      return next
    })
  }

  const handleMergeSelected = () => {
    const ids = Array.from(selected)
    if (ids.length < 2) return
    const [surviving, ...rest] = ids
    for (const absorbed of rest) {
      handleMerge(surviving, absorbed)
    }
    setSelected(new Set())
  }

  // Count labeled display clusters
  const labeledCount = displayClusters.filter(
    (dc) => labels[dc.cluster_id] && labels[dc.cluster_id] !== '',
  ).length
  const totalCount = displayClusters.length
  const allLabeled = labeledCount === totalCount

  const handleSubmit = () => {
    // Build resolved labels: each source cluster ID gets the display cluster's label
    const resolved: Record<string, string> = {}
    for (const dc of displayClusters) {
      const label = labels[dc.cluster_id] || 'skip'
      for (const sourceId of dc.sourceClusterIds) {
        resolved[sourceId] = label
      }
    }
    onSubmit(resolved, merges)
  }

  // Build display names for merge hints
  const clusterLabels: Record<string, string> = {}
  for (const dc of displayClusters) {
    const label = labels[dc.cluster_id]
    if (label && label !== 'skip') {
      if (label.startsWith('new:')) {
        clusterLabels[dc.cluster_id] = label.slice(4)
      } else {
        const person = people.find((p) => p.id === label)
        clusterLabels[dc.cluster_id] = person?.name ?? label.slice(0, 8)
      }
    }
  }
  // Also map original cluster IDs to their display cluster's label
  for (const c of payload.clusters) {
    const root = resolveRoot(c.cluster_id, redirect)
    if (clusterLabels[root]) {
      clusterLabels[c.cluster_id] = clusterLabels[root]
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
            {merges.length > 0 && (
              <span className="ml-1">
                ({merges.length} merge{merges.length > 1 ? 's' : ''} applied)
              </span>
            )}
          </p>
        </div>
        <Button onClick={handleSubmit} disabled={submitting}>
          {submitting ? (
            <Loader2 className="mr-2 h-4 w-4 animate-spin" />
          ) : (
            <CheckCircle className="mr-2 h-4 w-4" />
          )}
          {allLabeled ? 'Submit labels' : 'Submit (unlabeled \u2192 skip)'}
        </Button>
      </div>

      {/* Merge hints */}
      {activeHints.length > 0 && (
        <div className="space-y-2">
          {activeHints.map((hint) => (
            <MergeHint
              key={`${hint.cluster_a_id}-${hint.cluster_b_id}`}
              hint={hint}
              clusterLabels={clusterLabels}
              onMerge={handleMerge}
              merged={isMerged(hint.cluster_a_id, hint.cluster_b_id)}
            />
          ))}
        </div>
      )}

      {/* Manual merge toolbar */}
      {selected.size >= 2 && (
        <div className="sticky top-0 z-10 flex items-center gap-3 rounded-lg border bg-background/95 px-4 py-2.5 shadow-sm backdrop-blur">
          <GitMerge className="h-4 w-4 text-primary" />
          <span className="text-sm font-medium">
            {selected.size} clusters selected
          </span>
          <Button size="sm" onClick={handleMergeSelected}>
            Merge selected
          </Button>
          <Button
            size="sm"
            variant="ghost"
            onClick={() => setSelected(new Set())}
          >
            <X className="mr-1 h-3.5 w-3.5" />
            Cancel
          </Button>
        </div>
      )}

      {/* Cluster cards */}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {displayClusters.map((dc) => (
          <ClusterCard
            key={dc.cluster_id}
            cluster={dc}
            candidates={displayCandidates[dc.cluster_id] ?? []}
            people={people}
            value={labels[dc.cluster_id] ?? ''}
            onChange={handleChange}
            mergedCount={dc.sourceClusterIds.length}
            onUnmerge={
              dc.sourceClusterIds.length > 1
                ? () => handleUnmerge(dc.cluster_id)
                : undefined
            }
            selected={selected.has(dc.cluster_id)}
            onToggleSelect={() => handleToggleSelect(dc.cluster_id)}
          />
        ))}
      </div>
    </div>
  )
}
