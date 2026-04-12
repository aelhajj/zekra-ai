import { useCallback, useRef, useState } from 'react'
import { ImagePlus, Upload } from 'lucide-react'

import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'

interface UploadAreaProps {
  onUpload: (files: File[], label?: string) => void
  disabled?: boolean
}

export function UploadArea({ onUpload, disabled }: UploadAreaProps) {
  const [files, setFiles] = useState<File[]>([])
  const [label, setLabel] = useState('')
  const [dragOver, setDragOver] = useState(false)
  const inputRef = useRef<HTMLInputElement>(null)

  const addFiles = useCallback((incoming: FileList | null) => {
    if (!incoming) return
    const images = Array.from(incoming).filter((f) =>
      f.type.startsWith('image/'),
    )
    setFiles((prev) => [...prev, ...images])
  }, [])

  const handleDrop = useCallback(
    (e: React.DragEvent) => {
      e.preventDefault()
      setDragOver(false)
      addFiles(e.dataTransfer.files)
    },
    [addFiles],
  )

  const handleSubmit = () => {
    if (files.length === 0) return
    onUpload(files, label || undefined)
    setFiles([])
    setLabel('')
  }

  return (
    <div className="space-y-4">
      <div
        className={`flex min-h-48 cursor-pointer flex-col items-center justify-center rounded-lg border-2 border-dashed p-8 transition-colors ${
          dragOver
            ? 'border-primary bg-primary/5'
            : 'border-muted-foreground/25 hover:border-primary/50'
        }`}
        onDragOver={(e) => {
          e.preventDefault()
          setDragOver(true)
        }}
        onDragLeave={() => setDragOver(false)}
        onDrop={handleDrop}
        onClick={() => inputRef.current?.click()}
      >
        <ImagePlus className="mb-3 h-10 w-10 text-muted-foreground" />
        <p className="text-lg font-medium">Drop photos here</p>
        <p className="text-sm text-muted-foreground">
          or click to browse — JPG, PNG, HEIC
        </p>
        <input
          ref={inputRef}
          type="file"
          multiple
          accept="image/*"
          className="hidden"
          onChange={(e) => addFiles(e.target.files)}
        />
      </div>

      {files.length > 0 && (
        <div className="space-y-3">
          <p className="text-sm text-muted-foreground">
            {files.length} photo{files.length > 1 ? 's' : ''} selected
          </p>
          <div className="flex flex-wrap gap-2">
            {files.slice(0, 12).map((f, i) => (
              <div
                key={`${f.name}-${i}`}
                className="relative h-16 w-16 overflow-hidden rounded-md border"
              >
                <img
                  src={URL.createObjectURL(f)}
                  alt={f.name}
                  className="h-full w-full object-cover"
                />
              </div>
            ))}
            {files.length > 12 && (
              <div className="flex h-16 w-16 items-center justify-center rounded-md border text-sm text-muted-foreground">
                +{files.length - 12}
              </div>
            )}
          </div>

          <div className="max-w-sm space-y-1.5">
            <Label htmlFor="batch-label">Batch label (optional)</Label>
            <Input
              id="batch-label"
              placeholder='e.g. "Summer 2019 photos"'
              value={label}
              onChange={(e) => setLabel(e.target.value)}
            />
          </div>

          <Button onClick={handleSubmit} disabled={disabled}>
            <Upload className="mr-2 h-4 w-4" />
            Upload {files.length} photo{files.length > 1 ? 's' : ''}
          </Button>
        </div>
      )}
    </div>
  )
}
