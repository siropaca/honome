import { samplePhotos as photos } from '@honome/fixtures'
import {
  type Arranged,
  type Arrangement,
  keepArranged,
  merge,
  move,
  openArrangement,
  pair,
  split,
  takeApart,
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
        written: undefined,
        name: 'カベルネ・ソーヴィニヨン 2019 樽熟成18か月',
        feeling: undefined,
      }
    if (index === 2)
      return {
        ...dish,
        photo: photos.redWine,
        written: undefined,
        feeling: 'like' as const,
      }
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
  start: Omit<ArrangeStart, 'mealId' | 'settled'> = {},
  alone = false,
): { readonly records: Partial<Records>; readonly start?: DaysStart } {
  return detail(meal, {
    ...recordsWith(meal, alone),
    ...near,
    arranging: { ...start, mealId: mealKey(meal), settled: true },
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

/** An action on a meal: the page it ends in, telling what was done or a while later, and the list. */
function did(
  meal: Meal,
  act: (arrangement: Arrangement) => Arranged | undefined,
) {
  const { past } = recordsWith(meal)
  const opening = openArrangement({ meal: null, past }, mealKey(meal))
  const arranged = opening && act(opening)
  if (!arranged) throw new Error(`Nothing to do with ${mealKey(meal)}`)
  const { kind, count } = arranged
  const records: Partial<Records> = {
    ...near,
    ...keepArranged(
      {
        meal: list().records.meal ?? null,
        past,
        shops: near.shops,
      },
      arranged,
    ),
  }
  return {
    records,
    told: list({ ...records, said: { kind, count } }),
    page: list(records),
    list: list({ ...records, mealSelection: null }, atYesterday),
  }
}

const single: Meal = { ...evening, dishes: evening.dishes.slice(-1) }
const bottleAndGlass = ids(bottle, 1, 2)

const splitOff = did(evening, (now) => split(now, new Set(ids(evening, 3, 4))))
const moved = did(evening, (now) =>
  move(now, new Set(ids(evening, 4)), mealKey(bar)),
)
const merged = did(evening, (now) => merge(now, mealKey(bar), evening.place))
const paired = did(bottle, (now) => pair(now, new Set(bottleAndGlass)))

/** The bottle and its glass as one dish, recorded. */
const pairedMeal =
  paired.records.past?.find((meal) => mealKey(meal) === mealKey(bottle)) ??
  bottle
const [pairedDish = ''] = ids(pairedMeal, 1)

/** Three photos in one dish: two of them cannot be seen on its print. */
const threeInOne =
  did(evening, (now) =>
    pair(now, new Set(ids(evening, 2, 3, 4))),
  ).records.past?.find((meal) => mealKey(meal) === mealKey(evening)) ?? evening
const apart = did(pairedMeal, (now) => takeApart(now, pairedDish))

/** What the 「…」 of the meal split off opens. */
function splitPage(layer: 'menu' | 'place') {
  const mealId = splitOff.records.mealSelection?.mealId ?? ''
  return list({
    ...splitOff.records,
    mealRemoval: { mealId, layer, settled: layer === 'menu' },
  })
}

/** 品をまとめる・分ける, and what opens it. */
export const arrangeScenes = {
  /** The way to each action and what it ends in, on one and the same meal. */
  'days-list-arrange': listed(evening),
  'detail-arrange': page(evening),
  'detail-split-new': splitOff.told,
  'days-list-split': splitOff.list,
  /** The meal split off is given the shop it was at. */
  'detail-split-new-again': splitOff.page,
  'detail-split-new-menu': splitPage('menu'),
  'detail-split-new-place': splitPage('place'),
  'days-list-split-place': list(
    {
      ...near,
      past: splitOff.records.past?.map((meal) =>
        mealKey(meal) === splitOff.records.mealSelection?.mealId
          ? { ...meal, place: { type: 'shop', name: '洋食 こまどり' } }
          : meal,
      ),
    },
    atYesterday,
  ),
  'detail-moved': moved.told,
  'days-list-moved': moved.list,
  'detail-merged': merged.told,
  'days-list-merged': merged.list,
  'days-list-pair': listed(bottle),
  'detail-pair': page(bottle, 1),
  'detail-pair-menu': page(bottle, 1, {
    mealRemoval: { mealId: mealKey(bottle), layer: 'menu', settled: true },
  }),
  'detail-paired-now': paired.told,
  'detail-paired': paired.page,
  'days-list-paired': paired.list,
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
  'detail-photos-menu': page(pairedMeal, 1, { dishMenu: pairedDish }),
  'detail-apart-now': apart.told,
  'sheet-previous': list({
    meal: endedLunch,
    open: 'meal',
  }),
  /** 場所を変更 pressed on that sheet. */
  'sheet-previous-place': list({
    ...near,
    shops: ['麺処 すずかけ', ...near.shops],
    meal: endedLunch,
    open: 'mealPlace',
  }),
  /** Another shop pressed there. */
  'sheet-previous-placed': list({
    meal: { ...endedLunch, place: { type: 'shop', name: '洋食 こまどり' } },
    open: 'meal',
  }),
  arrange: arrange(evening),
  'arrange-alone': arrange(evening, {}, true),
  'arrange-one': arrange(evening, { chosen: ids(evening, 4) }),
  'arrange-two': arrange(evening, { chosen: ids(evening, 3, 4) }),
  'arrange-all': arrange(evening, { chosen: ids(evening, 0, 1, 2, 3, 4) }),
  'arrange-merge-place': arrange(evening, { merging: mealKey(bar) }),
  'arrange-pair-start': arrange(bottle),
  'arrange-pair': arrange(bottle, { chosen: bottleAndGlass }),
  'arrange-pair-ask': arrange(bottle, {
    chosen: bottleAndGlass,
    confirming: 'pair',
  }),
  'arrange-pair-named': arrange(bothNamed, { chosen: bottleAndGlass }),
  'arrange-pair-names': arrange(bothNamed, {
    chosen: bottleAndGlass,
    naming: true,
  }),
  'arrange-apart': arrange(pairedMeal, { chosen: ids(pairedMeal, 1) }),
  'arrange-apart-many': arrange(threeInOne, { chosen: ids(threeInOne, 2) }),
  'arrange-many': arrange(long, { chosen: ids(long, 1, 6) }),
} satisfies Record<
  string,
  { readonly records: Partial<Records>; readonly start?: DaysStart }
>
