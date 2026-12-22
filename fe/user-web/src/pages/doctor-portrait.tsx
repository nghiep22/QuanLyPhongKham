import type { PublicDoctor } from '@clinic/generated-api-types'
import { useState } from 'react'
import { api } from '../api'

export function DoctorPortrait({ doctor, className }: {
  doctor: Pick<PublicDoctor, 'publicId' | 'fullName' | 'portraitVersion'>
  className: string
}) {
  const [failedUrl, setFailedUrl] = useState('')
  const url = doctor.portraitVersion ? api.publicCatalog.doctorPortraitUrl(doctor.publicId, doctor.portraitVersion) : ''
  const initials = doctor.fullName.trim().split(/\s+/).slice(-2).map((part) => part.charAt(0)).join('')

  return <div className={className} aria-hidden="true">
    {url && url !== failedUrl
      ? <img className="doctor-portrait-image" src={url} alt="" loading="lazy" onError={() => setFailedUrl(url)} />
      : <span>{initials}</span>}
  </div>
}
