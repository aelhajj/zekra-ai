import { Check, GitMerge } from 'lucide-react'

import type { MergeHint as MergeHintType } from '@/lib/api'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'

interface MergeHintProps {
  hint: MergeHintType
  /** Map cluster_id → current label so we can show names */
  clusterLabels: Record<string, string>
  /** Called when the caregiver accepts the merge suggestion */
  onMerge?: (clusterAId: string, clusterBId: string) => void
  /** Whether this pair has already been merged */
  merged?: boolean
}

export function MergeHint({
  hint,
  clusterLabels,
  onMerge,
  merged,
}: MergeHintProps) {
  const labelA = clusterLabels[hint.cluster_a_id] || hint.cluster_a_id.slice(0, 8)
  const labelB = clusterLabels[hint.cluster_b_id] || hint.cluster_b_id.slice(0, 8)

  return (
    <Alert>
      <GitMerge className="h-4 w-4" />
      <AlertDescription className="flex items-center gap-2">
        <span>
          <strong>{labelA}</strong> and <strong>{labelB}</strong> might be the
          same person
        </span>
        <Badge variant="secondary" className="text-xs">
          {Math.round(hint.score * 100)}% match
        </Badge>
        <span className="text-xs text-muted-foreground">({hint.reason})</span>
        {merged ? (
          <Badge variant="default" className="ml-auto text-xs">
            <Check className="mr-1 h-3 w-3" />
            Merged
          </Badge>
        ) : onMerge ? (
          <Button
            size="sm"
            variant="outline"
            className="ml-auto"
            onClick={() => onMerge(hint.cluster_a_id, hint.cluster_b_id)}
          >
            <GitMerge className="mr-1 h-3 w-3" />
            Merge
          </Button>
        ) : null}
      </AlertDescription>
    </Alert>
  )
}
