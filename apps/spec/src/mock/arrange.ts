import { type DayKey, daysBetween, minuteOfDay } from '@honome/domain'
import type { SamplePhoto } from '@honome/fixtures'
import { groupDays } from '../screens/days/dayGroups.ts'
import { isAfterMidnight, mealTime } from '../screens/record/placeWords.ts'
import { referenceDate } from './dayClock.ts'
import { dishPhotos } from './dishEdit.ts'
import {
  type ArrangeStep,
  type Dish,
  type DishPart,
  type Meal,
  mealKey,
  type Place,
  type Records,
  readRecords,
  samePlace,
  say,
  updateRecords,
  type Written,
} from './records.ts'

/*
 * 品をまとめる・分ける: what each action does to the meals of one day (5:00 to 4:59). An action takes the
 * day and gives its outcome; one press records it (recordArranged, takeApartInPlace).
 */

/** The meals of the day a page was opened for. */
export interface Arrangement {
  readonly date: DayKey
  /** Every meal of the day, the earliest first. */
  readonly meals: readonly Meal[]
  /** The meal the page was opened for, whose dishes are chosen from. */
  readonly opened: Meal
}

/** What an action makes of the day, and where its outcome is seen. */
export interface Arranged extends ArrangeStep {
  readonly date: DayKey
  readonly meals: readonly Meal[]
  /** The meal it ended in. */
  readonly mealId: string
  /** The dish the page of that meal opens at, or at its top. */
  readonly dishId?: string
}

/** A photo of a dish, with when it was taken. */
export interface DishPhoto {
  readonly photo: SamplePhoto
  readonly time: string
}

/** A meal beside the opened one, and what it becomes when both are merged. */
export interface MergePreview {
  readonly meal: Meal
  readonly count: number
}

/** Where a clock time stands in its day. */
function minuteOf(time: string): number {
  const [hour = 0, minute = 0] = time.split(':').map(Number)
  return minuteOfDay(hour, minute)
}

/** Dishes with the newest first, as a meal holds them. */
function newestFirst(dishes: readonly Dish[]): Dish[] {
  return [...dishes].sort((a, b) => minuteOf(b.time) - minuteOf(a.time))
}

/** Gives a meal the calendar day its first dish falls on, which is the next one after midnight. */
function dated(meal: Meal, date: DayKey): Meal {
  const late = isAfterMidnight(mealTime(meal)) ? 1 : 0
  const ago = daysBetween(date, referenceDate) - late
  if (ago === 0) return { ...meal, day: 'today' }
  if (ago === 1) return { ...meal, day: 'yesterday' }
  const at = new Date(Date.UTC(date.y, date.m - 1, date.d + late))
  return {
    ...meal,
    day: {
      year: at.getUTCFullYear(),
      month: at.getUTCMonth() + 1,
      day: at.getUTCDate(),
    },
  }
}

/** Puts the meals in order. If the day holds いまの食事, it is the meal of the newest dish. */
function settled(meals: readonly Meal[], date: DayKey): Meal[] {
  const going = meals.some((meal) => meal.now)
  const left = meals
    .map((meal) => dated({ ...meal, dishes: newestFirst(meal.dishes) }, date))
    .sort((a, b) => minuteOf(mealTime(a)) - minuteOf(mealTime(b)))
  const newest = left.reduce<Meal | undefined>(
    (top, meal) =>
      !top ||
      minuteOf(meal.dishes[0]?.time ?? '') >=
        minuteOf(top.dishes[0]?.time ?? '')
        ? meal
        : top,
    undefined,
  )
  return left.map((meal) => ({ ...meal, now: going && meal === newest }))
}

/** The memos of meals that become one, in the order of time. */
function joinedMemo(meals: readonly Meal[]): string | undefined {
  const memos = [...meals]
    .sort((a, b) => minuteOf(mealTime(a)) - minuteOf(mealTime(b)))
    .flatMap(({ memo }) => (memo ? [memo] : []))
  return memos.length ? memos.join('\n') : undefined
}

/** Whether there is anything to split or merge: another dish, another meal that day, or a dish of several photos. */
export function canArrange(
  records: Pick<Records, 'meal' | 'past'>,
  key: string,
): boolean {
  const meals = dayOfMeal(records, key)?.meals ?? []
  const meal = meals.find((item) => mealKey(item) === key)
  return (
    meals.length > 1 ||
    (meal?.dishes.length ?? 0) > 1 ||
    meal?.dishes.some(isJoined) === true
  )
}

/** The day a meal is recorded under, with its meals. */
function dayOfMeal(records: Pick<Records, 'meal' | 'past'>, key: string) {
  const { meal, past } = records
  return groupDays(meal ? [meal, ...past] : past).find(({ meals }) =>
    meals.some((item) => mealKey(item) === key),
  )
}

/**
 * The arrangement a page starts with.
 * @param records - The records.
 * @param key - The meal it is opened for.
 * @returns The arrangement, or nothing when there is no such meal.
 */
export function openArrangement(
  records: Pick<Records, 'meal' | 'past'>,
  key: string,
): Arrangement | undefined {
  const group = dayOfMeal(records, key)
  if (!group) return undefined
  const meals = settled(
    group.meals.map((meal) => ({ ...meal, id: mealKey(meal) })),
    group.day,
  )
  const opened = meals.find((meal) => mealKey(meal) === key)
  return opened && { date: group.day, meals, opened }
}

/** The dishes of the opened meal with these ids, the earliest first. */
export function chosenDishes(
  { opened }: Arrangement,
  ids: ReadonlySet<string>,
): readonly Dish[] {
  return [...opened.dishes].reverse().filter((dish) => ids.has(dish.id))
}

/** The meals of the day right before and right after the opened one. */
export function mealsBeside({ meals, opened }: Arrangement): {
  readonly before?: Meal
  readonly after?: Meal
} {
  const at = meals.indexOf(opened)
  return { before: meals[at - 1], after: meals[at + 1] }
}

/** The outcome of an action: the day with some of its meals put in place of what they were. */
function outcome(
  { date, meals }: Arrangement,
  changed: readonly Meal[],
  step: Omit<Arranged, 'date' | 'meals'>,
  gone?: Meal,
): Arranged {
  const keys = new Set([...changed, ...(gone ? [gone] : [])].map(mealKey))
  const others = meals.filter((meal) => !keys.has(mealKey(meal)))
  return { date, meals: settled([...others, ...changed], date), ...step }
}

/** The opened meal without some of its dishes, and with others. */
function openedWith(
  { opened }: Arrangement,
  without: ReadonlySet<string>,
  more: readonly Dish[] = [],
): Meal {
  return {
    ...opened,
    asks: undefined,
    dishes: [...opened.dishes.filter(({ id }) => !without.has(id)), ...more],
  }
}

/** An id for a new meal that no meal of the day has. */
function freshId(arrangement: Arrangement, dish: Dish): string {
  const taken = new Set(arrangement.meals.map(mealKey))
  let id = `apart-${dish.id}`
  while (taken.has(id)) id = `${id}-again`
  return id
}

/** Whether some dish of the meal would stay behind: with none, the meal goes whole. */
export function canSplit(
  { opened }: Arrangement,
  ids: ReadonlySet<string>,
): boolean {
  return opened.dishes.some((dish) => !ids.has(dish.id))
}

/** 新しい食事に分ける: the dishes become a meal of their own, at the place they came from. */
export function split(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): Arranged | undefined {
  const { opened } = arrangement
  const dishes = chosenDishes(arrangement, ids)
  const [first] = dishes
  if (!first || !canSplit(arrangement, ids)) return undefined
  const id = freshId(arrangement, first)
  const made: Meal = {
    id,
    now: false,
    day: opened.day,
    place: opened.place,
    area: opened.area,
    dishes,
  }
  return outcome(arrangement, [openedWith(arrangement, ids), made], {
    kind: 'split',
    count: dishes.length,
    mealId: id,
    dishId: first.id,
  })
}

/** 前の食事に移す, 次の食事に移す: the dishes join another meal and keep their times. */
export function move(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
  target: string,
): Arranged | undefined {
  const dishes = chosenDishes(arrangement, ids)
  const into = arrangement.meals.find((meal) => mealKey(meal) === target)
  const [first] = dishes
  if (!first || !into || !canSplit(arrangement, ids)) return undefined
  return outcome(
    arrangement,
    [
      openedWith(arrangement, ids),
      { ...into, asks: undefined, dishes: [...into.dishes, ...dishes] },
    ],
    {
      kind: 'move',
      count: dishes.length,
      mealId: target,
      dishId: first.id,
    },
  )
}

/**
 * The places to choose from before two meals become one, the opened meal's first: none when they are
 * at the same place, or only one of them is known.
 */
export function placesToChoose(
  { opened }: Arrangement,
  other: Meal,
): readonly Place[] {
  const places = [opened.place, other.place]
  const known = places.every(({ type }) => type !== 'none')
  return known && !samePlace(opened.place, other.place) ? places : []
}

/**
 * まとめる, 前の食事とまとめる, 次の食事とまとめる: a whole meal joins the opened one, and the memos follow
 * one another.
 * @param arrangement - The day.
 * @param target - The meal that joins.
 * @param place - The place chosen, where they differ. Without it, the one that is known.
 * @returns The outcome.
 */
export function merge(
  arrangement: Arrangement,
  target: string,
  place?: Place,
): Arranged | undefined {
  const { opened } = arrangement
  const joined = arrangement.meals.find((meal) => mealKey(meal) === target)
  if (!joined || joined === opened) return undefined
  const both = [opened, joined]
  const at =
    both.find((meal) =>
      place ? samePlace(meal.place, place) : meal.place.type !== 'none',
    ) ?? opened
  return outcome(
    arrangement,
    [
      {
        ...opened,
        now: both.some(({ now }) => now),
        asks: undefined,
        locating: at.locating,
        place: at.place,
        area: at.area,
        memo: joinedMemo(both),
        dishes: both.flatMap(({ dishes }) => dishes),
      },
    ],
    {
      kind: 'merge',
      count: joined.dishes.length,
      mealId: mealKey(opened),
    },
    joined,
  )
}

/** The photos of a dish with their times, the earliest first. */
export function photosOf(dish: Dish): readonly DishPhoto[] {
  return dishPhotos(dish).map((photo, index) => ({
    photo,
    time: (index ? dish.moreTimes?.[index - 1] : undefined) ?? dish.time,
  }))
}

/** Whether a dish was made of several, and can be taken apart again. */
export function isJoined(dish: Dish): boolean {
  return (dish.pairing?.parts.length ?? dishPhotos(dish).length) > 1
}

/** The dishes with names that differ, the earliest first: one of the names is chosen for the one they become. */
export function namesOf(dishes: readonly Dish[]): readonly Dish[] {
  return dishes.filter(
    ({ name }, index) =>
      name && dishes.findIndex((dish) => dish.name === name) === index,
  )
}

/**
 * The one dish some dishes become. The earliest gives it the time, the name and the 好み, and the
 * next one that has them gives what it lacks. The memos follow one another. A photo of any of them
 * is its face.
 * @param dishes - The dishes.
 * @param named - The dish whose name is chosen: its 好み comes first too.
 * @returns The one dish.
 */
export function pairOf(
  dishes: readonly Dish[],
  named?: string,
): Dish | undefined {
  const ordered = [...dishes].sort(
    (a, b) => minuteOf(a.time) - minuteOf(b.time),
  )
  const [first] = ordered
  if (!first) return undefined
  const parts = ordered
    .flatMap(partsOf)
    .sort((a, b) => minuteOf(a.time) - minuteOf(b.time))
  const [cover, ...more] = parts.flatMap(photosOf)
  const chosen = ordered.filter(({ id }) => id === named)
  const wanted = [...chosen, ...ordered]
  const answered = wanted.find((dish) => dish.feeling || dish.declined)
  const memos = ordered.flatMap(({ memo }) => (memo ? [memo] : []))
  const made: Written = {
    name: wanted.find((dish) => dish.name)?.name,
    memo: memos.length ? memos.join('\n') : undefined,
    feeling: answered?.feeling,
    declined: answered?.declined,
  }
  return {
    ...first,
    ...made,
    photo: cover?.photo,
    time: parts[0]?.time ?? first.time,
    morePhotos: more.map(({ photo }) => photo),
    moreTimes: more.map(({ time }) => time),
    pairing: {
      parts: parts.map((part) => ({
        ...writtenOf(part),
        photo: part.photo,
        time: part.time,
      })),
      made,
    },
    inRoll:
      cover !== undefined &&
      ordered.every((dish) => !dish.photo || dish.inRoll),
  }
}

/** 1品にする: the dishes of the meal become one. */
export function pair(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
  named?: string,
): Arranged | undefined {
  const dishes = chosenDishes(arrangement, ids)
  const made = pairOf(dishes, named)
  if (!made || dishes.length < 2) return undefined
  return outcome(arrangement, [openedWith(arrangement, ids, [made])], {
    kind: 'pair',
    count: dishes.length,
    mealId: mealKey(arrangement.opened),
    dishId: made.id,
  })
}

/** What is written of a dish, alone. */
function writtenOf({ name, memo, feeling, declined }: Written): Written {
  return { name, memo, feeling, declined }
}

/**
 * What the part that takes what was written since the dishes became one gets, over what was written
 * of it before. One without a photo keeps its own name whatever was written.
 * @param dish - The dish they became.
 * @param part - The part.
 * @returns What is written of it.
 */
function rewritten(dish: Dish, part: DishPart): Written {
  const now = writtenOf(dish)
  if (!dish.pairing) return now
  const { made } = dish.pairing
  const answered =
    now.feeling === made.feeling && now.declined === made.declined ? part : now
  return {
    name:
      now.name === made.name || !part.photo ? part.name : now.name || undefined,
    memo: now.memo === made.memo ? part.memo : now.memo,
    feeling: answered.feeling,
    declined: answered.declined,
  }
}

/**
 * The dishes a dish of several goes back to, each with what was written of it before. What was
 * written since goes to the first with a photo, or, where none has one, to the first.
 */
export function partsOf(dish: Dish): readonly Dish[] {
  const parts: readonly DishPart[] = dish.pairing?.parts ?? photosOf(dish)
  if (parts.length < 2) return [dish]
  const taker = Math.max(
    0,
    parts.findIndex(({ photo }) => photo),
  )
  return parts.map((part, index) => ({
    ...(index
      ? { id: `${dish.id}-photo-${index + 1}`, sync: dish.sync }
      : {
          ...dish,
          morePhotos: undefined,
          moreTimes: undefined,
          pairing: undefined,
        }),
    ...(index === taker ? rewritten(dish, part) : writtenOf(part)),
    photo: part.photo,
    time: part.time,
    inRoll: part.photo !== undefined && dish.inRoll,
  }))
}

/** 別々の品に戻す: each part becomes a dish again. */
export function takeApart(
  arrangement: Arrangement,
  id: string,
): Arranged | undefined {
  const ids = new Set([id])
  const [dish] = chosenDishes(arrangement, ids)
  if (!dish || !isJoined(dish)) return undefined
  const parts = partsOf(dish)
  return outcome(arrangement, [openedWith(arrangement, ids, parts)], {
    kind: 'apart',
    count: parts.length,
    mealId: mealKey(arrangement.opened),
    dishId: parts[0]?.id,
  })
}

/**
 * What the records become. A meal of the strip that was arranged gives its place there to the one
 * with the newest dish. The page of the outcome is opened, over anything the strip had open.
 * @param records - The records.
 * @param arranged - The outcome of an action.
 * @returns What changes.
 */
export function keepArranged(
  records: Pick<
    Records,
    'meal' | 'past' | 'mealSelection' | 'shops' | 'recentShops'
  >,
  arranged: Arranged,
): Partial<Records> {
  const { meal, past, mealSelection } = records
  const before = new Set(
    groupDays(meal ? [meal, ...past] : past).find(
      ({ day }) => daysBetween(day, arranged.date) === 0,
    )?.meals ?? [],
  )
  const others = [...(meal ? [meal] : []), ...past].filter(
    (item) => !before.has(item),
  )
  const all = groupDays([...others, ...arranged.meals]).flatMap(
    ({ meals }) => meals,
  )
  const latest =
    !meal || !before.has(meal)
      ? meal
      : arranged.meals.reduce<Meal | null>(
          (top, item) =>
            !top ||
            minuteOf(item.dishes[0]?.time ?? '') >=
              minuteOf(top.dishes[0]?.time ?? '')
              ? item
              : top,
          null,
        )
  const names = arranged.meals.flatMap(({ place }) =>
    place.type === 'shop' ? [place.name] : [],
  )
  return {
    meal: latest,
    past: all.filter((item) => item !== latest),
    mealSelection: {
      mealId: arranged.mealId,
      dishId: arranged.dishId,
      visit: (mealSelection?.visit ?? 0) + 1,
    },
    shops: [...new Set([...names, ...records.shops])],
    recentShops: [...new Set([...names, ...records.recentShops])],
  }
}

/** Records the outcome of an action, opens it in 日々 and tells what was done. */
export function recordArranged(arranged: Arranged): void {
  updateRecords({
    ...keepArranged(readRecords(), arranged),
    open: null,
    mealSheetSettled: undefined,
    mealRemoval: undefined,
  })
  say(arranged)
}

/** 別々の品に戻す in the menu of a dish: done where it stands, on the page or the sheet it was opened from. */
export function takeApartInPlace(id: string): void {
  const records = readRecords()
  const { meal, past, mealSelection } = records
  const own = [meal, ...past].find((item) =>
    item?.dishes.some((dish) => dish.id === id),
  )
  const opening = own && openArrangement(records, mealKey(own))
  const arranged = opening && takeApart(opening, id)
  if (!arranged) return
  updateRecords({ ...keepArranged(records, arranged), mealSelection })
  say(arranged)
}
