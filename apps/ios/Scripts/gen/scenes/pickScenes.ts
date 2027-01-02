import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import { type Arranged, merge, openArrangement, split } from './arrange.ts'
import { type DaysStart, history, mealSample, shot } from './dayScenes.ts'
import {
  type ArrangeStart,
  type ArrangeStep,
  type Meal,
  mealKey,
  type Records,
} from './records.ts'
import type { SyncState } from './sync.ts'

/*
 * Photos chosen from カメラロール (stage 8): 日々 before and after, the photos in iOS's picker, and
 * the page where their dishes are named, by the last part of each path.
 */

/** 日々 as the picker is opened from it: nothing recorded since the 25th. */
const earlier = history.filter(({ day }) => day !== 'yesterday')

const spa = { type: 'area', name: '花霞町' } as const
const harbor = { type: 'area', name: '潮騒町' } as const

/** One photo of this morning. */
const single = mealSample({
  id: 'pick-single',
  day: 'today',
  now: true,
  place: { type: 'area', name: '水明町' },
  dishes: [shot(photos.toast, '9:05')],
})
const singleNamed: Meal = {
  ...single,
  dishes: single.dishes.map((dish) => ({
    ...dish,
    name: '目玉焼きのトースト',
  })),
}

/** A trip of two days as it is first divided: the lunch has the café in it, the evening is in two. */
const breakfast = mealSample({
  id: 'pick-breakfast',
  day: 'yesterday',
  place: spa,
  dishes: [shot(photos.homeBreakfast, '8:05'), shot(photos.coffee, '8:12')],
})
const night = mealSample({
  id: 'pick-night',
  day: { month: 12, day: 26 },
  place: spa,
  dishes: [shot(photos.whisky, '21:40'), shot(photos.sour, '21:52')],
})
const dinner = mealSample({
  id: 'pick-dinner',
  day: { month: 12, day: 26 },
  place: spa,
  dishes: [
    shot(photos.izakaya, '18:40'),
    shot(photos.yakitori, '18:52'),
    shot(photos.beer, '18:55'),
  ],
})
const lunch = mealSample({
  id: 'pick-lunch',
  day: { month: 12, day: 26 },
  place: harbor,
  dishes: [
    shot(photos.udon, '12:10'),
    shot(photos.tea, '12:15'),
    shot(photos.latte, '13:20'),
    shot(photos.yogurt, '13:26'),
  ],
})
const trip = [breakfast, night, dinner, lunch]

/** The two photos of the café, which are to be a meal of their own. */
const cafe = lunch.dishes.slice(0, 2).map(({ id }) => id)

/** The page of the photos chosen. */
interface PickScene {
  /** Newest first. */
  readonly meals: readonly Meal[]
  /** The meal at the top of the page. */
  readonly startMeal?: string
  /** 品をまとめる・分ける, open over the page. */
  readonly arranging?: ArrangeStart
  /** What was just done there, in a toast. */
  readonly outcome?: Pick<ArrangeStep, 'kind' | 'count'>
  /** Compared with the page without it: the time each meal began, beside its place. */
  readonly startTimes?: boolean
  /** Compared with the line under each meal: the meal's title opens 品をまとめる・分ける. */
  readonly titleOpensArrange?: boolean
}

/** The page after an action of 品をまとめる・分ける. */
function arranged(
  key: string,
  act: (
    opened: NonNullable<ReturnType<typeof openArrangement>>,
  ) => Arranged | undefined,
  kind: 'split' | 'merge',
  count: number,
): PickScene {
  const opened = openArrangement({ meal: null, past: trip }, key)
  const done = opened && act(opened)
  if (!done) throw new Error(`Could not arrange ${key}`)
  const minute = ({ dishes }: Meal) =>
    Number(dishes.at(-1)?.time.replace(':', '') ?? 0)
  const others = trip.filter(
    (meal) => !opened.meals.some((item) => mealKey(item) === mealKey(meal)),
  )
  return {
    meals: [
      ...others,
      ...[...done.meals].sort((a, b) => minute(b) - minute(a)),
    ],
    startMeal: done.mealId,
    outcome: { kind, count },
  }
}

const onLunch = { meals: trip, startMeal: mealKey(lunch) }
const onNight = { meals: trip, startMeal: mealKey(night) }

/** /pick/<name>: the page of the photos chosen. */
export const pickScenes: Readonly<Record<string, PickScene>> = {
  one: { meals: [single] },
  'one-named': { meals: [singleNamed] },
  trip: { meals: trip },
  'trip-night': onNight,
  'trip-lunch': onLunch,
  'trip-times': { ...onNight, startTimes: true },
  'trip-title-menu': { ...onNight, titleOpensArrange: true },
  'split-chosen': {
    ...onLunch,
    arranging: { mealId: mealKey(lunch), chosen: cafe },
  },
  'split-ask': {
    ...onLunch,
    arranging: {
      mealId: mealKey(lunch),
      chosen: cafe,
      confirming: 'split',
    },
  },
  'split-done': arranged(
    mealKey(lunch),
    (opened) => split(opened, new Set(cafe)),
    'split',
    cafe.length,
  ),
  merge: { ...onNight, arranging: { mealId: mealKey(night) } },
  'merge-ask': {
    ...onNight,
    arranging: { mealId: mealKey(night), confirming: 'merge' },
  },
  'merge-done': arranged(
    mealKey(night),
    (opened) => merge(opened, mealKey(dinner)),
    'merge',
    1,
  ),
}

/** /pick/<name>: the stand-in for iOS's picker, with the photos chosen in it. */
export const pickLibraries: Readonly<Record<string, readonly SamplePhoto[]>> = {
  'library-one': [photos.toast],
  // The OS lists the oldest first.
  'library-many': trip
    .flatMap(({ dishes }) =>
      dishes.flatMap(({ photo }) => (photo ? [photo] : [])),
    )
    .reverse(),
}

/** 日々 around the choice. */
interface PickDaysScene {
  readonly records: Partial<Records>
  readonly start?: DaysStart
  readonly sync?: SyncState
  /** What the strip or the meal says after saving. */
  readonly writeResult?: 'added' | 'kept'
}

/** /days/<name> in stage 8. */
export const pickDaysScenes: Readonly<Record<string, PickDaysScene>> = {
  'pick-from-days': { records: { past: earlier } },
  'pick-menu': { records: { past: earlier } },
  'pick-one-after': {
    records: { meal: singleNamed, past: earlier },
    writeResult: 'kept',
  },
  'pick-trip-after': {
    records: { past: [...trip, ...earlier] },
    writeResult: 'kept',
  },
}
