import { GitMerge } from 'lucide-react'

import type { MergeHint as MergeHintType } from '@/lib/api'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Badge } from '@/components/ui/badge'

interface MergeHintProps {
  hint: MergeHintType
  /** Map cluster_id → current label so we can show names */
  clusterLabels: Record<string, string>
}

export function MergeHint({ hint, clusterLabels }: MergeHintProps) {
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
      </AlertDescription>
    </Alert>
  )
}
