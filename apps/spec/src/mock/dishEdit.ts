import type { SamplePhoto } from '@honome/fixtures'
import type { Dish } from './records.ts'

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
