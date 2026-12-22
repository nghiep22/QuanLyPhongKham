import { useEffect, useId, useRef, useState } from 'react'
import './report-charts.css'

type ChartTone = 'blue' | 'sky' | 'navy' | 'amber'
type ChartSeries = { label: string; tone: ChartTone }
type DailyReading = { date: string; values: number[] }

const dayMs = 86_400_000
const shortDate = new Intl.DateTimeFormat('vi-VN', { day: '2-digit', month: '2-digit', timeZone: 'UTC' })
const axisNumber = new Intl.NumberFormat('vi-VN', { notation: 'compact', maximumFractionDigits: 1 })

function periods(rows: DailyReading[], from: string, to: string, seriesCount: number) {
  const first = Date.parse(from)
  const last = Date.parse(to)
  const length = Math.round((last - first) / dayMs) + 1
  const daysPerPeriod = Math.max(1, Math.ceil(length / 12))
  const buckets = Array.from({ length: Math.ceil(length / daysPerPeriod) }, (_, index) => {
    const start = first + index * daysPerPeriod * dayMs
    const end = Math.min(last, start + (daysPerPeriod - 1) * dayMs)
    return { start, end, values: Array<number>(seriesCount).fill(0) }
  })
  for (const row of rows) {
    const bucket = buckets[Math.floor((Date.parse(row.date) - first) / (dayMs * daysPerPeriod))]
    row.values.forEach((value, index) => { if (bucket) bucket.values[index] += value })
  }
  return { buckets, daysPerPeriod }
}

export function DailyReportChart({ title, from, to, rows, series, formatValue, empty }: {
  title: string
  from: string
  to: string
  rows: DailyReading[]
  series: ChartSeries[]
  formatValue: (value: number) => string
  empty: string
}) {
  const titleId = useId()
  const chartScroller = useRef<HTMLDivElement>(null)
  const [selected, setSelected] = useState<number>()
  const { buckets, daysPerPeriod } = periods(rows, from, to, series.length)
  const values = buckets.flatMap((bucket) => bucket.values)
  const hasActivity = rows.some((row) => row.values.some((value) => value !== 0))
  const lower = Math.min(0, ...values)
  const upper = Math.max(0, ...values)
  const range = (upper - lower) || 1
  const baseline = (-lower / range) * 100
  const active = buckets.find((bucket) => bucket.start === selected)
    ?? buckets.findLast((bucket) => bucket.values.some((value) => value !== 0)) ?? buckets.at(-1)
  const activeStart = active?.start

  useEffect(() => {
    const scroller = chartScroller.current
    const activeColumn = scroller?.querySelector('[aria-pressed="true"]')
    if (!scroller || !activeColumn) return
    const viewport = scroller.getBoundingClientRect()
    const column = activeColumn.getBoundingClientRect()
    if (column.right > viewport.right) scroller.scrollLeft += column.right - viewport.right + 3
    if (column.left < viewport.left) scroller.scrollLeft -= viewport.left - column.left + 3
  }, [activeStart, hasActivity])

  return <figure className="stats-chart" aria-labelledby={titleId}>
    <figcaption className="stats-chart-heading">
      <div><h3 id={titleId}>{title}</h3>
        {daysPerPeriod > 1 && hasActivity && <small>Gộp theo khoảng {daysPerPeriod} ngày</small>}</div>
      {hasActivity && <ul className="stats-chart-legend" aria-label="Chú giải">{series.map(({ label, tone }) => (
        <li key={label}><span className={`stats-tone-${tone}`} />{label}</li>
      ))}</ul>}
    </figcaption>
    {!hasActivity || !active ? <p className="stats-chart-empty">{empty}</p> : <>
      <div className="stats-chart-grid">
        <div className="stats-chart-scale" aria-hidden="true">
          <span>{axisNumber.format(upper)}</span><span>{axisNumber.format(lower)}</span>
        </div>
        <div className="stats-chart-scroll" ref={chartScroller}>
          <div className="stats-chart-columns" style={{ gridTemplateColumns: `repeat(${buckets.length}, minmax(38px, 1fr))` }}>
            {buckets.map((bucket) => {
              const label = bucket.start === bucket.end ? shortDate.format(bucket.start)
                : `${shortDate.format(bucket.start)}–${shortDate.format(bucket.end)}`
              return <button key={bucket.start} type="button" className="secondary stats-chart-period"
                aria-pressed={active.start === bucket.start}
                aria-label={`${label}, ${series.map(({ label }, index) => `${label} ${formatValue(bucket.values[index])}`).join(', ')}`}
                onClick={() => setSelected(bucket.start)}>
                <span className="stats-chart-plot" aria-hidden="true">
                  <span className="stats-chart-zero" style={{ bottom: `${baseline}%` }} />
                  {series.map(({ label, tone }, index) => {
                    const value = bucket.values[index]
                    return <span key={label} className="stats-chart-mark">
                      <span className={`stats-tone-${tone}`} style={{
                        bottom: `${((Math.min(value, 0) - lower) / range) * 100}%`,
                        height: `${(Math.abs(value) / range) * 100}%`,
                      }} />
                    </span>
                  })}
                </span>
                <small aria-hidden="true">{shortDate.format(bucket.start)}</small>
              </button>
            })}
          </div>
        </div>
      </div>
      <div className="stats-chart-selection" aria-live="polite">
        <strong>{active.start === active.end ? shortDate.format(active.start)
          : `${shortDate.format(active.start)}–${shortDate.format(active.end)}`}</strong>
        {series.map(({ label }, index) => <span key={label}>{label} <b>{formatValue(active.values[index])}</b></span>)}
      </div>
    </>}
  </figure>
}

export function SummaryBars({ items, formatValue = (value) => value.toLocaleString('vi-VN') }: {
  items: (ChartSeries & { value: number })[]
  formatValue?: (value: number) => string
}) {
  const maximum = Math.max(1, ...items.map((item) => item.value))
  return <ul className="stats-summary-bars">
    {items.map(({ label, tone, value }) => <li key={label}>
      <span>{label}</span><strong>{formatValue(value)}</strong>
      <div aria-hidden="true"><span className={`stats-tone-${tone}`} style={{ width: `${(value / maximum) * 100}%` }} /></div>
    </li>)}
  </ul>
}
