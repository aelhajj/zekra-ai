import { useState } from 'react'
import { Loader2, Save } from 'lucide-react'

import type { PhotoDetail, PhotoUpdateData } from '@/lib/api'
import { photoUrl, thumbnailUrl, updatePhoto } from '@/lib/api'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Card, CardContent } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'

interface PhotoCardProps {
  photo: PhotoDetail
  onUpdated?: (photo: PhotoDetail) => void
}

export function PhotoCard({ photo, onUpdated }: PhotoCardProps) {
  const [caption, setCaption] = useState(photo.caption)
  const [location, setLocation] = useState(photo.location)
  const [occasion, setOccasion] = useState(photo.occasion)
  const [saving, setSaving] = useState(false)

  const dirty =
    caption !== photo.caption ||
    location !== photo.location ||
    occasion !== photo.occasion

  const handleSave = async () => {
    if (!dirty) return
    setSaving(true)
    try {
      const data: PhotoUpdateData = {}
      if (caption !== photo.caption) data.caption = caption
      if (location !== photo.location) data.location = location
      if (occasion !== photo.occasion) data.occasion = occasion
      const updated = await updatePhoto(photo.photo_id, data)
      onUpdated?.(updated)
    } finally {
      setSaving(false)
    }
  }

  return (
    <Card>
      <CardContent className="flex gap-4 p-4">
        {/* Photo */}
        <div className="shrink-0">
          <img
            src={photoUrl(photo.file_path)}
            alt={caption || 'Uploaded photo'}
            className="h-40 w-32 rounded-md border object-cover"
          />
          {photo.date_taken && (
            <p className="mt-1 text-center text-xs text-muted-foreground">
              {photo.date_taken}
            </p>
          )}
        </div>

        {/* Annotation form + faces */}
        <div className="flex min-w-0 flex-1 flex-col gap-3">
          {/* Detected faces */}
          {photo.faces.length > 0 && (
            <div className="flex flex-wrap gap-1.5">
              {photo.faces.map((face) => (
                <div
                  key={face.face_id}
                  className="flex items-center gap-1.5 rounded-md border px-2 py-1"
                >
                  <img
                    src={thumbnailUrl(face.thumbnail_path)}
                    alt={face.person_name || 'Unknown'}
                    className="h-6 w-5 rounded object-cover"
                  />
                  <Badge variant="secondary" className="text-xs">
                    {face.person_name || 'Unknown'}
                  </Badge>
                </div>
              ))}
            </div>
          )}

          {/* Editable fields */}
          <div className="space-y-2">
            <div className="space-y-1">
              <Label className="text-xs">Caption</Label>
              <Input
                placeholder="What's happening in this photo?"
                value={caption}
                onChange={(e) => setCaption(e.target.value)}
              />
            </div>
            <div className="flex gap-2">
              <div className="flex-1 space-y-1">
                <Label className="text-xs">Location</Label>
                <Input
                  placeholder="Where?"
                  value={location}
                  onChange={(e) => setLocation(e.target.value)}
                />
              </div>
              <div className="flex-1 space-y-1">
                <Label className="text-xs">Occasion</Label>
                <Input
                  placeholder="Birthday, Eid..."
                  value={occasion}
                  onChange={(e) => setOccasion(e.target.value)}
                />
              </div>
            </div>
          </div>

          {dirty && (
            <Button
              size="sm"
              className="w-fit"
              onClick={handleSave}
              disabled={saving}
            >
              {saving ? (
                <Loader2 className="mr-1.5 h-3.5 w-3.5 animate-spin" />
              ) : (
                <Save className="mr-1.5 h-3.5 w-3.5" />
              )}
              Save
            </Button>
          )}
        </div>
      </CardContent>
    </Card>
  )
}
