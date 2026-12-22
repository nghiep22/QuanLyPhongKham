import type { ReactNode } from 'react'

type CollapsiblePanelProps = {
  title: string
  detail?: string
  defaultOpen?: boolean
  scrollable?: boolean
  className?: string
  id?: string
  children: ReactNode
}

export function CollapsiblePanel({ title, detail, defaultOpen = true, scrollable = false, className = '', id, children }: CollapsiblePanelProps) {
  return <details id={id} className={`panel collapsible-panel ${className}`.trim()} open={defaultOpen}>
    <summary>
      <span className="collapsible-title">{title}</span>
      {detail && <span className="collapsible-detail">{detail}</span>}
    </summary>
    <div className={`collapsible-body${scrollable ? ' bounded-panel-body' : ''}`}
      role={scrollable ? 'region' : undefined} aria-label={scrollable ? `Danh sách ${title}` : undefined}
      tabIndex={scrollable ? 0 : undefined}>{children}</div>
  </details>
}
