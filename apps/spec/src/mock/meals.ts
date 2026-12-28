import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import type { Dish, Meal, Place, Sync, Written } from './records.ts'

/** The sample meals of stage 2: home, cafés and an izakaya, dishes and drinks. */

/** What the camera sees, one photo after another. */
export const cameraRoll: readonly SamplePhoto[] = [
  photos.latte,
  photos.toast,
  photos.fruit,
  photos.tea,
  photos.yogurt,
]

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

/** This morning at a café, two dishes. */
const morningDishes = dishesOf([
  [photos.toast, '9:24'],
  [photos.latte, '9:12'],
])

/**
 * The meal of this morning.
 * @param place - Where it is.
 * @param count - How many of its dishes there are (1 or 2).
 * @returns The meal.
 */
export function morningMeal(place: Place, count = 2): Meal {
  return {
    now: true,
    day: 'today',
    place,
    dishes: morningDishes.slice(-count),
  }
}

/** Breakfast at home. */
export const homeMeal: Meal = {
  now: true,
  day: 'today',
  place: { type: 'home' },
  dishes: dishesOf([
    [photos.homeBreakfast, '8:05'],
    [photos.coffee, '7:58'],
  ]),
}

/** A night out: ten dishes, beer among them. */
export const nightMeal: Meal = {
  now: false,
  day: 'yesterday',
  place: { type: 'shop', name: '酒場 つきあかり' },
  dishes: dishesOf([
    [photos.izakaya, '21:46'],
    [photos.gyoza, '21:30'],
    [photos.ramen, '21:08'],
    [photos.yakitori, '20:52'],
    [photos.udon, '20:31'],
    [photos.sashimi, '20:14'],
    [photos.fruit, '19:58'],
    [photos.homeBreakfast, '19:47'],
    [photos.tea, '19:39'],
    [photos.beer, '19:32'],
  ]),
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

/** The night out, five of its ten dishes written on, one at length. */
export const writtenNight: Meal = written(nightMeal, [
  { name: 'おまかせの小鉢', memo: '思ったより味が濃い。', feeling: 'notForMe' },
  { name: '焼き餃子', feeling: 'like' },
  undefined,
  { name: '焼き鳥の盛り合わせ', feeling: 'love' },
  undefined,
  {
    name: '季節の刺身と帆立の盛り合わせ 柚子の香り',
    memo: '帆立は表面だけさっと炙ってあって、中はほとんど生のまま。しょうゆより塩のほうが、甘さがよく分かる。\n柚子は皮だけでなく、果汁も少し入っているそう。家でまねするなら、先に塩をしてから、最後に合わせる。\n母が好きそうなので、次は一緒に来たい。',
    feeling: 'love',
  },
  undefined,
  undefined,
  undefined,
  { name: '生ビール' },
])

/** The same night weeks ago: its day is told by its date. */
export const pastMeal: Meal = { ...nightMeal, day: { month: 11, day: 25 } }

/** A long breakfast this morning: ten dishes, still going on. */
export const breakfastMeal: Meal = {
  now: true,
  day: 'today',
  place: { type: 'shop', name: '朝の食堂 ひなた' },
  dishes: dishesOf([
    [photos.fruit, '9:36'],
    [photos.yogurt, '9:31'],
    [photos.latte, '9:22'],
    [photos.toast, '9:10'],
    [photos.udon, '9:02'],
    [photos.sashimi, '8:55'],
    [photos.tea, '8:49'],
    [photos.homeBreakfast, '8:44'],
    [photos.gyoza, '8:41'],
    [photos.coffee, '8:38'],
  ]),
}

/** A night at a bar: twelve glasses much alike. */
export const glassesMeal: Meal = {
  now: true,
  day: 'today',
  place: { type: 'shop', name: 'バー 灯' },
  dishes: dishesOf([
    [photos.whisky, '23:52'],
    [photos.herbCocktail, '23:31'],
    [photos.pouredWine, '23:10'],
    [photos.redWine, '22:48'],
    [photos.whisky, '22:30'],
    [photos.sour, '22:11'],
    [photos.wineByLamp, '21:54'],
    [photos.spritz, '21:37'],
    [photos.herbCocktail, '21:20'],
    [photos.redWine, '21:02'],
    [photos.sour, '20:45'],
    [photos.beer, '20:26'],
  ]),
}

/** A night that goes on past midnight; until five it is still the same day. */
export const lateMeal: Meal = {
  now: true,
  day: 'today',
  place: { type: 'shop', name: 'バー 灯' },
  dishes: dishesOf([
    [photos.whisky, '1:05'],
    [photos.herbCocktail, '0:22'],
    [photos.pouredWine, '23:10'],
  ]),
}

/** One bowl on the way home, the place not known. */
export const oneBowlMeal: Meal = {
  now: false,
  day: 'yesterday',
  place: { type: 'area', name: '渋谷' },
  dishes: dishesOf([[photos.udon, '13:05']]),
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
