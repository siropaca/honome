import type { SamplePhoto } from '@honome/fixtures'
import {
  latestTime,
  moveInTime,
  stripAndPast,
  type TimeMove,
} from './dishTime.ts'
import {
  type Dish,
  type Meal,
  mealKey,
  type Records,
  readRecords,
  updateRecords,
} from './records.ts'

/** What ✓ on a dish's card writes besides its words and its 好み: its photos and its time. */

/**
 * Every photo of a dish, the first one first.
 * @param dish - The dish.
 * @returns At least one.
 */
export function dishPhotos(
  dish: Dish,
): readonly [SamplePhoto, ...SamplePhoto[]] {
  return [dish.photo, ...(dish.morePhotos ?? [])]
}

/** Every meal, the one of the strip first. */
function everyMeal({ meal, past }: Records): readonly Meal[] {
  return meal ? [meal, ...past] : past
}

/**
 * What a new time would do to a dish, before it is kept.
 * @param state - The records.
 * @param id - The dish.
 * @param time - The clock time.
 * @returns The move.
 */
export function timeMove(state: Records, id: string, time: string): TimeMove {
  return moveInTime(everyMeal(state), id, time)
}

/**
 * The last time a dish can be given: now, for one of today.
 * @param state - The records.
 * @param id - The dish.
 * @returns The clock time, or undefined for a dish of a day that is over.
 */
export function dishLatestTime(state: Records, id: string): string | undefined {
  return latestTime(everyMeal(state), id, state.clock)
}

/** Where a dish stands in its meal. */
function placeIn(meals: readonly Meal[], id: string): number {
  return Math.max(
    ...meals.map(({ dishes }) => dishes.findIndex((dish) => dish.id === id)),
  )
}

/**
 * Keeps the photos taken again on a dish's card.
 * @param id - The dish.
 * @param photos - All of its photos.
 */
export function replacePhotos(
  id: string,
  [photo, ...more]: readonly [SamplePhoto, ...SamplePhoto[]],
): void {
  const { meal, past, permissions } = readRecords()
  const change = (item: Meal): Meal => ({
    ...item,
    dishes: item.dishes.map((dish) =>
      dish.id === id
        ? {
            ...dish,
            photo,
            morePhotos: more.length > 0 ? more : undefined,
            // The camera takes every photo in its own shape.
            aspectRatio:
              photo.key === dish.photo.key ? dish.aspectRatio : undefined,
            inRoll: permissions.photos === 'allowed',
          }
        : dish,
    ),
  })
  updateRecords({ meal: meal && change(meal), past: past.map(change) })
}

/**
 * Keeps the time chosen on a dish's card, and with it the meal the dish is in. The page it was
 * edited on follows the dish, into its new meal or to its new place in the same one, so that what
 * was edited does not go out of sight.
 * @param id - The dish.
 * @param time - The clock time.
 */
export function changeDishTime(id: string, time: string): void {
  const state = readRecords()
  const move = timeMove(state, id, time)
  const { mealSelection } = state
  const meals = everyMeal(state)
  const from = meals.find(({ dishes }) => dishes.some((d) => d.id === id))
  const moved =
    move.kind !== 'same' || placeIn(meals, id) !== placeIn(move.meals, id)
  const to = move.kind === 'same' ? from : move.to
  const follows = moved && from && to && mealSelection?.mealId === mealKey(from)
  updateRecords({
    ...stripAndPast(move.meals, state.meal, state.clock),
    ...(follows
      ? { mealSelection: { mealId: mealKey(to), dishId: id, moved: time } }
      : {}),
  })
}
