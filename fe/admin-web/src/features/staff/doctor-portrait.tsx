import { useState } from 'react'
import { apiClient } from '../../shared/api/client'
import './doctor-portrait.css'

type Props = {
  doctorId: string
  rowVersion: string
  hasPortrait: boolean
  pending: string | null | undefined
  busy: boolean
  onChange: (value: string | null | undefined) => void
  onReading: (value: boolean) => void
}

async function encodePortrait(file: File) {
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type) || file.size > 10 * 1024 * 1024) {
    throw new Error('Chọn ảnh JPG, PNG hoặc WebP tối đa 10 MB.')
  }
  const image = await createImageBitmap(file)
  try {
    const ratio = Math.min(1, 900 / Math.max(image.width, image.height))
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(image.width * ratio))
    canvas.height = Math.max(1, Math.round(image.height * ratio))
    const drawing = canvas.getContext('2d')
    if (!drawing) throw new Error('Trình duyệt không xử lý được ảnh này.')
    drawing.fillStyle = '#fff'
    drawing.fillRect(0, 0, canvas.width, canvas.height)
    drawing.drawImage(image, 0, 0, canvas.width, canvas.height)
    for (const quality of [0.87, 0.72, 0.55]) {
      const base64 = canvas.toDataURL('image/jpeg', quality).split(',')[1]
      if (base64 && base64.length <= 409600) return base64
    }
    throw new Error('Ảnh quá lớn sau khi nén. Hãy chọn ảnh nhỏ hơn.')
  } finally {
    image.close()
  }
}

export function DoctorPortraitField({ doctorId, rowVersion, hasPortrait, pending, busy, onChange, onReading }: Props) {
  const [error, setError] = useState('')
  const [unavailableSrc, setUnavailableSrc] = useState('')
  const savedSrc = hasPortrait ? apiClient.publicCatalog.doctorPortraitUrl(doctorId, rowVersion) : ''
  const src = pending === undefined ? savedSrc : pending ? `data:image/jpeg;base64,${pending}` : ''
  return <fieldset className="staff-portrait wide">
    <legend>Ảnh bác sĩ</legend>
    <div className="staff-portrait-edit">
      <div className="staff-portrait-preview">
        {src && src !== unavailableSrc
          ? <img src={src} alt="Ảnh xem trước" onError={() => setUnavailableSrc(src)} />
          : <span>{src ? 'Đã lưu ảnh' : 'Chưa có ảnh'}</span>}
      </div>
      <div className="staff-portrait-input">
        <label>Chọn ảnh bác sĩ<input type="file" accept="image/jpeg,image/png,image/webp" disabled={busy}
          onChange={async (event) => {
            const file = event.currentTarget.files?.[0]
            event.currentTarget.value = ''
            if (!file) return
            onReading(true)
            setError('')
            try {
              onChange(await encodePortrait(file))
            } catch (error) {
              setError(error instanceof Error ? error.message : 'Không đọc được ảnh đã chọn.')
            } finally {
              onReading(false)
            }
          }} /></label>
        <small>JPG, PNG hoặc WebP · tối đa 10 MB. Chọn Lưu hồ sơ để áp dụng.</small>
        <div className="action-row">
          {src && <button type="button" className="secondary" disabled={busy} onClick={() => onChange(null)}>Gỡ ảnh</button>}
          {pending !== undefined && <button type="button" className="secondary" disabled={busy} onClick={() => onChange(undefined)}>Hoàn tác</button>}
        </div>
        {error && <p role="alert" className="form-error">{error}</p>}
      </div>
    </div>
  </fieldset>
}
