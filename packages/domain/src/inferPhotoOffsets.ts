import { dayId, recordDayClock, recordLocalTimeMs } from './dates.ts'

export interface PhotoOffsetInput {
  readonly id: string
  readonly wallTime: string | null
  readonly offsetMinutes: number | null
  readonly isInJapan: boolean
  readonly selectedTimeZone: string
}

export interface PhotoOffsetReference {
  readonly atMs: number
  readonly offsetMinutes: number | null
  readonly wallTime?: string | null
}

export interface InferredPhotoTime {
  readonly atMs: number
  readonly offsetMinutes: number
}

interface Reference {
  readonly localMs: number
  readonly offsetMinutes: number
  readonly sourceOrder: number
}

/** Indexes a clock with a measured offset under its 05:00 recording day. */
function addReference(
  days: Map<string, Reference[]>,
  atMs: number | null,
  offsetMinutes: number | null,
  wallTime: string | null | undefined,
  sourceOrder: number,
): void {
  if (offsetMinutes === null) return
  const localMs = recordLocalTimeMs(atMs, offsetMinutes, wallTime)
  if (localMs === null) return
  const clock = recordDayClock(localMs, 0)
  if (!clock) return
  const key = dayId(clock.day)
  const reference = { localMs, offsetMinutes, sourceOrder }
  const list = days.get(key)
  if (list) list.push(reference)
  else days.set(key, [reference])
}

/** Compares the available evidence by local distance, source, local time and offset. */
function compareReferences(
  a: Reference,
  b: Reference,
  localMs: number,
): number {
  return (
    Math.abs(a.localMs - localMs) - Math.abs(b.localMs - localMs) ||
    a.sourceOrder - b.sourceOrder ||
    a.localMs - b.localMs ||
    a.offsetMinutes - b.offsetMinutes
  )
}

/** Reads the zone's UTC offset at an instant, including historical second precision. */
function zoneOffsetSeconds(
  format: Intl.DateTimeFormat,
  atMs: number,
): number | null {
  const name = format
    .formatToParts(atMs)
    .find((part) => part.type === 'timeZoneName')?.value
  if (name === 'GMT') return 0
  const parts = name?.match(/^GMT([+-])(\d{2}):(\d{2})(?::(\d{2}))?$/)
  if (!parts) return null
  const [, sign, hours, minutes, seconds] = parts
  return (
    (sign === '-' ? -1 : 1) *
    (Number(hours) * 3600 + Number(minutes) * 60 + Number(seconds ?? 0))
  )
}

/** Resolves the selection zone at the photo's local time. */
function selectionOffset(localMs: number, timeZone: string): number | null {
  let format: Intl.DateTimeFormat
  try {
    format = new Intl.DateTimeFormat('en-US', {
      timeZone,
      timeZoneName: 'longOffset',
    })
  } catch {
    return null
  }
  const before = zoneOffsetSeconds(format, localMs - 86_400_000)
  const after = zoneOffsetSeconds(format, localMs + 86_400_000)
  if (before === null || after === null) return null
  // A repeated clock time uses its first occurrence. A skipped clock time uses the pre-transition offset.
  const offset =
    zoneOffsetSeconds(format, localMs - before * 1_000) === before
      ? before
      : zoneOffsetSeconds(format, localMs - after * 1_000) === after
        ? after
        : before
  return Math.trunc(offset / 60)
}

/** Estimates comparison instants for photos with a wall time and no measured offset. */
export function inferPhotoOffsets(input: {
  readonly photos: readonly PhotoOffsetInput[]
  readonly records: readonly PhotoOffsetReference[]
  readonly nowMs: number
}): Record<string, InferredPhotoTime> {
  const { photos, records, nowMs } = input
  const days = new Map<string, Reference[]>()
  for (const record of records)
    addReference(days, record.atMs, record.offsetMinutes, record.wallTime, 0)
  for (const photo of photos)
    addReference(days, null, photo.offsetMinutes, photo.wallTime, 1)

  const result: [string, InferredPhotoTime][] = []
  for (const photo of photos) {
    if (photo.offsetMinutes !== null) continue
    const localMs = recordLocalTimeMs(null, null, photo.wallTime)
    if (localMs === null) continue
    const clock = recordDayClock(localMs, 0)
    if (!clock) continue
    let reference: Reference | undefined
    if (!photo.isInJapan) {
      for (const candidate of days.get(dayId(clock.day)) ?? []) {
        if (!reference || compareReferences(candidate, reference, localMs) < 0)
          reference = candidate
      }
    }
    const offsetMinutes = photo.isInJapan
      ? 540
      : (reference?.offsetMinutes ??
        selectionOffset(localMs, photo.selectedTimeZone))
    if (offsetMinutes === null) continue
    result.push([
      photo.id,
      {
        offsetMinutes,
        atMs: Math.min(nowMs, localMs - offsetMinutes * 60_000),
      },
    ])
  }
  return Object.fromEntries(result)
}
