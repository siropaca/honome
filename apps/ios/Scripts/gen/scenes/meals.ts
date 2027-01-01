import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import type { Dish, Meal, Place, Sync, Written } from './records.ts'

/**
 * Lines up dishes from their photos and times, all sent.
 * @param list - Photo and time, newest first.
 * @returns The dishes.
 */
function dishesOf(
  list: readonly (readonly [SamplePhoto, string])[],
): readonly Dish[] {
  return list.map(([photo, time]) => ({
    id: `${photo.key}-${time}`,
    photo,
    time,
    sync: 'sent',
    inRoll: true,
  }))
}

/**
 * A meal with some of its dishes written on.
 * @param meal - The meal.
 * @param words - What is written of each, newest first; nothing for one left as it is.
 * @returns The meal.
 */
function written(meal: Meal, words: readonly (Written | undefined)[]): Meal {
  return {
    ...meal,
    dishes: meal.dishes.map((d, i) => ({ ...d, ...words[i] })),
  }
}

/**
 * Four dishes this morning, each written on differently: both, the name, the 好み, neither.
 * @param place - Where it is.
 * @returns The meal.
 */
export function writtenMeal(place: Place): Meal {
  return written(
    {
      now: true,
      day: 'today',
      place,
      dishes: dishesOf([
        [photos.toast, '9:24'],
        [photos.latte, '9:20'],
        [photos.fruit, '9:16'],
        [photos.tea, '9:12'],
      ]),
    },
    [
      {
        name: '厚焼きたまごのサンド',
        memo: 'からしが少しきいている。\n次は温かいうちに食べたい。',
        feeling: 'love',
      },
      { name: '本日のブレンド' },
      { feeling: 'like' },
    ],
  )
}

/**
 * The same meal with its newest dishes in a state of sending.
 * @param meal - The meal.
 * @param count - How many of the newest.
 * @param sync - The state.
 * @returns The meal.
 */
export function withSync(meal: Meal, count: number, sync: Sync): Meal {
  return {
    ...meal,
    dishes: meal.dishes.map((d, i) => (i < count ? { ...d, sync } : d)),
  }
}
