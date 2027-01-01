import { copy } from '@honome/copy'
import { dayStartHour } from '../../../../../packages/domain/src/dates.ts'
import { referenceDate } from './dayClock.ts'
import type { Meal, Place } from './records.ts'

/**
 * A place in words: the shop's or the area's name, 家, or 場所なし.
 * @param place - The place.
 * @returns The words.
 */
function placeName(place: Place): string {
  if (place.type === 'shop' || place.type === 'area') return place.name
  return place.type === 'home' ? copy.place.home : copy.place.none
}

/**
 * Whether where a meal is is still being found: it was kept before the answer came.
 * @param meal - The meal.
 * @returns True until it is known, or chosen.
 */
function isLocating(meal: Meal): boolean {
  return meal.locating === true && meal.place.type === 'none'
}

/**
 * A meal's place in words; while it is being found, that it is, not 場所なし.
 * @param meal - The meal.
 * @returns The words.
 */
export function mealPlaceName(meal: Meal): string {
  return isLocating(meal) ? copy.place.locating : placeName(meal.place)
}

/**
 * When a meal began: the time of its first dish.
 * @param meal - The meal.
 * @returns The clock time.
 */
export function mealTime(meal: Meal): string {
  return meal.dishes.at(-1)?.time ?? ''
}

/** The fixture date before applying the early-morning cutoff. */
export function nominalDate(day: Meal['day']): Date {
  const { y, m, d } = referenceDate
  if (typeof day === 'object')
    return new Date(Date.UTC(day.year ?? y, day.month - 1, day.day))
  return new Date(Date.UTC(y, m - 1, d - (day === 'yesterday' ? 1 : 0)))
}

/** Whether a clock time is past midnight but still in the record day before. */
export function isAfterMidnight(time: string): boolean {
  return Number(/^([0-9]{1,2}):/.exec(time)?.[1]) < dayStartHour
}
