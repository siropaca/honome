import type { Feeling } from '@honome/domain'
import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import { arrangeScenes } from './arrangeScenes.ts'
import {
  type DaysStart,
  detail,
  endedLunch,
  history,
  list,
  tavern,
} from './dayScenes.ts'
import { type Dish, type Meal, mealKey, type Records } from './records.ts'

/*
 * The card of a dish and the way to it, and dishes of two photos or more (stage 6): the
 * patterns by the last part of their path (/days/<state>).
 */

interface Sample extends Pick<Dish, 'photo' | 'time' | 'name' | 'memo'> {
  readonly feeling?: Feeling
  readonly morePhotos?: readonly SamplePhoto[]
}

/** A meal of yesterday, its dishes in the order they were taken. */
function yesterday(
  id: string,
  place: Meal['place'],
  dishes: readonly Sample[],
  memo?: string,
): Meal {
  return {
    id,
    now: false,
    day: 'yesterday',
    place,
    memo,
    dishes: dishes
      .map((dish, index) => ({
        inRoll: true,
        ...dish,
        id: `${id}-${index + 1}`,
        sync: 'sent' as const,
      }))
      .reverse(),
  }
}

/**
 * The lunch whose coffee is edited, from its photo in 日々 to the page ✓ leaves behind. The camera
 * of the mock sees a latte.
 */
function lunchWith(coffee: Partial<Sample> = {}): Meal {
  return yesterday('coffee-lunch', { type: 'shop', name: '洋食 こまどり' }, [
    { photo: photos.toast, time: '12:10', name: 'トーストのランチ' },
    {
      photo: photos.coffee,
      time: '12:48',
      name: '食後のコーヒー',
      memo: '香ばしくて、食後にちょうどよかった。',
      feeling: 'like',
      ...coffee,
    },
  ])
}

const evening = yesterday(
  'evening',
  { type: 'shop', name: '酒場 つきあかり' },
  [
    {
      photo: photos.sashimi,
      time: '19:30',
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    { photo: photos.yakitori, time: '19:42', name: '焼き鳥の盛り合わせ' },
    {
      photo: photos.redWine,
      morePhotos: [photos.wineByLamp],
      time: '19:50',
      name: '赤ワイン',
      feeling: 'like',
    },
    { photo: photos.fruit, time: '20:18' },
    {
      photo: photos.tea,
      time: '20:48',
      name: 'お茶',
      memo: '香ばしくて、食事の合間にちょうどよかった。',
      feeling: 'like',
    },
  ],
  tavern.memo,
)

const night = yesterday('night', { type: 'shop', name: 'バー ひともし' }, [
  { photo: photos.whisky, time: '21:50' },
  { photo: photos.herbCocktail, time: '22:15' },
  { photo: photos.sour, time: '22:40' },
])

/** One dish of a whole course: nine photos. */
const course = yesterday('course', { type: 'shop', name: '酒場 つきあかり' }, [
  { photo: photos.beer, time: '19:26', name: '生ビール' },
  {
    photo: photos.sashimi,
    morePhotos: [
      photos.izakaya,
      photos.gyoza,
      photos.yakitori,
      photos.udon,
      photos.homeBreakfast,
      photos.fruit,
      photos.tea,
      photos.whisky,
    ],
    time: '19:30',
    name: 'おまかせのコース',
    feeling: 'love',
  },
])

const wine = evening.dishes[2]?.id
const earlierDays = history.filter(({ day }) => day !== 'yesterday')

/** Today's breakfast, on the strip: its photo is none of those the lunch gets. */
const breakfast: Meal = {
  ...yesterday('breakfast', { type: 'home' }, [
    { photo: photos.homeBreakfast, time: '8:20' },
  ]),
  now: true,
  day: 'today',
}

/** The records around the lunch, whose photos stand clear of the strip in 日々. */
function aroundLunch(meal: Meal) {
  return { meal: breakfast, past: [meal, ...earlierDays] }
}

/** Yesterday's page of a meal, with the other meals of that day around it. */
function page(
  meal: Meal,
  dishId?: string,
  records: Partial<Records> = {},
  start?: DaysStart,
) {
  return detail(
    meal,
    {
      past: [night, meal, lunchWith(), ...earlierDays],
      mealSelection: { mealId: mealKey(meal), dishId },
      ...records,
    },
    start,
  )
}

/** The page of the lunch at its coffee, and what is open over it. */
function atCoffee(
  over: 'page' | 'menu' | 'card',
  coffee?: Partial<Sample>,
  cardStart?: Records['cardStart'],
) {
  const meal = lunchWith(coffee)
  const id = meal.dishes[0]?.id
  return page(meal, id, {
    ...aroundLunch(meal),
    dishMenu: over === 'menu' ? id : null,
    editing: over === 'card' ? id : null,
    cardStart,
  })
}

/** What its coffee was before it was written over. */
const opened = lunchWith().dishes[0]

/** What its memo becomes. */
const longer = '香ばしくて、食後にちょうどよかった。次はミルクを入れてみたい。'

/** The patterns, beside the others of 日々. */
export const dishEditScenes = {
  // One dish all the way: 日々, its page, its menu and its card.
  'days-list-edit': list(aroundLunch(lunchWith())),
  'detail-edit': atCoffee('page'),
  // These two stand in for the ones of the earlier stages, which are of another meal.
  'dish-menu': atCoffee('menu'),
  'dish-edit': atCoffee('card'),
  // Written over, and what its page shows after ✓.
  'dish-edit-written': atCoffee('card', { memo: longer }, { before: opened }),
  'detail-edited': atCoffee('page', { memo: longer }),
  'dish-edit-photos': page(evening, wine, { editing: wine }),
  'dish-edit-photos-many': page(course, course.dishes[0]?.id, {
    editing: course.dishes[0]?.id,
  }),
  'dish-edit-discard': atCoffee(
    'card',
    { memo: longer },
    { before: opened, discarding: true },
  ),
  'detail-photos': page(evening, wine),
  'detail-photos-second': page(evening, wine, {}, { photoShown: 1 }),
  'detail-photos-many': page(course, course.dishes[0]?.id),
  /** 記録から外す pressed in the menu of that dish. */
  'detail-photos-remove': page(course, course.dishes[0]?.id, {
    removing: course.dishes[0]?.id,
  }),
  'detail-photos-viewer': page(
    course,
    course.dishes[0]?.id,
    {},
    { photoShown: 3, viewer: course.dishes[0]?.id },
  ),
  /** 日々 with the strip on 前の食事, before the strip is pressed (sheet-previous). */
  'days-list-previous': list({ meal: endedLunch }),
  /** From the menu of the meal that detail-arrange and detail-menu show. */
  'memo-edit': {
    records: arrangeScenes['detail-arrange'].records,
    start: { memo: 'writing' as const },
  },
  /** The menu of a meal without a memo. */
  'detail-menu-no-memo': page(lunchWith(), undefined, {
    ...aroundLunch(lunchWith()),
    mealRemoval: {
      mealId: mealKey(lunchWith()),
      layer: 'menu',
      settled: true,
    },
  }),
}
