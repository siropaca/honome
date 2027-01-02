import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import { type Arranged, merge, openArrangement, split } from './arrange.ts'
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

/** The trip after 外す on its first dish. */
const tripLeftOut = [
  {
    ...breakfast,
    dishes: breakfast.dishes.filter(({ id }) => id !== 'pick-breakfast-1'),
  },
  night,
  dinner,
  lunch,
]

/** The two photos of the café, which are to be a meal of their own. */
const cafe = lunch.dishes.slice(0, 2).map(({ id }) => id)

/** Of five photos, three are still coming from iCloud, and then two of them do not come. */
const read = mealSample({
  id: 'pick-cloud',
  day: 'yesterday',
  place: spa,
  dishes: [
    shot(photos.homeBreakfast, '8:05'),
    shot(photos.coffee, '8:12'),
    shot(photos.fruit, '8:20'),
  ],
})
const readFirst: Meal = { ...read, dishes: read.dishes.slice(1) }
const waiting: readonly Unread[] = [
  { number: 3, failed: false, photo: photos.fruit.key },
  { number: 4, failed: false, photo: photos.yogurt.key },
  { number: 5, failed: false },
]
const failed: readonly Unread[] = [
  { number: 4, failed: true, photo: photos.yogurt.key },
  { number: 5, failed: true },
]

/** A photo without its day, and one without its place. */
const undated = mealSample({
  id: 'pick-undated',
  day: 'today',
  now: true,
  place: { type: 'none' },
  dishes: [shot(photos.spritz, '9:41')],
})
const placeless = mealSample({
  id: 'pick-placeless',
  day: 'yesterday',
  place: { type: 'none' },
  dishes: [shot(photos.gyoza, '18:20')],
})

/** The evening already recorded, and photos chosen from it again with others it is to get. */
const evening = mealSample({
  id: 'pick-evening',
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
const again = mealSample({
  id: 'pick-again',
  day: 'yesterday',
  place: evening.place,
  dishes: [
    shot(photos.sashimi, '19:30'),
    shot(photos.yakitori, '19:36'),
    shot(photos.yakitori, '19:36'),
    shot(photos.beer, '19:38'),
  ],
})
const againJoined: Meal = {
  ...again,
  dishes: again.dishes.filter(({ id }) => id !== 'pick-again-3'),
}

/** Photos put into a meal recorded before: two into the evening, one into today's lunch. */
const forEvening = mealSample({
  id: 'pick-for-evening',
  day: evening.day,
  place: evening.place,
  dishes: [shot(photos.yakitori, '19:36'), shot(photos.beer, '19:38')],
})
const forLunch = mealSample({
  id: 'pick-for-lunch',
  day: endedLunch.day,
  place: endedLunch.place,
  dishes: [shot(photos.tea, '12:30')],
})

/** いまの食事, and the photos that go into it: one taken in it, and one without its day. */
const nowMeal = mealSample({
  id: 'pick-now',
  day: 'today',
  now: true,
  place: '喫茶 こはく',
  dishes: [{ ...shot(photos.latte, '9:12'), name: '本日のブレンド' }],
})
const forNow = mealSample({
  id: 'pick-for-now',
  day: nowMeal.day,
  now: true,
  place: nowMeal.place,
  dishes: [shot(photos.toast, '9:20')],
})
const undatedForNow = mealSample({
  id: 'pick-undated-now',
  day: nowMeal.day,
  now: true,
  place: nowMeal.place,
  dishes: [shot(photos.fruit, '9:41')],
})

/** Drinks late in the evening, more than three hours after the meal recorded, and then put into it. */
const lateDrinks = mealSample({
  id: 'pick-late',
  day: evening.day,
  place: spa,
  dishes: [shot(photos.whisky, '23:05'), shot(photos.sour, '23:12')],
})
const lateJoined: Meal = { ...lateDrinks, place: evening.place }

/** Puts the photos into the meal in the order they were taken. */
function withPhotos(meal: Meal, added: Meal): Meal {
  const minute = (time: string) => Number(time.replace(':', ''))
  return {
    ...meal,
    dishes: [...meal.dishes, ...added.dishes].sort(
      (a, b) => minute(b.time) - minute(a.time),
    ),
  }
}

/** A meal with a dish recorded by name alone, and the same after a photo is chosen for it. */
const skewers = { name: '焼き鳥', feeling: 'like' } as const
function tavern(photographed: boolean): Meal {
  return mealSample({
    id: 'pick-tavern',
    day: evening.day,
    place: evening.place,
    dishes: [
      {
        ...shot(photos.sashimi, '19:30'),
        name: 'お造りの盛り合わせ',
        feeling: 'love',
      },
      photographed
        ? { ...shot(photos.yakitori, '19:36'), ...skewers }
        : { written: true, time: '19:36', ...skewers },
      { ...shot(photos.redWine, '19:42'), name: '赤ワイン', feeling: 'like' },
    ],
  })
}

/** A photo that has no meal yet: it is still coming from iCloud, or did not come. */
interface Unread {
  /** Its number in iOS's picker. */
  readonly number: number
  readonly failed: boolean
  /** The small photo, which can be there before the photo itself. */
  readonly photo?: string
}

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
  /**
   * The photos go into a meal recorded before, or いまの食事: one found by their time and place, or the
   * one whose 品を足す was pressed.
   */
  readonly addsToMeal?: 'found' | 'asked'
  /** The meal of the photos whose day is not known. */
  readonly undated?: string
  /** The dishes recorded already. */
  readonly recorded?: readonly string[]
  /** Each dish that looks like another, with the other. */
  readonly similar?: Readonly<Record<string, string>>
  /** The other photos of a dish that has several. */
  readonly morePhotos?: Readonly<Record<string, readonly string[]>>
  /** In the order of iOS's picker. */
  readonly unread?: readonly Unread[]
  /** 保存 was pressed with photos that have not been read. */
  readonly asksToSaveWithout?: boolean
  /** × was pressed with something to lose, or nothing could be recorded. */
  readonly alert?: 'discard' | 'saveFailed'
  /** The meals of the day that are recorded, and not on the page. */
  readonly beside?: readonly Meal[]
  /** まとめる was pressed on this dish, which looks like another. */
  readonly asksToJoin?: string
  /** The dish whose name is being written. */
  readonly writing?: string
  /** The dish whose photo is open large. */
  readonly enlarged?: string
  /** Which of its photos, when it has several. The first unless given. */
  readonly enlargedPhoto?: number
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
const loading = { meals: [readFirst], unread: waiting }
const unread = { meals: [read], unread: failed }

/** The meal with names written for some of its dishes. */
function named(meal: Meal, names: Readonly<Record<string, string>>): Meal {
  return {
    ...meal,
    dishes: meal.dishes.map((dish) => ({
      ...dish,
      name: names[dish.id] ?? dish.name,
    })),
  }
}
const breakfastNamed = named(breakfast, { 'pick-breakfast-1': '宿の朝ごはん' })

/** Names written, and then one more photo chosen with 再選択. */
const chosenAgain = named(read, {
  'pick-cloud-1': '宿の朝ごはん',
  'pick-cloud-2': '食後のコーヒー',
})
const chosenFirst: Meal = {
  ...chosenAgain,
  dishes: chosenAgain.dishes.filter(({ id }) => id !== 'pick-cloud-3'),
}

/** The longest words a page gets. */
const long = mealSample({
  id: 'pick-long',
  day: 'yesterday',
  place: '炭火焼き鳥と旬の魚 酒場つきあかり 駅前横丁店',
  dishes: [
    {
      ...shot(photos.yakitori, '19:36'),
      name: '炭火でじっくり焼いた地鶏の焼き鳥の盛り合わせ、たれと塩',
    },
    {
      ...shot(photos.beer, '19:38'),
      name: '樽から注いだ無濾過の生ビール、大きいグラス',
    },
  ],
})
const similar = {
  meals: [again],
  addsToMeal: 'found',
  recorded: ['pick-again-1'],
  similar: { 'pick-again-3': 'pick-again-2' },
} as const
const joined = {
  meals: [againJoined],
  addsToMeal: 'found',
  recorded: ['pick-again-1'],
  morePhotos: { 'pick-again-2': [photos.yakitori.key] },
} as const
const tripNamed = [breakfastNamed, night, dinner, lunch]

const late = { meals: [lateDrinks], beside: [evening] } as const

const divided = arranged(
  mealKey(lunch),
  (opened) => split(opened, new Set(cafe)),
  'split',
  cafe.length,
)

/** /pick/<name>: the page of the photos chosen. */
export const pickScenes: Readonly<Record<string, PickScene>> = {
  one: { meals: [single] },
  'one-named': { meals: [singleNamed] },
  'one-times': { meals: [single], startTimes: true },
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
  'split-done': divided,
  'split-settled': { ...divided, outcome: undefined },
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
  'trip-writing': { meals: trip, writing: 'pick-breakfast-1' },
  'left-out-menu': { meals: trip },
  'left-out': { meals: tripLeftOut },
  loading,
  'loading-ask': { ...loading, asksToSaveWithout: true },
  unread,
  'unread-ask': { ...unread, asksToSaveWithout: true },
  'mixed-ask': {
    meals: [readFirst],
    unread: [
      { number: 3, failed: false, photo: photos.fruit.key },
      { number: 4, failed: true, photo: photos.yogurt.key },
      { number: 5, failed: true },
    ],
    asksToSaveWithout: true,
  },
  'one-discard': { meals: [singleNamed], alert: 'discard' },
  'one-failed': { meals: [singleNamed], alert: 'saveFailed' },
  now: { meals: [forNow], addsToMeal: 'found' },
  'now-undated': {
    meals: [undatedForNow],
    addsToMeal: 'found',
    undated: mealKey(undatedForNow),
  },
  late,
  'late-arrange': { ...late, arranging: { mealId: mealKey(lateDrinks) } },
  'late-chosen': {
    ...late,
    arranging: {
      mealId: mealKey(lateDrinks),
      chosen: lateDrinks.dishes.slice(1).map(({ id }) => id),
    },
  },
  'late-ask': {
    ...late,
    arranging: { mealId: mealKey(lateDrinks), confirming: 'merge' },
  },
  'late-done': {
    meals: [lateJoined],
    addsToMeal: 'found',
    outcome: { kind: 'merge', count: 1 },
  },
  'trip-unread': {
    meals: trip,
    unread: [
      { number: 12, failed: true, photo: photos.fruit.key },
      { number: 13, failed: true },
    ],
  },
  'unread-all': {
    meals: [],
    unread: [
      { number: 1, failed: true, photo: photos.homeBreakfast.key },
      { number: 2, failed: true },
      { number: 3, failed: true },
    ],
  },
  'again-page': { meals: [chosenFirst] },
  'again-after': { meals: [chosenAgain] },
  'recorded-all': {
    meals: [
      {
        ...again,
        dishes: again.dishes.filter(({ id }) =>
          ['pick-again-1', 'pick-again-4'].includes(id),
        ),
      },
    ],
    addsToMeal: 'found',
    recorded: ['pick-again-1', 'pick-again-4'],
  },
  long: { meals: [long] },
  undated: { meals: [undated, placeless], undated: mealKey(undated) },
  similar,
  'similar-ask': { ...similar, asksToJoin: 'pick-again-3' },
  'similar-joined': joined,
  'similar-menu': joined,
  'large-joined': { ...joined, enlarged: 'pick-again-2', enlargedPhoto: 1 },
  large: { meals: trip, enlarged: 'pick-breakfast-1' },
  'large-writing': {
    meals: trip,
    enlarged: 'pick-breakfast-1',
    writing: 'pick-breakfast-1',
  },
  'large-named': { meals: tripNamed, enlarged: 'pick-breakfast-1' },
  'large-next': { meals: tripNamed, enlarged: 'pick-breakfast-2' },
  'large-meal': { meals: tripNamed, enlarged: 'pick-night-1' },
  'large-last': { meals: tripNamed, enlarged: 'pick-lunch-4' },
  'large-after': { meals: tripNamed },
  'add-evening': { meals: [forEvening], addsToMeal: 'asked' },
  'add-evening-arrange': {
    meals: [forEvening],
    addsToMeal: 'asked',
    arranging: {
      mealId: mealKey(forEvening),
      chosen: forEvening.dishes.map(({ id }) => id),
    },
  },
  'add-lunch': { meals: [forLunch], addsToMeal: 'asked' },
}

/** The photos of the meals as the OS lists them, the oldest first. */
function shots(meals: readonly Meal[]): SamplePhoto[] {
  return meals
    .flatMap(({ dishes }) =>
      dishes.flatMap(({ photo }) => (photo ? [photo] : [])),
    )
    .reverse()
}

/** What is chosen in iOS's picker. */
interface PickLibrary {
  readonly chosen: readonly SamplePhoto[]
  /** Those beside them. */
  readonly beside?: readonly SamplePhoto[]
  /** All of them in the order of the library, when some between them are not chosen. */
  readonly among?: readonly SamplePhoto[]
  /**
   * The part of 日々 it opens over, by its name below, or the page of the photos chosen before. The
   * paper of a dish's card without either.
   */
  readonly over?: string
  readonly page?: string
}

const fromDays = 'pick-from-days'

/** /pick/<name>: the stand-in for iOS's picker, with the photos chosen in it. */
export const pickLibraries: Readonly<Record<string, PickLibrary>> = {
  'library-one': { chosen: [photos.toast], over: fromDays },
  'library-many': { chosen: shots(trip), over: fromDays },
  'library-left-out': {
    chosen: shots(tripLeftOut),
    among: shots(trip),
    page: 'left-out',
  },
  'library-cloud': {
    chosen: [...shots([read]), photos.yogurt, photos.tea],
    over: fromDays,
  },
  'library-undated': { chosen: shots([undated, placeless]), over: fromDays },
  'library-similar': { chosen: shots([again]), over: 'pick-evening-days' },
  'library-evening': {
    chosen: shots([forEvening]),
    over: 'pick-evening-detail',
  },
  'library-again': {
    chosen: shots([chosenFirst]),
    beside: [photos.fruit],
    page: 'again-page',
  },
  'library-again-more': { chosen: shots([chosenAgain]), page: 'again-page' },
  'library-lunch': { chosen: shots([forLunch]), over: 'pick-lunch-sheet' },
  'library-now': { chosen: shots([forNow]), over: 'pick-now-days' },
  'library-now-undated': {
    chosen: shots([undatedForNow]),
    over: 'pick-now-days',
  },
  'library-late': { chosen: shots([lateDrinks]), over: 'pick-evening-days' },
  'library-card': { chosen: [photos.yakitori] },
}

/** 日々 around the choice. */
interface PickDaysScene {
  readonly records: Partial<Records>
  readonly start?: DaysStart
  readonly sync?: SyncState
  /** What the strip or the meal says after saving. */
  readonly writeResult?: 'added' | 'kept'
  /** How many dishes of that meal were just saved. One unless given. */
  readonly addedCount?: number
  /** How many meals were just saved. One unless given. */
  readonly addedMeals?: number
}

/** A meal recorded before, open at the first of the photos just put into it. */
function addedTo(
  meal: Meal,
  photosAdded: Meal,
  records: Partial<Records>,
): PickDaysScene {
  const after = withPhotos(meal, photosAdded)
  const first = after.dishes.findIndex(
    ({ id }) => id === photosAdded.dishes.at(-1)?.id,
  )
  const swap = (item: Meal) => (item === meal ? after : item)
  return {
    ...detail(after, {
      meal: records.meal ? swap(records.meal) : null,
      past: records.past?.map(swap),
      mealSelection: select(after, after.dishes.length - 1 - first),
    }),
    writeResult: 'added',
    addedCount: photosAdded.dishes.length,
  }
}

const withNow = { meal: nowMeal, past: earlier }
const withEvening = { meal: null, past: [evening, ...earlier] }
const afterLunch = { meal: endedLunch, past: [evening, ...earlier] }

/** The evening with the dish recorded by name, at that dish. */
function atSkewers(photographed: boolean, records: Partial<Records> = {}) {
  const meal = tavern(photographed)
  return detail(meal, {
    meal: null,
    past: [meal, ...earlier],
    mealSelection: select(meal, 1),
    ...records,
  })
}
const skewersID = 'pick-tavern-2'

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
    addedCount: breakfast.dishes.length,
    addedMeals: trip.length,
  },
  'pick-unread-after': {
    records: { past: [read, ...earlier] },
    writeResult: 'kept',
    addedCount: read.dishes.length,
  },
  'pick-undated-after': {
    records: { meal: undated, past: [placeless, ...earlier] },
    writeResult: 'kept',
    addedMeals: 2,
  },
  'pick-now-days': list(withNow),
  'pick-now-menu': list(withNow),
  'pick-now-after': {
    records: { ...withNow, meal: withPhotos(nowMeal, forNow) },
    writeResult: 'kept',
  },
  'pick-now-undated-after': {
    records: { ...withNow, meal: withPhotos(nowMeal, undatedForNow) },
    writeResult: 'kept',
  },
  'pick-evening-days': list(withEvening),
  'pick-evening-menu': list(withEvening),
  'pick-evening-detail': detail(evening, withEvening),
  'pick-evening-add': detail(evening, withEvening),
  'pick-evening-added': addedTo(evening, forEvening, withEvening),
  'pick-lunch-strip': list(afterLunch),
  'pick-lunch-sheet': list({ ...afterLunch, open: 'meal' }),
  'pick-lunch-add': list({ ...afterLunch, open: 'meal' }),
  'pick-lunch-added': addedTo(endedLunch, forLunch, afterLunch),
  'pick-card-days': list({ meal: null, past: [tavern(false), ...earlier] }),
  'pick-card-detail': atSkewers(false),
  'pick-card-menu': atSkewers(false, { dishMenu: skewersID }),
  'pick-card': atSkewers(false, { editing: skewersID }),
  'pick-card-picked': atSkewers(false, {
    editing: skewersID,
    cardStart: { picked: photos.yakitori },
  }),
  'pick-card-discard': atSkewers(false, {
    editing: skewersID,
    cardStart: { picked: photos.yakitori, discarding: true },
  }),
  'pick-card-loading': atSkewers(false, {
    editing: skewersID,
    cardStart: { refused: 'loading' },
  }),
  'pick-card-unread': atSkewers(false, {
    editing: skewersID,
    cardStart: { refused: 'failed' },
  }),
  'pick-card-recorded': atSkewers(false, {
    editing: skewersID,
    cardStart: { refused: 'recorded' },
  }),
  'pick-card-after': atSkewers(true),
}
