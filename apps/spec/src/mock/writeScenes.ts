import { samplePhotos as photos } from '@honome/fixtures'
import {
  type DaysStart,
  detail,
  endedLunch,
  history,
  list,
  mealSample,
  select,
  shot,
} from './dayScenes.ts'
import { withSync } from './meals.ts'
import {
  type Dish,
  type Meal,
  mealKey,
  type Records,
  type Writing,
} from './records.ts'

/*
 * 写真なしで記録 (stage 7): the page a name is written on (/write/<state>), and the pages of 日々 it is
 * opened from and goes back to (/days/<state>).
 */

/** What is written in the flows. */
const cake = 'レモンのパウンドケーキ'
const omelette = 'だし巻き'
const egg = '半熟の味玉'
const longName = '新じゃがとベーコンのバターしょうゆ炒め 温泉卵のせ'
const longestName =
  'とうもろこしの冷たいポタージュ 生ハムと焦がしバターのクルトンを添えて'

const allowed: Records['permissions'] = {
  camera: 'allowed',
  location: 'allowed',
  photos: 'allowed',
}

/** This morning, still going on. */
const morning = mealSample({
  id: 'write-morning',
  day: 'today',
  now: true,
  place: '喫茶 こはく',
  dishes: [
    { ...shot(photos.latte, '9:12'), name: '本日のブレンド', feeling: 'like' },
  ],
})

/** Last night: a dish was forgotten. */
const evening = mealSample({
  id: 'write-evening',
  day: 'yesterday',
  place: '酒場 つきあかり',
  dishes: [
    {
      ...shot(photos.sashimi, '19:30'),
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    { ...shot(photos.redWine, '19:42'), name: '赤ワイン', feeling: 'like' },
    shot(photos.fruit, '19:50'),
  ],
})

const past = [evening, ...history.filter(({ day }) => day !== 'yesterday')]
const around = { meal: morning, past } satisfies Partial<Records>
const nowhere = { type: 'none' } as const
const shops = ['喫茶 こはく', '麺処 すずかけ', '洋食 こまどり']

/** A name as it is being written. */
function writing(name: string, rest: Partial<Writing> = {}): Writing {
  return { name, time: '9:41', day: 'today', ...rest }
}

/** A meal with one more dish, by its name alone. */
function withNamed(meal: Meal, name: string, sync: Dish['sync'] = 'sent') {
  const time = meal.now ? '9:41' : (meal.dishes[0]?.time ?? '')
  const dish: Dish = { id: 'write-new', name, time, sync, inRoll: false }
  return { ...meal, dishes: [dish, ...meal.dishes] }
}

/** The page of a meal, just after a dish was added to it. */
function added(meal: Meal, name: string, records: Partial<Records>) {
  const now = withNamed(meal, name)
  const put = (item: Meal) => (item === meal ? now : item)
  return detail(now, {
    ...records,
    meal: records.meal ? put(records.meal) : null,
    past: (records.past ?? []).map(put),
    mealSelection: select(now, now.dishes.length - 1),
    said: { kind: 'add', count: 1 },
  })
}

/** Christmas dinner at home, days ago. */
const before = history.find(({ day }) => typeof day === 'object') ?? evening

const toEvening = { to: evening }
const toMorning = { to: morning }
const lunchOver = { meal: endedLunch, past: [morningOver(), ...past] }

/** The same morning once the next meal has begun. */
function morningOver(): Meal {
  return { ...morning, now: false }
}

/** 写真なしで記録 in each of its looks. */
export const writeScenes = {
  empty: { records: { ...around, writing: writing('') } },
  name: { records: { ...around, writing: writing(cake) } },
  long: { records: { ...around, writing: writing(longName) } },
  longest: { records: { ...around, writing: writing(longestName) } },
  blank: { records: { ...around, writing: writing('　') } },
  /** The keyboard put away by 完了. */
  settled: {
    records: { ...around, writing: writing(cake) },
    start: { settled: true },
  },
  /** 新しい食事 chosen: where the phone is now, not the place of the meal before. */
  alone: {
    records: {
      ...around,
      writing: writing(omelette),
      carried: {
        place: { type: 'area', name: '水明町' },
        chosen: false,
        alone: true,
      },
    },
  },
  /** No meal that can be joined. */
  first: {
    records: { meal: null, past, area: '水明町', writing: writing(omelette) },
  },
  locating: {
    records: {
      meal: null,
      past,
      position: 'locating',
      writing: writing(omelette),
    },
  },
  'no-place': {
    records: {
      meal: null,
      past,
      writing: writing(omelette),
      carried: { place: nowhere, chosen: true, alone: false },
    },
  },
  denied: {
    records: {
      meal: null,
      past,
      position: 'denied',
      permissions: { ...allowed, location: 'denied' },
      writing: writing(omelette),
    },
  },
  'ask-location': {
    records: {
      position: 'locating',
      asking: 'location',
      permissions: { camera: 'ask', location: 'ask', photos: 'ask' },
      writing: writing(''),
    },
  },
  place: {
    records: {
      meal: null,
      past,
      area: '水明町',
      shops,
      writing: writing(omelette),
    },
    start: { place: true },
  },
  /** A shop not recorded before, by its name. */
  'place-typing': {
    records: {
      meal: null,
      past,
      area: '水明町',
      shops,
      writing: writing(omelette),
    },
    start: { place: true, typed: '小料理 ほたる' },
  },
  /** 家 was chosen there. */
  home: {
    records: {
      meal: null,
      past,
      writing: writing(omelette),
      carried: { place: { type: 'home' }, chosen: true, alone: false },
    },
  },
  /** Allowed, but not found. */
  missing: {
    records: {
      meal: null,
      past,
      position: 'missing',
      writing: writing(omelette),
    },
  },
  'place-denied': {
    records: {
      meal: null,
      past,
      position: 'denied',
      permissions: { ...allowed, location: 'denied' },
      recentShops: shops,
      writing: writing(omelette),
    },
    start: { place: true },
  },
  discard: {
    records: { ...around, writing: writing(cake) },
    start: { discarding: true },
  },
  failed: {
    records: { ...around, storageFull: true, writing: writing(cake) },
    start: { failed: true },
  },
  /** Opened again after the app was closed: all that was chosen is back. */
  resumed: {
    records: {
      ...around,
      shops,
      writing: writing(cake),
      carried: {
        place: { type: 'shop', name: '洋食 こまどり' },
        chosen: true,
        alone: true,
      },
    },
  },
  /** The same, the meal it was begun during over by now. */
  'resumed-earlier': {
    records: {
      meal: morningOver(),
      past,
      clock: '12:30',
      writing: writing(cake, { earlier: true }),
    },
  },
  'add-empty': { records: { ...around, writing: writing('', toEvening) } },
  'add-name': { records: { ...around, writing: writing(omelette, toEvening) } },
  /** To いまの食事, from its own page. */
  'add-now': { records: { ...around, writing: writing(omelette, toMorning) } },
  'add-long': { records: { ...around, writing: writing(longName, toEvening) } },
  'add-discard': {
    records: { ...around, writing: writing(omelette, toEvening) },
    start: { discarding: true },
  },
  'add-before': {
    records: { ...around, writing: writing(omelette, { to: before }) },
  },
  /** The meal was taken away on another device meanwhile. */
  'add-removed': {
    records: {
      meal: morning,
      past: past.filter((meal) => meal !== evening),
      writing: writing(omelette, toEvening),
    },
  },
  'add-sheet-empty': {
    records: {
      ...lunchOver,
      clock: '13:40',
      writing: writing('', { to: endedLunch, fromSheet: true }),
    },
  },
  'add-sheet-name': {
    records: {
      ...lunchOver,
      clock: '13:40',
      writing: writing(egg, { to: endedLunch, fromSheet: true }),
    },
  },
} satisfies Readonly<
  Record<
    string,
    {
      readonly records: Partial<Records>
      readonly start?: {
        readonly settled?: boolean
        readonly place?: boolean
        readonly typed?: string
        readonly discarding?: boolean
        readonly failed?: boolean
      }
    }
  >
>

const mealAfter = withNamed(morning, cake)
const eveningAlone: Meal = {
  ...evening,
  id: 'write-evening-alone',
  dishes: [
    {
      id: 'write-new',
      name: omelette,
      time: evening.dishes.at(-1)?.time ?? '',
      sync: 'sent',
      inRoll: false,
    },
  ],
}

/** The pages of 日々 before and after it, beside the other patterns there. */
export const writeDaysScenes = {
  'write-from-days': list(around),
  'write-from-menu': list({ ...around, open: 'menu' }),
  'write-kept': list({ ...around, meal: mealAfter, said: 'kept' }),
  'write-kept-offline': list({
    ...around,
    meal: withSync(mealAfter, 1, 'waiting'),
    said: 'kept',
    online: false,
  }),
  'write-after': list({ ...around, meal: mealAfter }),
  /** The first dish of a meal, without a photo and without a place. */
  'write-kept-no-place': list({
    past: [morningOver(), ...past],
    meal: {
      ...withNamed({ ...morning, id: 'write-first', dishes: [] }, omelette),
      place: nowhere,
    },
    said: 'kept',
  }),
  'write-detail': detail(evening, around),
  'write-detail-menu': detail(evening, {
    ...around,
    mealRemoval: { mealId: mealKey(evening), layer: 'menu', settled: true },
  }),
  'write-detail-add': detail(evening, {
    ...around,
    mealRemoval: { mealId: mealKey(evening), layer: 'add', settled: true },
  }),
  'write-now-add': detail(morning, {
    ...around,
    mealRemoval: { mealId: mealKey(morning), layer: 'add', settled: true },
  }),
  'write-added': added(evening, omelette, around),
  /** The meal was taken away on another device meanwhile: the dish is a meal of its own. */
  'write-added-alone': detail(eveningAlone, {
    meal: morning,
    past: [eveningAlone, ...past.filter((meal) => meal !== evening)],
    said: { kind: 'add', count: 1 },
  }),
  'write-from-strip': list({ ...lunchOver, clock: '13:40' }),
  'write-from-sheet': list({
    ...lunchOver,
    clock: '13:40',
    open: 'meal',
    mealSheetSettled: true,
  }),
  'write-sheet-menu': list({
    ...lunchOver,
    clock: '13:40',
    open: 'meal',
    mealSheetSettled: true,
    mealAdding: true,
  }),
  'write-sheet-added': added(endedLunch, egg, { ...lunchOver, clock: '13:40' }),
} satisfies Record<
  string,
  { readonly records: Partial<Records>; readonly start?: DaysStart }
>
