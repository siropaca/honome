import { copy } from '@honome/copy'
import type { Meal, Place, Position } from '../../mock/records'

/**
 * A place in words: the shop's or the area's name, 家, or 場所なし.
 * @param place - The place.
 * @returns The words.
 */
export function placeName(place: Place): string {
  if (place.type === 'shop' || place.type === 'area') return place.name
  return place.type === 'home' ? copy.place.home : copy.place.none
}

/**
 * Why the place is not known.
 * @param position - What is known of the position.
 * @param taken - Whether the photo is taken: before it, the words cannot be about 「この写真」.
 * @returns The words, or nothing when it is known or still being found.
 */
export function whyNoPlace(
  position: Position,
  taken: boolean,
): string | undefined {
  if (position === 'unnamed') return copy.place.unnamed
  if (position !== 'denied' && position !== 'missing') return undefined
  if (taken) return copy.place.noPosition
  return position === 'denied' ? copy.place.notAllowed : copy.place.notFound
}

/**
 * Whether where a meal is is still being found: it was kept before the answer came.
 * @param meal - The meal.
 * @returns True until it is known, or chosen.
 */
export function isLocating(meal: Meal): boolean {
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
 * A day in words.
 * @param day - The day.
 * @returns 今日, 昨日, or the date before that (11月25日).
 */
export function dayWord(day: Meal['day']): string {
  if (typeof day === 'object')
    return `${day.month}${copy.meal.month}${day.day}${copy.meal.day}`
  return day === 'today' ? copy.meal.today : copy.meal.yesterday
}

/**
 * A meal's day in words.
 * @param meal - The meal.
 * @returns 今日, 昨日, or its date.
 */
export function mealDay(meal: Meal): string {
  return dayWord(meal.day)
}

/**
 * When a meal began: the time of its first dish.
 * @param meal - The meal.
 * @returns The clock time.
 */
export function mealTime(meal: Meal): string {
  return meal.dishes.at(-1)?.time ?? ''
}

/**
 * Whose meal it is to the next shot.
 * @param meal - The meal.
 * @returns いまの食事 or 前の食事.
 */
export function mealKind(meal: Meal): string {
  return meal.now ? copy.meal.now : copy.meal.earlier
}

/**
 * The line over a meal's place on its sheet: いまの食事 · 今日 9:12 · 2品.
 * @param meal - The meal.
 * @returns The line.
 */
export function mealLine(meal: Meal): string {
  return [
    mealKind(meal),
    `${mealDay(meal)} ${mealTime(meal)}`,
    `${meal.dishes.length}${copy.meal.dishes}`,
  ].join(' · ')
}
