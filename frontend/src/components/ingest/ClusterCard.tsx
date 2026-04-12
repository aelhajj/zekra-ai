import { useState } from 'react'
import { Undo2 } from 'lucide-react'

import type { Cluster, FaceCandidate, Person } from '@/lib/api'
import { thumbnailUrl } from '@/lib/api'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'

type LabelMode = 'select' | 'new' | 'skip'

interface ClusterCardProps {
  cluster: Cluster
  candidates: FaceCandidate[]
  people: Person[]
  value: string // current label value
  onChange: (clusterId: string, label: string) => void
  /** Number of original clusters merged into this one (>1 means merged) */
  mergedCount?: number
  /** Called to undo the merge — splits back into original clusters */
  onUnmerge?: () => void
  /** Whether this card is selected for manual merge */
  selected?: boolean
  /** Called when the card is clicked in selection mode */
  onToggleSelect?: () => void
}

const confidenceColor: Record<string, string> = {
  high: 'bg-green-500/15 text-green-700 dark:text-green-400',
  low: 'bg-yellow-500/15 text-yellow-700 dark:text-yellow-400',
  none: 'bg-muted text-muted-foreground',
}

export function ClusterCard({
  cluster,
  candidates,
  people,
  value,
  onChange,
  mergedCount,
  onUnmerge,
  selected,
  onToggleSelect,
}: ClusterCardProps) {
  const [mode, setMode] = useState<LabelMode>(() => {
    if (value.startsWith('new:')) return 'new'
    if (value === 'skip' || value === '') return 'skip'
    return 'select'
  })
  const [newName, setNewName] = useState(() =>
    value.startsWith('new:') ? value.slice(4) : '',
  )

  const handleModeChange = (m: string) => {
    const nextMode = m as LabelMode
    setMode(nextMode)
    if (nextMode === 'skip') onChange(cluster.cluster_id, 'skip')
    if (nextMode === 'new') onChange(cluster.cluster_id, newName ? `new:${newName}` : '')
    if (nextMode === 'select') onChange(cluster.cluster_id, '')
  }

  const handlePersonSelect = (personId: string) => {
    onChange(cluster.cluster_id, personId)
  }

  const handleNewName = (name: string) => {
    setNewName(name)
    onChange(cluster.cluster_id, name ? `new:${name}` : '')
  }

  return (
    <Card
      className={`transition-colors ${
        selected
          ? 'ring-2 ring-primary bg-primary/5'
          : onToggleSelect
            ? 'cursor-pointer hover:ring-1 hover:ring-primary/50'
            : ''
      }`}
      onClick={onToggleSelect}
    >
      <CardHeader className="pb-3">
        <div className="flex items-center justify-between">
          <CardTitle className="text-base">
            Cluster — {cluster.face_ids.length} face
            {cluster.face_ids.length > 1 ? 's' : ''}
          </CardTitle>
          <div className="flex items-center gap-1.5">
            {mergedCount && mergedCount > 1 && (
              <Badge variant="secondary" className="text-xs">
                {mergedCount} merged
              </Badge>
            )}
            {onUnmerge && (
              <Button
                size="sm"
                variant="ghost"
                className="h-6 px-1.5"
                onClick={onUnmerge}
                title="Undo merge"
              >
                <Undo2 className="h-3.5 w-3.5" />
              </Button>
            )}
          </div>
        </div>
        {cluster.date_range && (
          <p className="text-xs text-muted-foreground">
            {cluster.date_range[0]} — {cluster.date_range[1]}
          </p>
        )}
      </CardHeader>
      <CardContent className="space-y-4" onClick={(e) => e.stopPropagation()}>
        {/* Thumbnails */}
        <div className="flex gap-2">
          {cluster.representative_thumbnails.map((path) => (
            <img
              key={path}
              src={thumbnailUrl(path)}
              alt="Face"
              className="h-24 w-20 rounded-md border object-cover"
            />
          ))}
        </div>

        {/* Candidates */}
        {candidates.length > 0 && (
          <div className="space-y-1.5">
            <p className="text-xs font-medium text-muted-foreground">
              Suggestions
            </p>
            <div className="flex flex-wrap gap-1.5">
              {candidates.map((c) => (
                <button
                  key={c.face_id}
                  type="button"
                  className="inline-flex items-center gap-1.5 rounded-md border px-2 py-1 text-sm transition-colors hover:bg-accent"
                  onClick={() => {
                    setMode('select')
                    handlePersonSelect(c.person_id)
                  }}
                >
                  {c.person_name}
                  <Badge
                    variant="secondary"
                    className={`text-xs ${confidenceColor[c.confidence]}`}
                  >
                    {Math.round(c.score * 100)}%
                  </Badge>
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Label control */}
        <div className="space-y-2">
          <Select value={mode} onValueChange={handleModeChange}>
            <SelectTrigger className="w-48">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="select">Existing person</SelectItem>
              <SelectItem value="new">New person</SelectItem>
              <SelectItem value="skip">Skip</SelectItem>
            </SelectContent>
          </Select>

          {mode === 'select' && (
            <div className="space-y-1.5">
              <Label className="text-xs">Choose person</Label>
              <Select value={value} onValueChange={handlePersonSelect}>
                <SelectTrigger>
                  <SelectValue placeholder="Select a person..." />
                </SelectTrigger>
                <SelectContent>
                  {people.map((p) => (
                    <SelectItem key={p.id} value={p.id}>
                      {p.name} — {p.relationship}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          )}

          {mode === 'new' && (
            <div className="space-y-1.5">
              <Label className="text-xs">Person name</Label>
              <Input
                placeholder="Enter name..."
                value={newName}
                onChange={(e) => handleNewName(e.target.value)}
              />
            </div>
          )}
        </div>
      </CardContent>
    </Card>
  )
}
