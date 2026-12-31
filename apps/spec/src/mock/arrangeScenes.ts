import { samplePhotos as photos } from '@honome/fixtures'
import {
  type Arrangement,
  keepArrangement,
  merge,
  mergeChosen,
  move,
  openArrangement,
  pair,
  split,
} from './arrange.ts'
import {
  type DaysStart,
  detail,
  endedLunch,
  history,
  list,
  mealSample,
  select,
  shot,
  tavern,
} from './dayScenes.ts'
import {
  type ArrangeStart,
  type Dish,
  type Meal,
  mealKey,
  type Records,
} from './records.ts'

/** Five dishes of the evening, two of which belong to the bar after it. */
const evening: Meal = { ...tavern, dishes: tavern.dishes.slice(-5) }

/** The bar the same evening, recorded as a meal of its own. */
const bar = mealSample({
  id: 'bar',
  day: 'yesterday',
  place: 'バー ひともし',
  area: '水明町',
  memo: '2軒目。カウンターで1杯ずつ',
  dishes: [
    { ...shot(photos.herbCocktail, '21:50'), name: '本日のカクテル' },
    shot(photos.spritz, '22:15'),
  ],
})

/** The evening with a bottle and its glass taken one after the other: the name on one, the 好み on the other. */
const bottle: Meal = {
  ...evening,
  dishes: evening.dishes.map((dish, index) => {
    if (index === 3)
      return {
        ...dish,
        photo: photos.pouredWine,
        name: 'カベルネ・ソーヴィニヨン 2019 樽熟成18か月',
        feeling: undefined,
      }
    if (index === 2)
      return { ...dish, photo: photos.redWine, feeling: 'like' as const }
    return dish
  }),
}

/** The same with a name on both. */
const bothNamed: Meal = {
  ...bottle,
  dishes: bottle.dishes.map((dish, index) =>
    index === 2 ? { ...dish, name: '赤ワイン' } : dish,
  ),
}

/** A long evening: nineteen photos, much alike. */
const long = mealSample({
  id: 'long-evening',
  day: 'yesterday',
  place: tavern.place,
  memo: tavern.memo,
  dishes: [
    { ...shot(photos.sashimi, '18:02'), name: 'お造りの盛り合わせ' },
    {
      ...shot(photos.pouredWine, '18:10'),
      name: 'カベルネ・ソーヴィニヨン 2019 樽熟成18か月',
    },
    shot(photos.fruit, '18:21'),
    { ...shot(photos.gyoza, '18:34'), name: '焼き餃子' },
    shot(photos.beer, '18:40'),
    shot(photos.yakitori, '18:52'),
    { ...shot(photos.redWine, '19:05'), feeling: 'like' },
    shot(photos.izakaya, '19:16'),
    { ...shot(photos.whisky, '19:27'), name: 'モルトの水割り' },
    shot(photos.toast, '19:38'),
    shot(photos.sour, '19:50'),
    shot(photos.wineByLamp, '20:01'),
    { ...shot(photos.tea, '20:12'), name: 'お茶' },
    shot(photos.ramen, '20:20'),
    shot(photos.herbCocktail, '20:29'),
    shot(photos.spritz, '20:36'),
    shot(photos.udon, '20:44'),
    shot(photos.coffee, '20:52'),
    shot(photos.yogurt, '20:58'),
  ],
})

const [, lunch, ...earlier] = history
const beside = lunch ? [lunch] : []

/** What 場所を変更 offers. */
const near = {
  area: '水明町',
  shops: ['バー ひともし', '酒場 つきあかり', '洋食 こまどり'],
}

/** The records with this meal between the lunch and the bar, or alone in its day. */
function recordsWith(meal: Meal, alone = false): Pick<Records, 'past'> {
  return {
    past: alone ? [meal, ...earlier] : [bar, meal, ...beside, ...earlier],
  }
}

/** The ids of dishes, counted from the earliest. */
function ids(meal: Meal, ...order: readonly number[]): string[] {
  const dishes: readonly Dish[] = [...meal.dishes].reverse()
  return order.flatMap((index) => dishes[index]?.id ?? [])
}

/** The page over the meal's own, already in place. */
function arrange(
  meal: Meal,
  start: Omit<ArrangeStart, 'mealId' | 'done' | 'settled'> = {},
  act?: (arrangement: Arrangement) => Arrangement,
  alone = false,
): { readonly records: Partial<Records>; readonly start?: DaysStart } {
  const records = recordsWith(meal, alone)
  const opening = openArrangement({ meal: null, ...records }, mealKey(meal))
  return detail(meal, {
    ...records,
    ...near,
    arranging: {
      ...start,
      mealId: mealKey(meal),
      done: opening && act?.(opening),
      settled: true,
    },
  })
}

/** 日々 at yesterday, so that every meal of the evening is in sight before and after an action. */
const atYesterday: DaysStart = { dayKey: '2026-12-27' }

/** 日々 with this meal between the lunch and the bar. */
function listed(meal: Meal) {
  return list({ ...recordsWith(meal), ...near }, atYesterday)
}

/** The meal's own page, opened from 日々 at a dish or at its top. */
function page(meal: Meal, index?: number, records: Partial<Records> = {}) {
  return detail(meal, {
    ...recordsWith(meal),
    ...near,
    mealSelection: select(meal, index),
    ...records,
  })
}

/** What ✓ leaves behind: the records after an action, the meal's page over them, and the list. */
function kept(
  meal: Meal,
  act: (arrangement: Arrangement) => Arrangement,
  index?: number,
) {
  const { past } = recordsWith(meal)
  const opening = openArrangement({ meal: null, past }, mealKey(meal))
  if (!opening) throw new Error(`No meal to arrange: ${mealKey(meal)}`)
  const records = keepArrangement(
    {
      meal: list().records.meal ?? null,
      past,
      mealSelection: select(meal, index),
      shops: near.shops,
      recentShops: [],
    },
    act(opening),
  )
  return {
    records,
    page: detail(meal, { ...near, ...records }),
    list: list({ ...near, ...records, mealSelection: null }, atYesterday),
  }
}

/** Splits the last two dishes of the evening off. */
function splitOff(arrangement: Arrangement): Arrangement {
  return split(arrangement, new Set(ids(evening, 3, 4)))
}

/** Moves the last dish of the evening to the bar. */
function moveLast(arrangement: Arrangement): Arrangement {
  return move(arrangement, new Set(ids(evening, 4)), mealKey(bar))
}

/** Merges the evening and the bar whole. */
function mergeBar(arrangement: Arrangement): Arrangement {
  return merge(arrangement, mealKey(bar))
}

const single: Meal = { ...evening, dishes: evening.dishes.slice(-1) }
const bottleAndGlass = ids(bottle, 1, 2)

/** Makes the bottle and its glass one dish. */
function pairBottle(arrangement: Arrangement): Arrangement {
  return pair(arrangement, new Set(bottleAndGlass))
}

/** The bottle and its glass as one dish, recorded. */
const pairedMeal = (() => {
  const { past } = recordsWith(bottle)
  const opening = openArrangement({ meal: null, past }, mealKey(bottle))
  const done = opening && pairBottle(opening)
  return done?.meals.find((meal) => mealKey(meal) === mealKey(bottle)) ?? bottle
})()

const afterSplit = kept(evening, splitOff)
const afterMove = kept(evening, moveLast)
const afterMerge = kept(evening, mergeBar)
const afterPair = kept(bottle, pairBottle, 1)

/** The meal split off: the tea and the whisky, at the shop of the evening. */
const splitMeal =
  afterSplit.records.past?.find(({ dishes }) =>
    dishes.some(({ id }) => id === ids(evening, 3)[0]),
  ) ?? evening

/** Its own page at its top, with what its 「…」 opens. */
function splitPage(layer?: 'menu' | 'place') {
  return detail(splitMeal, {
    ...near,
    ...afterSplit.records,
    mealSelection: select(splitMeal),
    mealRemoval: layer && {
      mealId: mealKey(splitMeal),
      layer,
      settled: layer === 'menu',
    },
  })
}

/** 品を分ける・まとめる, and what opens it. */
export const arrangeScenes = {
  /** The way to each action and what ✓ leaves, on one and the same meal. */
  'days-list-arrange': listed(evening),
  'detail-arrange': page(evening),
  'detail-split': afterSplit.page,
  'days-list-split': afterSplit.list,
  /** The meal split off is given the shop it was at. */
  'detail-split-new': splitPage(),
  'detail-split-new-menu': splitPage('menu'),
  'detail-split-new-place': splitPage('place'),
  'days-list-split-place': list(
    {
      ...near,
      past: afterSplit.records.past?.map((meal) =>
        meal === splitMeal
          ? { ...meal, place: { type: 'shop', name: '洋食 こまどり' } }
          : meal,
      ),
    },
    atYesterday,
  ),
  'detail-moved': afterMove.page,
  'days-list-moved': afterMove.list,
  'detail-merged': afterMerge.page,
  'days-list-merged': afterMerge.list,
  'days-list-pair': listed(bottle),
  'detail-pair': page(bottle, 1),
  'detail-pair-menu': page(bottle, 1, {
    mealRemoval: { mealId: mealKey(bottle), layer: 'menu', settled: true },
  }),
  'detail-paired': afterPair.page,
  'days-list-paired': afterPair.list,
  /** The menu of 「…」 over a meal of a day with others. */
  'detail-menu': detail(evening, {
    ...recordsWith(evening),
    ...near,
    mealRemoval: { mealId: mealKey(evening), layer: 'menu', settled: true },
  }),
  'detail-menu-one': detail(single, {
    past: [single, ...earlier],
    mealRemoval: { mealId: mealKey(single), layer: 'menu', settled: true },
  }),
  'detail-place': detail(evening, {
    ...recordsWith(evening),
    ...near,
    mealRemoval: { mealId: mealKey(evening), layer: 'place' },
  }),
  'detail-photos-menu': page(pairedMeal, 1, {
    dishMenu: ids(pairedMeal, 1)[0],
  }),
  'sheet-previous': list({
    meal: endedLunch,
    open: 'meal',
    mealSheetSettled: true,
  }),
  /** 場所を変更 pressed on that sheet. */
  'sheet-previous-place': list({
    ...near,
    meal: endedLunch,
    open: 'mealPlace',
  }),
  arrange: arrange(evening),
  'arrange-alone': arrange(evening, {}, undefined, true),
  'arrange-one': arrange(evening, { chosen: ids(evening, 4) }),
  'arrange-two': arrange(evening, { chosen: ids(evening, 3, 4) }),
  'arrange-three': arrange(evening, { chosen: ids(evening, 2, 3, 4) }),
  'arrange-all': arrange(evening, { chosen: ids(evening, 0, 1, 2, 3, 4) }),
  'arrange-split': arrange(evening, {}, splitOff),
  'arrange-merged-places': arrange(evening, {}, mergeBar),
  'arrange-moved': arrange(evening, {}, moveLast),
  'arrange-moved-last': arrange(single, {}, (now) =>
    mergeChosen(now, new Set(ids(single, 0)), mealKey(bar)),
  ),
  'arrange-pair-start': arrange(bottle),
  'arrange-pair': arrange(bottle, { chosen: bottleAndGlass }),
  'arrange-pair-names': arrange(bothNamed, { chosen: bottleAndGlass }),
  'arrange-paired': arrange(bottle, {}, pairBottle),
  'arrange-apart': arrange(pairedMeal, { chosen: ids(pairedMeal, 1) }),
  /** As the menu of the dish opens it. */
  'arrange-aparted': arrange(pairedMeal, { apart: ids(pairedMeal, 1)[0] }),
  'arrange-many': arrange(long, { chosen: ids(long, 1, 6) }),
  /** Folded after something was done, which can still be taken back. */
  'arrange-folded': arrange(
    long,
    {
      chosen: ids(long, 1, 6),
      scrollTo: ids(long, 6)[0],
      folded: true,
    },
    (now) => split(now, new Set(ids(long, -1 + long.dishes.length))),
  ),
  'arrange-discard': arrange(evening, { discarding: true }, splitOff),
} satisfies Record<
  string,
  { readonly records: Partial<Records>; readonly start?: DaysStart }
>
