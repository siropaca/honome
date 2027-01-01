import type { SamplePhoto } from '@honome/fixtures'
import type { Dish } from './records.ts'

/**
 * Every photo of a dish, the first one first.
 * @param dish - The dish.
 * @returns None for a dish recorded by its name alone.
 */
export function dishPhotos(dish: Dish): readonly SamplePhoto[] {
  return dish.photo ? [dish.photo, ...(dish.morePhotos ?? [])] : []
}
