import { copy } from '@honome/copy'
import {
  type DayKey,
  dayId,
  dayNote,
  dayOf,
  daysBetween,
  minuteOfDay,
} from '@honome/domain'
import { referenceDate } from '../../mock/dayClock.ts'
import type { Meal } from '../../mock/records.ts'
import { mealTime, nominalDate } from '../record/placeWords.ts'

export interface DayGroup {
  readonly key: string
  readonly day: DayKey
  readonly meals: Meal[]
}

/** The day and ordering time of the meal's first dish, in the mock's calendar. */
function began(meal: Meal): { readonly day: DayKey; readonly minute: number } {
  const [hour = 0, minute = 0] = mealTime(meal).split(':').map(Number)
  const date = nominalDate(meal.day)
  date.setUTCHours(hour, minute)
  const day = dayOf(date, 0) ?? referenceDate
  return { day, minute: minuteOfDay(hour, minute) }
}

/** Newest days and meals first, with meals after midnight still under the day they belong to. */
export function groupDays(meals: readonly Meal[]): DayGroup[] {
  const groups = new Map<string, DayGroup>()
  const dated = meals
    .map((meal) => ({ meal, ...began(meal) }))
    .sort(
      (a, b) =>
        dayId(b.day).localeCompare(dayId(a.day)) ||
        Number(b.meal.now) - Number(a.meal.now) ||
        b.minute - a.minute,
    )
  for (const { meal, day } of dated) {
    const key = dayId(day)
    const group = groups.get(key)
    if (group) group.meals.push(meal)
    else groups.set(key, { key, day, meals: [meal] })
  }
  return [...groups.values()]
}

/** The first day available in each month, in the list's order. */
export function monthStarts(groups: readonly DayGroup[]): readonly DayGroup[] {
  return groups.filter((group, index) => {
    const before = groups[index - 1]?.day
    return before?.y !== group.day.y || before.m !== group.day.m
  })
}

/** 今日 or 昨日 alone, and the date with its weekday for the days before (作り手の指摘、2026-12-28). */
export function dayWords(day: DayKey): string {
  const diff = daysBetween(day, referenceDate)
  if (diff === 0) return copy.meal.today
  if (diff === 1) return copy.meal.yesterday
  return fullDate(day)
}

/** The date with its weekday, for a day told apart from today. */
export function fullDate(day: DayKey): string {
  return dayNote(day, referenceDate)
}

/** When the meal was, on its paper. */
export function reviewWhen(meal: Meal): string {
  return [dayWords(began(meal).day), mealTime(meal)].join(' · ')
}

/** The date and time on the narrow paper after scrolling. */
export function pinnedWhen(meal: Meal): string {
  return `${dayWords(began(meal).day)} ${mealTime(meal)}`
}

/**
 * IDs whose photos are already here, newest meals and photos first, and of the dishes without a
 * photo, which wait for none.
 */
export function receivedPhotos(
  groups: readonly DayGroup[],
  count?: number,
): ReadonlySet<string> | undefined {
  if (count === undefined) return undefined
  const dishes = groups.flatMap(({ meals }) =>
    meals.flatMap(({ dishes }) => [...dishes].reverse()),
  )
  return new Set(
    [
      ...dishes.filter(({ photo }) => photo).slice(0, count),
      ...dishes.filter(({ photo }) => !photo),
    ].map(({ id }) => id),
  )
}
