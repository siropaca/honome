import { samplePhotos as photos } from '@honome/fixtures'
import {
  type Arranged,
  keepArranged,
  move,
  openArrangement,
  pair,
  takeApart,
} from './arrange.ts'
import {
  type DaysStart,
  detail,
  history,
  list,
  mealSample,
  select,
  shot,
} from './dayScenes.ts'
import { withSync } from './meals.ts'
import {
  type ArrangeStart,
  type Meal,
  mealKey,
  type Records,
} from './records.ts'
import { defaultSync, type SyncState } from './sync.ts'

/*
 * Dishes recorded without a photo (stage 7), on every page a photo is shown: the patterns by the
 * last part of their path (/days/<state>). The name under a slip as well as on it is
 * chosen in the URL (?slip=both).
 */

/** A dish recorded by its name alone. */
function named(name: string, time: string) {
  return { name, time }
}

/** This morning, on the strip: the last dish and one before it have no photo. */
const morning = mealSample({
  id: 'slip-morning',
  day: 'today',
  now: true,
  place: '喫茶 こはく',
  dishes: [
    { ...shot(photos.latte, '9:12'), name: '本日のブレンド', feeling: 'like' },
    named('レモンのパウンドケーキ', '9:18'),
    shot(photos.toast, '9:24'),
    named('季節の果物とヨーグルトのグラノーラ', '9:31'),
  ],
})

/** An evening of both, one of them with a long name, and the last two of one and the same dish. */
const evening = mealSample({
  id: 'slip-evening',
  day: 'yesterday',
  place: '酒場 つきあかり',
  memo: '母の誕生日。個室で、2人で11,800円',
  dishes: [
    {
      ...shot(photos.sashimi, '19:30'),
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    {
      ...named('だし巻き', '19:42'),
      memo: '甘さは控えめで、だしがたっぷり。',
      feeling: 'like',
    },
    named('純米吟醸', '19:50'),
    named('新じゃがとベーコンのバターしょうゆ炒め 温泉卵のせ', '20:05'),
    shot(photos.fruit, '20:40'),
    named('果物の盛り合わせ', '20:42'),
  ],
})

/** A lunch without a single photo. */
const noodles = mealSample({
  id: 'slip-noodles',
  day: 'yesterday',
  place: 'そば処 みちくさ',
  memo: '並んで入った。',
  dishes: [
    { ...named('ざるそば', '12:20'), feeling: 'like' },
    named('野菜の天ぷら', '12:24'),
    named('そば湯', '12:45'),
  ],
})

/** One dish, without a photo. */
const soup = mealSample({
  id: 'slip-soup',
  day: { month: 12, day: 25 },
  place: { type: 'home' },
  memo: '寒かったので、しょうがを多めに。',
  dishes: [named('お茶漬け', '22:10')],
})

/** Names as long as they get, beside a photo. */
const course = mealSample({
  id: 'slip-course',
  day: { month: 12, day: 25 },
  place: '洋食 こまどり',
  dishes: [
    named(
      'とうもろこしの冷たいポタージュ 生ハムと焦がしバターのクルトンを添えて',
      '12:10',
    ),
    shot(photos.pouredWine, '12:18'),
    named('カベルネ・ソーヴィニヨン 2019 樽熟成18か月', '12:20'),
  ],
})

/** This morning without a single photo: on the strip its slips lie over each other. */
const breakfast = mealSample({
  id: 'slip-breakfast',
  day: 'today',
  now: true,
  place: { type: 'home' },
  dishes: [
    named('焼き鮭', '8:10'),
    named('豆腐の味噌汁', '8:12'),
    named('ほうじ茶', '8:30'),
  ],
})

const earlier = history.filter(({ day }) => day !== 'yesterday')
const past = [evening, noodles, soup, course, ...earlier]
const around: Partial<Records> = { meal: morning, past }

/** The id of a dish, counted from the earliest. */
function idOf(meal: Meal, index: number): string {
  return meal.dishes.at(-1 - index)?.id ?? ''
}

/** A meal's page, at a dish or at its top. */
function page(
  meal: Meal,
  index?: number,
  records: Partial<Records> = {},
  start?: DaysStart,
) {
  return detail(
    meal,
    { ...around, mealSelection: select(meal, index), ...records },
    start,
  )
}

/** 品を分ける・まとめる over a meal, with dishes chosen, counted from the earliest. */
function arrange(
  meal: Meal,
  chosen: readonly number[] = [],
  start: Partial<ArrangeStart> = {},
  records: Partial<Records> = {},
) {
  return page(meal, undefined, {
    arranging: {
      mealId: mealKey(meal),
      chosen: chosen.map((index) => idOf(meal, index)),
      settled: true,
      ...start,
    },
    ...records,
  })
}

/** The confirmation that takes a whole meal away. */
function removal(meal: Meal) {
  return page(meal, undefined, {
    mealRemoval: { mealId: mealKey(meal), layer: 'confirm', settled: true },
  })
}

/** The photo of the fruit and its name as one dish: what the day becomes. */
const opening = openArrangement({ meal: null, past }, mealKey(evening))
const paired =
  opening && pair(opening, new Set([idOf(evening, 4), idOf(evening, 5)]))
const pairedRecords: Partial<Records> = paired
  ? keepArranged(
      { meal: morning, past, mealSelection: null, shops: [], recentShops: [] },
      paired,
    )
  : {}
const pairedMeal =
  pairedRecords.past?.find((meal) => mealKey(meal) === mealKey(evening)) ??
  evening

/** The page an action on the evening ends in, telling what was done. */
function told(
  arranged: Arranged | undefined,
  day: readonly Meal[] = past,
  pinned = false,
) {
  if (!arranged) throw new Error('Nothing to do with the evening')
  const { kind, count } = arranged
  const kept = keepArranged(
    {
      meal: morning,
      past: day,
      mealSelection: null,
      shops: [],
      recentShops: [],
    },
    arranged,
  )
  return list({
    ...kept,
    mealSelection: kept.mealSelection && { ...kept.mealSelection, pinned },
    said: { kind, count },
  })
}

/** だし巻き goes to the lunch without a photo. */
const moved =
  opening && move(opening, new Set([idOf(evening, 1)]), mealKey(noodles))

/** The photo of the fruit and its name are two dishes again. */
const together = pairedRecords.past ?? past
const openedAgain = openArrangement(
  { meal: null, past: together },
  mealKey(evening),
)
const apart = openedAgain && takeApart(openedAgain, idOf(pairedMeal, 4))

/** The evening while the name of its second dish is taken out on its card. */
const unnamed: Meal = {
  ...evening,
  dishes: evening.dishes.map((dish) =>
    dish.id === idOf(evening, 1) ? { ...dish, name: undefined } : dish,
  ),
}

/** The patterns, beside the others of 日々. */
export const slipScenes = {
  'days-list-slip': list(around),
  'days-list-slip-only': list({
    meal: breakfast,
    past: [noodles, soup, course, ...earlier],
  }),
  /** At the photos on their way: every second one is still to come. */
  'days-list-slip-loading': list({ ...around, photosReceived: 2 }),
  'detail-slip': page(evening, 1),
  'detail-slip-long': page(course, 0),
  'detail-slip-only': page(noodles),
  'detail-slip-paired': page(pairedMeal, 4, pairedRecords),
  'detail-slip-moved': told(moved),
  /** Scrolled on, as the page is when its 「…」 is pressed: both dishes are in sight. */
  'detail-slip-apart': told(apart, together, true),
  'sheet-slip': list({ ...around, open: 'meal', mealSheetSettled: true }),
  'sheet-slip-only': list({
    ...around,
    meal: { ...noodles, day: 'today' },
    past: past.filter((meal) => meal !== noodles),
    open: 'meal',
    mealSheetSettled: true,
  }),
  'arrange-slip': arrange(evening),
  'arrange-slip-chosen': arrange(evening, [4, 5]),
  'arrange-slip-folded': arrange(evening, [1, 4], { folded: true }),
  'arrange-slip-apart': arrange(pairedMeal, [4], {}, pairedRecords),
  'dish-edit-slip': page(evening, 1, { editing: idOf(evening, 1) }),
  'dish-edit-slip-long': page(course, 0, { editing: idOf(course, 0) }),
  'dish-edit-slip-writing': page(evening, 1, {
    editing: idOf(evening, 1),
    cardStart: { writing: 'name' },
  }),
  /** The name taken out: ✓ cannot be pressed. */
  'dish-edit-slip-unnamed': page(unnamed, 1, {
    past: past.map((meal) => (meal === evening ? unnamed : meal)),
    editing: idOf(evening, 1),
    cardStart: { writing: 'name', before: evening.dishes.at(-2) },
  }),
  'memo-edit-slip': page(evening, undefined, {}, { memo: 'writing' }),
  'dish-remove-slip': page(evening, 1, { removing: idOf(evening, 1) }),
  /** The photo of the fruit goes with its name: both are told. */
  'dish-remove-slip-paired': page(pairedMeal, 4, {
    ...pairedRecords,
    removing: idOf(pairedMeal, 4),
  }),
  'dish-remove-slip-last': page(soup, 0, { removing: idOf(soup, 0) }),
  'remove-meal-slip': removal(evening),
  'remove-meal-slip-only': removal(noodles),
} satisfies Record<
  string,
  { readonly records: Partial<Records>; readonly start?: DaysStart }
>

/** 設定 while the dishes of the strip wait to be synced, two of them without a photo. */
export const slipSettingsScenes = {
  'sync-waiting-slip': {
    records: { meal: withSync(morning, 4, 'waiting'), past, online: false },
    sync: {
      ...defaultSync,
      progress: { kind: 'waiting', cause: 'offline' },
    },
  },
} satisfies Record<
  string,
  { readonly records: Partial<Records>; readonly sync: SyncState }
>
