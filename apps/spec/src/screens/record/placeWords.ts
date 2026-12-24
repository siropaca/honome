import { copy } from '@honome/copy'
import type { Meal, Place } from '../../mock/records'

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
 * A day in words.
 * @param day - The day.
 * @returns 今日 or 昨日.
 */
export function dayWord(day: Meal['day']): string {
  return day === 'today' ? copy.meal.today : copy.meal.yesterday
}

/**
 * A meal's day in words.
 * @param meal - The meal.
 * @returns 今日 or 昨日.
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
