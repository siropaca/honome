import type { Feeling } from '@honome/domain'
import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import { writtenMeal } from './meals.ts'
import { type Meal, mealKey, type Place, type Records } from './records.ts'

export { referenceDate } from './dayClock.ts'

interface DishSample {
  /** Absent for a dish recorded by its name alone. */
  readonly photo?: SamplePhoto
  readonly time: string
  readonly name?: string
  readonly memo?: string
  readonly feeling?: Feeling
  readonly aspectRatio?: number
}

interface MealSample {
  readonly id: string
  readonly day: Meal['day']
  readonly place: Place | string
  readonly dishes: readonly DishSample[]
  readonly memo?: string
  readonly area?: string
  readonly now?: boolean
}

/** Makes a meal from its photos in capture order. */
function mealSample({
  id,
  place,
  dishes,
  now = false,
  ...meal
}: MealSample): Meal {
  return {
    ...meal,
    id,
    now,
    place: typeof place === 'string' ? { type: 'shop', name: place } : place,
    dishes: dishes
      .map((dish, index) => ({
        ...dish,
        id: `${id}-${index + 1}`,
        sync: 'sent' as const,
        inRoll: dish.photo !== undefined,
      }))
      .reverse(),
  }
}

/** A dish with just a photo and its time. */
function shot(photo: SamplePhoto, time: string): DishSample {
  return { photo, time }
}

/** A date before yesterday in this month's samples. */
function date(day: number): Meal['day'] {
  return { month: 12, day }
}

const home = { type: 'home' } as const
const nowhere = { type: 'none' } as const
const area = { type: 'area', name: '水明町' } as const

const cafe = mealSample({
  id: 'cafe',
  day: 'today',
  place: '喫茶 こはく',
  now: true,
  dishes: [{ ...shot(photos.latte, '9:12'), name: '本日のブレンド' }],
})

const tavern = mealSample({
  id: 'tavern',
  day: 'yesterday',
  place: '酒場 つきあかり',
  memo: '母の誕生日。個室で、2人で11,800円',
  dishes: [
    {
      ...shot(photos.sashimi, '19:30'),
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    { ...shot(photos.redWine, '19:42'), name: '赤ワイン', feeling: 'like' },
    shot(photos.fruit, '19:50'),
    {
      ...shot(photos.tea, '20:05'),
      name: 'お茶',
      memo: '香ばしくて、食事の合間にちょうどよかった。',
      feeling: 'like',
    },
    shot(photos.whisky, '20:18'),
    { ...shot(photos.ramen, '20:33'), memo: 'だしがよく効いていた。' },
    shot(photos.toast, '20:45'),
    shot(photos.latte, '21:05'),
    shot(photos.sashimi, '21:15'),
    shot(photos.ramen, '21:30'),
  ],
})

const lunch = mealSample({
  id: 'lunch',
  day: 'yesterday',
  place: area,
  dishes: [shot(photos.ramen, '12:10'), shot(photos.tea, '12:24')],
})

/** A meal that has ended today, whose dish the card at the top of 日々 asks about. */
const endedLunch = mealSample({
  id: 'ended-lunch',
  day: 'today',
  place: '麺処 すずかけ',
  dishes: [
    { ...shot(photos.ramen, '12:18'), name: 'しょうゆラーメン' },
    shot(photos.gyoza, '12:21'),
  ],
})
/** The same lunch: the ramen has its 好み, the other is to have none. */
const declinedLunch = {
  ...endedLunch,
  dishes: endedLunch.dishes.map((dish) =>
    dish.name
      ? { ...dish, feeling: 'love' as const }
      : { ...dish, declined: true },
  ),
}
const homeNight = mealSample({
  id: 'home-night',
  day: date(25),
  place: home,
  dishes: [
    shot(photos.ramen, '19:05'),
    shot(photos.fruit, '19:16'),
    shot(photos.whisky, '19:24'),
  ],
})
const homeMorning = mealSample({
  id: 'home-morning',
  day: date(25),
  place: home,
  dishes: [shot(photos.toast, '7:40')],
})
const noodles = mealSample({
  id: 'noodles',
  day: date(24),
  place: '麺処 すずかけ',
  dishes: [{ ...shot(photos.ramen, '12:18'), aspectRatio: 4 / 3 }],
})
const homeTea = mealSample({
  id: 'home-tea',
  day: date(24),
  place: home,
  dishes: [shot(photos.tea, '8:05')],
})
const dinner = mealSample({
  id: 'dinner',
  day: date(23),
  place: '洋食 こまどり',
  dishes: [shot(photos.toast, '19:10'), shot(photos.redWine, '19:20')],
})
const homeCafe = mealSample({
  id: 'home-cafe',
  day: date(23),
  place: home,
  dishes: [shot(photos.latte, '7:50')],
})
const noPlace = mealSample({
  id: 'no-place',
  day: 'today',
  place: nowhere,
  now: true,
  dishes: [shot(photos.latte, '9:05')],
})
const late = mealSample({
  id: 'late',
  day: 'today',
  place: '夜喫茶 ひとひら',
  dishes: [shot(photos.whisky, '2:10')],
})
const long = mealSample({
  id: 'long',
  day: 'today',
  now: true,
  place: 'The Lantern Coffee Roasters 星あかり通りの焙煎室',
  dishes: [
    shot(photos.latte, '10:30'),
    shot(photos.toast, '10:35'),
    shot(photos.fruit, '10:40'),
  ],
  memo: '久しぶりに朝ゆっくりできた日。窓辺でコーヒーをおかわりして、買っておいた本を読み進めた。帰る前に焼き菓子も買った。',
  area: '水明町',
})

const history = [
  tavern,
  lunch,
  homeNight,
  homeMorning,
  noodles,
  homeTea,
  dinner,
  homeCafe,
]

/** Older months start with different places and sets of photographs. */
const olderOpenings = [
  [dinner, homeNight, lunch],
  [noodles, homeCafe, dinner],
  [homeNight, lunch, tavern],
  [tavern, homeTea, noodles],
  [homeMorning, dinner, lunch],
  [lunch, tavern, homeNight],
] as const
const earlierMonths = Array.from({ length: 14 }, (_, index) => {
  // November back to October of the year before, so that the thumb crosses a year.
  const { year, month } =
    index < 11
      ? { year: 2026, month: 11 - index }
      : { year: 2025, month: 23 - index }
  const meals = olderOpenings[index % olderOpenings.length] ?? olderOpenings[0]
  const [first, second, next] = meals
  return [
    { meal: first, day: 14 },
    { meal: second, day: 14 },
    { meal: next, day: 13 },
    { meal: homeCafe, day: 8 },
    { meal: homeTea, day: 5 },
  ].map(({ meal, day }) => {
    const id = `${year}-${month}-${day}-${mealKey(meal)}`
    return {
      ...meal,
      id,
      day: { year, month, day },
      dishes: meal.dishes.map((dish) => ({ ...dish, id: `${id}-${dish.id}` })),
    }
  })
}).flat()
const monthsOfMeals = [...history, ...earlierMonths]

/** What is open above the meal when a pattern is first opened. */
export interface DaysStart {
  readonly dayKey?: string
  readonly monthThumb?: 'shown' | 'held'
  readonly trayEnd?: boolean
  readonly viewer?: string
  /** Which photo of the selected dish is shown, for one of two or more, counted from 0. */
  readonly photoShown?: number
  readonly memo?: 'writing' | 'discarding'
}

interface DaysPattern {
  readonly records: Partial<Records>
  readonly start?: DaysStart
}

/** Selects a meal by key, with the dish in capture order when given. */
function select(
  meal: Meal,
  index?: number,
  pinned?: boolean,
): Records['mealSelection'] {
  return {
    mealId: mealKey(meal),
    dishId: index === undefined ? undefined : meal.dishes.at(-1 - index)?.id,
    pinned,
  }
}

/** A pattern opening into the list. */
function list(records: Partial<Records> = {}, start?: DaysStart): DaysPattern {
  return { records: { meal: cafe, past: history, ...records }, start }
}

/** A lunch that is over, with a coffee before it: what the strip asks about. */
function asked(records: Partial<Records>): DaysPattern {
  return list({
    meal: endedLunch,
    past: [{ ...cafe, now: false }, ...history],
    ...records,
  })
}

/** The same lunch with a memo longer than the card has room for. */
const longMemoLunch: Meal = {
  ...endedLunch,
  dishes: endedLunch.dishes.map((dish) => ({
    ...dish,
    memo:
      dish.name &&
      [
        'スープは魚介が強めで、あとからしょうゆの香りが来る。',
        '麺は細めで、かたさはふつうにした。次はかためにしてみたい。',
        'チャーシューは2枚。1枚は炙ってあって香ばしい。',
        '味玉は黄身がとろっとしていて、スープと合わせるとおいしい。',
        '12時を過ぎると外まで並ぶので、11時半には着きたい。',
        '次に来たら、つけ麺も食べてみる。',
      ].join('\n'),
  })),
}

/** A pattern opening into a meal, optionally at a dish. */
function detail(
  meal = tavern,
  records: Partial<Records> = {},
  start?: DaysStart,
): DaysPattern {
  return list(
    {
      past: [
        meal,
        ...history.filter((other) => mealKey(other) !== mealKey(meal)),
      ],
      mealSelection: select(meal),
      ...records,
    },
    start,
  )
}

const later = select(tavern, 3)
const second = select(tavern, 1)
const dishWithMemo = tavern.dishes.at(-4)?.id
const mealsWithNames = writtenMeal(cafe.place)

/** A day before the first record, drawn with the very same rows as the list. */
export const exampleMeals = [
  { ...cafe, now: false },
  lunch,
  mealSample({
    id: 'example-breakfast',
    day: date(25),
    place: home,
    dishes: [
      shot(photos.toast, '7:40'),
      shot(photos.fruit, '7:45'),
      shot(photos.yogurt, '7:50'),
    ],
  }),
] as const

/** Direct entries to the list, the pages and the things opened from them. */
export const daysScenes = {
  list: list({ past: monthsOfMeals }),
  'strip-asks': asked({ meal: { ...endedLunch, asks: true } }),
  'strip-asks-no-place': asked({
    meal: { ...endedLunch, asks: true, place: { type: 'none' } },
  }),
  'strip-asks-long': asked({
    meal: {
      ...endedLunch,
      asks: true,
      place: long.place,
      dishes: endedLunch.dishes.map((dish) => ({ ...dish, sync: 'waiting' })),
    },
  }),
  /** Pressed, it opens as far as the words of its only dish. */
  'strip-asks-one': asked({
    meal: { ...endedLunch, asks: true, dishes: endedLunch.dishes.slice(1) },
  }),
  /** Pressed: the sheet with all of its dishes, or with the words open over its only one. */
  'strip-opened': asked({ open: 'meal' }),
  'strip-opened-one': asked({
    meal: { ...endedLunch, dishes: endedLunch.dishes.slice(1) },
    open: 'meal',
    feelingOpen: endedLunch.dishes[1]?.id,
  }),
  /** Its sheet was opened once, or the day changed: the strip names the meal again. */
  'strip-asked': asked({}),
  'feeling-asked': asked({
    open: 'meal',
    feelingOpen: endedLunch.dishes[0]?.id,
  }),
  'feeling-asked-long': asked({
    meal: {
      ...endedLunch,
      dishes: endedLunch.dishes.map((dish) => ({
        ...dish,
        name: dish.name && '燻製しょうゆの濃厚つけ麺 大盛り',
      })),
    },
    open: 'meal',
    feelingOpen: endedLunch.dishes[1]?.id,
  }),
  'feeling-declined': asked({ meal: declinedLunch, open: 'meal' }),
  'feeling-declined-open': asked({
    meal: declinedLunch,
    open: 'meal',
    feelingOpen: declinedLunch.dishes[0]?.id,
  }),
  'feeling-declined-card': asked({
    meal: declinedLunch,
    open: 'meal',
    editing: declinedLunch.dishes[0]?.id,
  }),
  'feeling-chosen': asked({
    meal: declinedLunch,
    open: 'meal',
    feelingOpen: declinedLunch.dishes[1]?.id,
  }),
  'feeling-card': asked({
    open: 'meal',
    editing: endedLunch.dishes[0]?.id,
  }),
  'feeling-card-long': asked({
    meal: longMemoLunch,
    open: 'meal',
    editing: longMemoLunch.dishes[1]?.id,
  }),
  'feeling-card-end': asked({
    meal: longMemoLunch,
    open: 'meal',
    editing: longMemoLunch.dishes[1]?.id,
    cardStart: { scrolled: true },
  }),
  'feeling-card-writing': asked({
    meal: declinedLunch,
    open: 'meal',
    editing: declinedLunch.dishes[0]?.id,
    cardStart: { writing: 'name' },
  }),
  scrolled: list({ past: monthsOfMeals }, { dayKey: '2026-12-27' }),
  'month-shown': list(
    { past: monthsOfMeals },
    { dayKey: '2026-09-14', monthThumb: 'shown' },
  ),
  'month-held': list(
    { past: monthsOfMeals },
    { dayKey: '2026-07-14', monthThumb: 'held' },
  ),
  'month-on-photo': list(
    { past: monthsOfMeals },
    { dayKey: '2026-03-14', monthThumb: 'shown' },
  ),
  'month-long-place': list(
    {
      past: monthsOfMeals.map((meal) =>
        meal.id?.startsWith('2026-4-13-')
          ? { ...long, id: 'april-long', day: meal.day, now: false }
          : meal,
      ),
    },
    { dayKey: '2026-04-14', monthThumb: 'shown' },
  ),
  'month-last-year': list(
    { past: monthsOfMeals },
    { dayKey: '2025-10-14', monthThumb: 'held' },
  ),
  empty: list({ meal: null, past: [] }),
  few: list({ past: [] }),
  'no-place': list({
    meal: noPlace,
    past: [{ ...tavern, place: nowhere }, lunch],
  }),
  'long-place': list({ meal: long }),
  'same-place': list({ meal: homeNight, past: [homeMorning, homeTea] }),
  'late-night': list({ past: [late, ...history] }),
  'many-photos': list({ meal: tavern, past: [] }, { trayEnd: true }),
  'loading-records': list({ meal: null, past: [], restoring: true }),
  'loading-photos': list({ photosReceived: 0 }),
  'receiving-photos': list({ photosReceived: 3 }),
  detail: detail(),
  'detail-from-photo': detail(tavern, { mealSelection: later }),
  'detail-pinned': detail(tavern, { mealSelection: select(tavern, 4, true) }),
  'detail-one': detail(noodles),
  'detail-long': detail(long, { meal: long, past: history }),
  'detail-late': detail(late, { meal: late, past: history }),
  'last-year': list({
    meal: { ...dinner, day: { year: 2025, month: 12, day: 23 } },
    past: [],
  }),
  'detail-bright': detail(homeMorning),
  'duo-month': detail(
    tavern,
    { past: monthsOfMeals },
    { dayKey: '2026-09-14', monthThumb: 'shown' },
  ),
  'detail-no-place': detail({ ...tavern, place: nowhere }),
  'detail-loading': detail(tavern, { photosReceived: 0 }),
  'meal-sheet': list({ meal: mealsWithNames, open: 'meal' }),
  'meal-sheet-name': list({
    meal: mealsWithNames,
    open: 'meal',
    editing: mealsWithNames.dishes.find((dish) => !dish.name)?.id,
    cardStart: { writing: 'name' },
  }),
  'photo-viewer': detail(
    tavern,
    { mealSelection: second },
    { viewer: second?.dishId },
  ),
  'dish-menu': detail(tavern, {
    mealSelection: select(tavern, 3, true),
    dishMenu: dishWithMemo,
  }),
  'dish-edit': detail(tavern, { mealSelection: later, editing: dishWithMemo }),
  'dish-feeling': detail(tavern, {
    mealSelection: select(tavern, 3, true),
    feelingOpen: dishWithMemo,
  }),
  'memo-start': detail(noodles, {}, { memo: 'writing' }),
  'memo-writing': detail(tavern, {}, { memo: 'writing' }),
  'memo-discarding': detail(tavern, {}, { memo: 'discarding' }),
} satisfies Record<string, DaysPattern>

export {
  detail,
  endedLunch,
  history,
  list,
  long,
  mealSample,
  noodles,
  select,
  shot,
  tavern,
}
