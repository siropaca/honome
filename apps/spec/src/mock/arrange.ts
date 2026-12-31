import { type DayKey, daysBetween, minuteOfDay } from '@honome/domain'
import type { SamplePhoto } from '@honome/fixtures'
import { groupDays } from '../screens/days/dayGroups.ts'
import { isAfterMidnight, mealTime } from '../screens/record/placeWords.ts'
import { referenceDate } from './dayClock.ts'
import {
  areaOf,
  type Dish,
  type Meal,
  mealKey,
  type Place,
  type Records,
  samePlace,
  type Written,
} from './records.ts'

/*
 * 品を分ける・まとめる: what each action does to the meals of one day (5:00 to 4:59). Everything here
 * takes an arrangement and gives another. The records change only when the page is kept
 * (keepArrangement).
 */

/** What was just done, for the notice at the foot of the page. */
export interface ArrangeStep {
  readonly kind: 'split' | 'move' | 'merge' | 'pair' | 'apart'
  /** How many dishes were split off, moved or merged in. */
  readonly count: number
  readonly photos: readonly SamplePhoto[]
  /** The meal it ended in, which the page scrolls to. */
  readonly mealId: string
  /** What 元に戻す goes back to. */
  readonly before: Arrangement
}

/** The meals of the day as they stand on the page, nothing of it recorded yet. */
export interface Arrangement {
  readonly date: DayKey
  /** Every meal of the day, the earliest first. */
  readonly meals: readonly Meal[]
  /** The meal the page was opened for. */
  readonly opened: string
  /** The meals on the page: the opened one, and those dishes were moved into. */
  readonly shown: readonly string[]
  /** The places to choose from, by meal, once meals of different places are one. */
  readonly places: Readonly<Record<string, readonly Place[]>>
  /** Every meal as recorded, for the area of a place chosen. */
  readonly recorded: readonly Meal[]
  /** New meals whose place was filled in from the meal they came from. */
  readonly filled: readonly string[]
  readonly last?: ArrangeStep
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

/**
 * Leaves out the meals with no dish left, and puts the rest in order. If the day holds いまの食事, it
 * is the meal of the newest dish.
 */
function settled(meals: readonly Meal[], date: DayKey): Meal[] {
  const going = meals.some((meal) => meal.now)
  const left = meals
    .filter((meal) => meal.dishes.length > 0)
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
    meal?.dishes.some((dish) => dish.morePhotos?.length) === true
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
  return {
    date: group.day,
    meals: settled(
      group.meals.map((meal) => ({ ...meal, id: mealKey(meal) })),
      group.day,
    ),
    opened: key,
    shown: [key],
    places: {},
    recorded: records.meal ? [records.meal, ...records.past] : records.past,
    filled: [],
  }
}

/** Whether keeping the page would change the records. */
export function isArranged(now: Arrangement, start: Arrangement): boolean {
  return JSON.stringify(now.meals) !== JSON.stringify(start.meals)
}

/** The meals on the page, the earliest first. */
export function shownMeals(arrangement: Arrangement): readonly Meal[] {
  return arrangement.meals.filter((meal) =>
    arrangement.shown.includes(mealKey(meal)),
  )
}

/** The dishes with these ids, the earliest first. */
export function chosenDishes(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): readonly Dish[] {
  return arrangement.meals.flatMap((meal) =>
    [...meal.dishes].reverse().filter((dish) => ids.has(dish.id)),
  )
}

/** The meals some of the dishes are in. */
function sourcesOf(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): readonly Meal[] {
  return arrangement.meals.filter((meal) =>
    meal.dishes.some((dish) => ids.has(dish.id)),
  )
}

/** The meals right before and right after these ones. */
function besides(
  arrangement: Arrangement,
  meals: readonly Meal[],
): { readonly before?: Meal; readonly after?: Meal } {
  const at = meals.map((meal) => arrangement.meals.indexOf(meal))
  if (!at.length) return {}
  return {
    before: arrangement.meals[Math.min(...at) - 1],
    after: arrangement.meals[Math.max(...at) + 1],
  }
}

/** Takes the dishes out of every meal. The meals left with none are told apart: their memo goes on. */
function withoutDishes(arrangement: Arrangement, ids: ReadonlySet<string>) {
  const meals = arrangement.meals.map((meal) =>
    meal.dishes.some((dish) => ids.has(dish.id))
      ? {
          ...meal,
          asks: undefined,
          dishes: meal.dishes.filter((dish) => !ids.has(dish.id)),
        }
      : meal,
  )
  return {
    meals,
    emptied: arrangement.meals.filter(
      (_, index) => meals[index]?.dishes.length === 0,
    ),
  }
}

/** The arrangement after an action, with the meals it left empty gone from the page. */
function after(
  before: Arrangement,
  meals: readonly Meal[],
  step: Omit<ArrangeStep, 'before'>,
  patch: Partial<Arrangement> = {},
): Arrangement {
  const next = settled(meals, before.date)
  const alive = new Set(next.map(mealKey))
  const { last: _, ...rest } = { ...before, ...patch }
  return {
    ...rest,
    meals: next,
    opened: alive.has(before.opened) ? before.opened : step.mealId,
    shown: [...new Set([...rest.shown, step.mealId])].filter((key) =>
      alive.has(key),
    ),
    last: { ...step, before: { ...before, last: undefined } },
  }
}

/** An id for a new meal that no meal of the day has. */
function freshId(arrangement: Arrangement, dish: Dish): string {
  const taken = new Set(arrangement.meals.map(mealKey))
  let id = `apart-${dish.id}`
  while (taken.has(id)) id = `${id}-again`
  return id
}

/** Whether 新しい食事に分ける would change anything: some dish has to stay behind. */
export function canSplit(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): boolean {
  return sourcesOf(arrangement, ids).some((meal) =>
    meal.dishes.some((dish) => !ids.has(dish.id)),
  )
}

/** 新しい食事に分ける: the dishes become a meal of their own, at the place they came from. */
export function split(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): Arrangement {
  const dishes = chosenDishes(arrangement, ids)
  const [source] = sourcesOf(arrangement, ids)
  const [first] = dishes
  if (!source || !first || !canSplit(arrangement, ids)) return arrangement
  const { meals, emptied } = withoutDishes(arrangement, ids)
  const id = freshId(arrangement, first)
  const made: Meal = {
    id,
    now: false,
    day: source.day,
    place: source.place,
    area: source.area,
    memo: joinedMemo(emptied),
    dishes: newestFirst(dishes),
  }
  return after(
    arrangement,
    [...meals, made],
    {
      kind: 'split',
      count: dishes.length,
      photos: dishes.map(({ photo }) => photo),
      mealId: id,
    },
    source.place.type === 'none'
      ? undefined
      : { filled: [...arrangement.filled, id] },
  )
}

/** 前の食事に移す, 次の食事に移す: the dishes join another meal and keep their times. */
export function move(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
  target: string,
): Arrangement {
  const dishes = chosenDishes(arrangement, ids)
  const { meals, emptied } = withoutDishes(arrangement, ids)
  const into = arrangement.meals.find((meal) => mealKey(meal) === target)
  if (!dishes.length || !into) return arrangement
  return after(
    arrangement,
    meals.map((meal) =>
      mealKey(meal) === target
        ? {
            ...meal,
            asks: undefined,
            memo: joinedMemo([into, ...emptied]),
            dishes: [...meal.dishes, ...dishes],
          }
        : meal,
    ),
    {
      kind: 'move',
      count: dishes.length,
      photos: dishes.map(({ photo }) => photo),
      mealId: target,
    },
  )
}

/** The meals the chosen dishes can move into, or be merged with when none stays behind. */
export function targetsOf(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
): { readonly before?: Meal; readonly after?: Meal } {
  return besides(arrangement, sourcesOf(arrangement, ids))
}

/** The meals 食事をまるごとまとめる offers: the ones beside the meal the page was opened for. */
export function mergePreviews(arrangement: Arrangement): {
  readonly before?: MergePreview
  readonly after?: MergePreview
} {
  const base = arrangement.meals.find(
    (meal) => mealKey(meal) === arrangement.opened,
  )
  if (!base) return {}
  const beside = besides(arrangement, [base])
  const preview = (meal: Meal | undefined): MergePreview | undefined =>
    meal && { meal, count: base.dishes.length + meal.dishes.length }
  return { before: preview(beside.before), after: preview(beside.after) }
}

/** The different places known of some meals, in the order given. */
function knownPlaces(places: readonly Place[]): readonly Place[] {
  return places.filter(
    (place, index) =>
      place.type !== 'none' &&
      places.findIndex((other) => samePlace(other, place)) === index,
  )
}

/**
 * Whole meals become one. The first keeps its place until another is chosen, and the memos follow one
 * another.
 */
function joinMeals(
  arrangement: Arrangement,
  base: Meal,
  joined: readonly Meal[],
): Arrangement {
  const all = [base, ...joined]
  const key = mealKey(base)
  const gone = new Set(all.map(mealKey))
  const known = knownPlaces(
    all.flatMap((meal) => arrangement.places[mealKey(meal)] ?? [meal.place]),
  )
  const places = Object.fromEntries(
    Object.entries(arrangement.places).filter(([id]) => !gone.has(id)),
  )
  const somewhere = all.find(({ place }) => place.type !== 'none') ?? base
  const dishes = joined.flatMap((meal) => [...meal.dishes].reverse())
  return after(
    arrangement,
    [
      ...arrangement.meals.filter((meal) => !all.includes(meal)),
      {
        ...base,
        now: all.some(({ now }) => now),
        asks: undefined,
        locating: somewhere.locating,
        place: somewhere.place,
        area: somewhere.area,
        memo: joinedMemo(all),
        dishes: all.flatMap((meal) => meal.dishes),
      },
    ],
    {
      kind: 'merge',
      count: dishes.length,
      photos: dishes.map(({ photo }) => photo),
      mealId: key,
    },
    { places: known.length > 1 ? { ...places, [key]: known } : places },
  )
}

/** まとめる: a whole meal joins the opened one. */
export function merge(arrangement: Arrangement, other: string): Arrangement {
  const base = arrangement.meals.find(
    (meal) => mealKey(meal) === arrangement.opened,
  )
  const joined = arrangement.meals.find((meal) => mealKey(meal) === other)
  if (!base || !joined || base === joined) return arrangement
  return joinMeals(arrangement, base, [joined])
}

/**
 * 前の食事とまとめる, 次の食事とまとめる: every dish of a meal is chosen, and the meal joins the one beside
 * it as まとめる does. The opened meal keeps its place, or else the one chosen from.
 */
export function mergeChosen(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
  other: string,
): Arrangement {
  const sources = sourcesOf(arrangement, ids)
  const target = arrangement.meals.find((meal) => mealKey(meal) === other)
  if (!target || !sources.length || sources.includes(target)) return arrangement
  const all = [...sources, target]
  const base =
    all.find((meal) => mealKey(meal) === arrangement.opened) ?? all[0]
  if (!base) return arrangement
  return joinMeals(
    arrangement,
    base,
    all.filter((meal) => meal !== base),
  )
}

/** The photos of a dish with their times, the earliest first. */
export function photosOf(dish: Dish): readonly DishPhoto[] {
  return [dish.photo, ...(dish.morePhotos ?? [])].map((photo, index) => ({
    photo,
    time: (index ? dish.moreTimes?.[index - 1] : undefined) ?? dish.time,
  }))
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
 * next one that has them gives what it lacks. The memos follow one another.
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
  const [cover, ...more] = parts
  if (!cover) return first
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
    photo: cover.photo,
    time: cover.time,
    morePhotos: more.map(({ photo }) => photo),
    moreTimes: more.map(({ time }) => time),
    pairing: { parts: parts.map(writtenOf), made },
    inRoll: ordered.every((dish) => dish.inRoll),
  }
}

/** 1品にする: the dishes become one, in the meal of the earliest. */
export function pair(
  arrangement: Arrangement,
  ids: ReadonlySet<string>,
  named?: string,
): Arrangement {
  const dishes = chosenDishes(arrangement, ids)
  const [source] = sourcesOf(arrangement, ids)
  const made = pairOf(dishes, named)
  if (!source || !made || dishes.length < 2) return arrangement
  const { meals, emptied } = withoutDishes(arrangement, ids)
  const key = mealKey(source)
  const others = emptied.filter((meal) => meal !== source)
  return after(
    arrangement,
    meals.map((meal) =>
      mealKey(meal) === key
        ? {
            ...meal,
            memo: others.length ? joinedMemo([source, ...others]) : source.memo,
            dishes: [...meal.dishes, made],
          }
        : meal,
    ),
    {
      kind: 'pair',
      count: dishes.length,
      photos: photosOf(made).map(({ photo }) => photo),
      mealId: key,
    },
  )
}

/** What is written of a dish, alone. */
function writtenOf({ name, memo, feeling, declined }: Dish): Written {
  return { name, memo, feeling, declined }
}

/**
 * What the first photo of a dish gets when they are dishes again: what was written of it before, and
 * over that whatever was written since they became one.
 */
function firstWritten(dish: Dish): Written {
  const now = writtenOf(dish)
  const { pairing } = dish
  if (!pairing) return now
  const { made, parts } = pairing
  const answered =
    now.feeling === made.feeling && now.declined === made.declined
      ? parts[0]
      : now
  return {
    name: now.name === made.name ? parts[0]?.name : now.name,
    memo: now.memo === made.memo ? parts[0]?.memo : now.memo,
    feeling: answered?.feeling,
    declined: answered?.declined,
  }
}

/** The dishes a dish of several photos goes back to, each with what was written of it before. */
export function partsOf(dish: Dish): readonly Dish[] {
  return photosOf(dish).map(({ photo, time }, index) =>
    index
      ? {
          ...dish.pairing?.parts[index],
          id: `${dish.id}-photo-${index + 1}`,
          photo,
          time,
          sync: dish.sync,
          inRoll: dish.inRoll,
        }
      : {
          ...dish,
          ...firstWritten(dish),
          photo,
          time,
          morePhotos: undefined,
          moreTimes: undefined,
          pairing: undefined,
        },
  )
}

/** 別々の品に戻す: each photo becomes a dish again. */
export function takeApart(arrangement: Arrangement, id: string): Arrangement {
  const ids = new Set([id])
  const [dish] = chosenDishes(arrangement, ids)
  const [source] = sourcesOf(arrangement, ids)
  if (!dish?.morePhotos?.length || !source) return arrangement
  const parts = partsOf(dish)
  return after(
    arrangement,
    arrangement.meals.map((meal) =>
      meal === source
        ? {
            ...meal,
            asks: undefined,
            dishes: [...meal.dishes.filter((item) => item !== dish), ...parts],
          }
        : meal,
    ),
    {
      kind: 'apart',
      count: parts.length,
      photos: parts.map(({ photo }) => photo),
      mealId: mealKey(source),
    },
  )
}

/** Gives a meal of the arrangement a place, with the area it is in. */
function placed(
  arrangement: Arrangement,
  key: string,
  place: Place,
): Arrangement {
  return {
    ...arrangement,
    meals: arrangement.meals.map((meal) =>
      mealKey(meal) === key
        ? {
            ...meal,
            place,
            area: areaOf(place, arrangement.recorded),
            locating: undefined,
          }
        : meal,
    ),
  }
}

/** One of the places of merged meals is chosen; the others stay to choose from. */
export function choosePlaceOf(
  arrangement: Arrangement,
  key: string,
  place: Place,
): Arrangement {
  return placed(arrangement, key, place)
}

/**
 * 場所を変更 on the page: another place for one meal. 元に戻す takes back the action before it and not the
 * place, unless that action made the meal out of two.
 */
export function changePlaceOf(
  arrangement: Arrangement,
  key: string,
  place: Place,
): Arrangement {
  const { [key]: _, ...places } = arrangement.places
  const { last } = arrangement
  const merged = last?.kind === 'merge' && last.mealId === key
  return {
    ...placed(arrangement, key, place),
    places,
    filled: arrangement.filled.filter((item) => item !== key),
    last:
      last && !merged
        ? { ...last, before: changePlaceOf(last.before, key, place) }
        : last,
  }
}

/**
 * ✓: what the records become. A meal of the strip that was arranged gives its place there to the one
 * with the newest dish.
 * @param records - The records.
 * @param arrangement - What the page holds.
 * @returns What changes.
 */
export function keepArrangement(
  records: Records,
  arrangement: Arrangement,
): Partial<Records> {
  const { meal, past, mealSelection } = records
  const before = new Set(
    groupDays(meal ? [meal, ...past] : past).find(
      ({ day }) => daysBetween(day, arrangement.date) === 0,
    )?.meals ?? [],
  )
  const others = [...(meal ? [meal] : []), ...past].filter(
    (item) => !before.has(item),
  )
  const all = groupDays([...others, ...arrangement.meals]).flatMap(
    ({ meals }) => meals,
  )
  const latest =
    !meal || !before.has(meal)
      ? meal
      : arrangement.meals.reduce<Meal | null>(
          (top, item) =>
            !top ||
            minuteOf(item.dishes[0]?.time ?? '') >=
              minuteOf(top.dishes[0]?.time ?? '')
              ? item
              : top,
          null,
        )
  const names = arrangement.meals.flatMap(({ place }) =>
    place.type === 'shop' ? [place.name] : [],
  )
  const find = (key?: string) => all.find((item) => mealKey(item) === key)
  // The page under this one goes on with the meal the dishes went into when its own is gone.
  const selected =
    mealSelection &&
    (find(mealSelection.mealId) ?? find(arrangement.opened) ?? null)
  const dishId = selected?.dishes.find(
    ({ id }) => id === mealSelection?.dishId,
  )?.id
  return {
    meal: latest,
    past: all.filter((item) => item !== latest),
    mealSelection: selected ? { mealId: mealKey(selected), dishId } : null,
    shops: [...new Set([...names, ...records.shops])],
    recentShops: [...new Set([...names, ...records.recentShops])],
  }
}
