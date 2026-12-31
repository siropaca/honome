import type { SamplePhoto } from '@honome/fixtures'
import { type Dish, type Meal, readRecords, updateRecords } from './records.ts'

/** What ✓ on a dish's card writes besides its words and its 好み: its photos. */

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
