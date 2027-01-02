/**
 * Day rules (docs/design/direction.md "日付", docs/ux/recording.md):
 * a day starts at 5:00, so records between 0:00 and 5:00 belong to the previous day.
 */

/** Hour at which a new day starts. */
export const dayStartHour = 5

const weekdays = [
  '日曜日',
  '月曜日',
  '火曜日',
  '水曜日',
  '木曜日',
  '金曜日',
  '土曜日',
]

/** A calendar day as y/m/d (month is 1-based). */
export interface DayKey {
  readonly y: number
  readonly m: number
  readonly d: number
}

/**
 * Returns the capture day at a recorded UTC offset. The one-argument form serves legacy mocks.
 * @param at - The instant.
 * @param offsetMinutes - Recorded offset, or null if unknown.
 */
export function dayOf(at: Date): DayKey
export function dayOf(at: Date, offsetMinutes: number | null): DayKey | null
export function dayOf(at: Date, offsetMinutes?: number | null): DayKey | null {
  if (offsetMinutes === undefined) {
    const shifted = new Date(at.getTime() - dayStartHour * 3600000)
    return {
      y: shifted.getFullYear(),
      m: shifted.getMonth() + 1,
      d: shifted.getDate(),
    }
  }
  return recordDayClock(at.getTime(), offsetMinutes)?.day ?? null
}

/**
 * Turns a day key into a sortable string.
 * @param day - The day.
 * @returns "2026-11-29".
 */
export function dayId(day: DayKey): string {
  return `${day.y}-${String(day.m).padStart(2, '0')}-${String(day.d).padStart(2, '0')}`
}

/**
 * Counts whole days from `a` to `b`.
 * @param a - Earlier day.
 * @param b - Later day.
 * @returns b - a in days.
 */
export function daysBetween(a: DayKey, b: DayKey): number {
  const ta = Date.UTC(a.y, a.m - 1, a.d)
  const tb = Date.UTC(b.y, b.m - 1, b.d)
  return Math.round((tb - ta) / 86400000)
}

/**
 * The day heading: 今日, 昨日, or 11月25日 (with the year when it differs).
 * @param day - The day of the records.
 * @param today - Today's day.
 * @returns Heading text.
 */
export function dayHeading(day: DayKey, today: DayKey): string {
  const diff = daysBetween(day, today)
  if (diff === 0) return '今日'
  if (diff === 1) return '昨日'
  if (day.y !== today.y) return `${day.y}年${day.m}月${day.d}日`
  return `${day.m}月${day.d}日`
}

/**
 * A date with its weekday, always with a half-width space between them: 11月28日 土曜日.
 * @param day - The day.
 * @param today - Today's day (the year is added when it differs).
 * @returns Date and weekday.
 */
export function dayNote(day: DayKey, today: DayKey): string {
  const wd = weekdays[new Date(day.y, day.m - 1, day.d).getDay()]
  const year = day.y !== today.y ? `${day.y}年` : ''
  return `${year}${day.m}月${day.d}日 ${wd}`
}

/**
 * Short day for compact notes (rankings, the feeling card): 今日, 昨日, 11/03.
 * @param day - The day.
 * @param today - Today's day.
 * @returns Short label.
 */
export function shortDay(day: DayKey, today: DayKey): string {
  const diff = daysBetween(day, today)
  if (diff === 0) return '今日'
  if (diff === 1) return '昨日'
  if (day.y !== today.y) return `${day.y}年${day.m}月${day.d}日`
  return `${day.m}/${day.d}`
}

/**
 * Where a clock time stands in its day, which runs from 5:00 to 4:59: 5:00 is 0, 4:59 the last.
 * Times are compared this way when a day's 0:00 to 4:59 come after its 23:59.
 * @param hour - Hour (0-23).
 * @param minute - Minute.
 * @returns Minutes from the start of the day.
 */
export function minuteOfDay(hour: number, minute: number): number {
  return ((hour - dayStartHour + 24) % 24) * 60 + minute
}

/**
 * Clock time: 9:10, 19:30.
 * @param at - The moment.
 * @returns Hours and minutes.
 */
export function clockTime(at: Date): string {
  return `${at.getHours()}:${String(at.getMinutes()).padStart(2, '0')}`
}

/**
 * Weekday name of a day.
 * @param day - The day.
 * @returns 土曜日 など.
 */
export function weekdayOf(day: DayKey): string {
  return weekdays[new Date(day.y, day.m - 1, day.d).getDay()] ?? ''
}

/** Expresses a local clock on a UTC scale so wall times can be compared without a time zone. */
export function recordLocalTimeMs(
  atMs: number | null,
  offsetMinutes: number | null,
  wallTime?: string | null,
): number | null {
  if (
    wallTime &&
    /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{3})?$/.test(
      wallTime,
    )
  ) {
    const iso = `${wallTime.length === 19 ? `${wallTime}.000` : wallTime}Z`
    const parsed = new Date(iso)
    if (
      !iso.startsWith('0000-') &&
      Number.isFinite(parsed.getTime()) &&
      parsed.toISOString() === iso
    )
      return parsed.getTime()
  }
  if (
    atMs === null ||
    !Number.isFinite(atMs) ||
    offsetMinutes === null ||
    !Number.isInteger(offsetMinutes) ||
    Math.abs(offsetMinutes) > 840
  )
    return null
  return atMs + offsetMinutes * 60_000
}

/** Reads the local capture clock, using the recorded instant and offset when wall time is absent. */
export function recordDayClock(
  atMs: number | null,
  offsetMinutes: number | null,
  wallTime?: string | null,
) {
  const localMs = recordLocalTimeMs(atMs, offsetMinutes, wallTime)
  if (localMs === null) return null
  const local = new Date(localMs)
  const shifted = new Date(localMs - dayStartHour * 3_600_000)
  if (!Number.isFinite(local.getTime()) || !Number.isFinite(shifted.getTime()))
    return null
  const hour = local.getUTCHours()
  const minute = local.getUTCMinutes()
  return {
    day: {
      y: shifted.getUTCFullYear(),
      m: shifted.getUTCMonth() + 1,
      d: shifted.getUTCDate(),
    },
    hour,
    minute,
    minuteOfDay: minuteOfDay(hour, minute),
    msWithinMinute: local.getUTCSeconds() * 1_000 + local.getUTCMilliseconds(),
  }
}

/** Returns the next recording-day boundary at the given fixed offset. */
export function recordDayEnd(
  atMs: number,
  offsetMinutes: number | null,
): number | null {
  const clock = recordDayClock(atMs, offsetMinutes)
  if (!clock) return null
  const elapsed = clock.minuteOfDay * 60_000 + clock.msWithinMinute
  return atMs + (86_400_000 - elapsed)
}

interface RecordDayMealOrder {
  readonly id: string
  readonly atMs: number
  readonly clock: ReturnType<typeof recordDayClock>
  readonly isCurrent: boolean
}

/** Orders meals within a day, using the first live capture for each meal. */
export function compareRecordDayMeals(
  a: RecordDayMealOrder,
  b: RecordDayMealOrder,
): number {
  if (a.isCurrent !== b.isCurrent) return a.isCurrent ? -1 : 1
  return (
    (b.clock?.minuteOfDay ?? -1) - (a.clock?.minuteOfDay ?? -1) ||
    (b.clock?.msWithinMinute ?? -1) - (a.clock?.msWithinMinute ?? -1) ||
    b.atMs - a.atMs ||
    (a.id < b.id ? 1 : a.id > b.id ? -1 : 0)
  )
}
