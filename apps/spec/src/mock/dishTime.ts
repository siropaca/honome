import { type DayKey, dayId, dayOf, minuteOfDay } from '@honome/domain'
import { nominalDate } from '../screens/record/placeWords.ts'
import { referenceDate } from './dayClock.ts'
import { type Dish, type Meal, mealKey } from './records.ts'

/*
 * Which meal a dish is in once its time is changed: pure, so that the card can show it before
 * anything is kept, and ✓ then does exactly what was shown.
 */

/** A dish this many minutes from the nearest dish of a meal can still be of that meal. */
const sameMealMinutes = 180

/** Minutes of the record's day, which runs from 5:00 to 4:59. */
const dayMinutes = 24 * 60

/** Where in the record's day midnight comes. */
const midnight = minuteOfDay(0, 0)

/** What changing a dish's time does to its meals. */
export type TimeMove =
  /** The dish stays in its meal. */
  | { readonly kind: 'same'; readonly meals: readonly Meal[] }
  /** It goes into the meal before or after, or starts one. */
  | {
      readonly kind: 'next' | 'previous' | 'new'
      /** The meal it leaves, as it was. */
      readonly from: Meal
      /** The same meal without it, unless nothing is left of it. */
      readonly left?: Meal
      /** The meal it goes into, as it was, unless it is a new one. */
      readonly joined?: Meal
      /** The same meal with it. */
      readonly to: Meal
      readonly meals: readonly Meal[]
    }

/**
 * Where a clock time stands in the record's day.
 * @param time - Clock time (9:12).
 * @returns Minutes from 5:00.
 */
export function minuteOf(time: string): number {
  const [hour = 0, minute = 0] = time.split(':').map(Number)
  return minuteOfDay(hour, minute)
}

/**
 * The clock time at a minute of the record's day.
 * @param at - Minutes from 5:00.
 * @returns Clock time (9:12).
 */
export function timeAt(at: number): string {
  const clock = (at + dayMinutes - midnight) % dayMinutes
  return `${Math.floor(clock / 60)}:${String(clock % 60).padStart(2, '0')}`
}

/** The day a meal is under in the record: before 5:00 it is still the day before. */
function recordDay(meal: Meal): DayKey {
  const date = nominalDate(meal.day)
  const at = minuteOf(meal.dishes.at(-1)?.time ?? '')
  date.setUTCHours(at >= midnight ? 0 : 12)
  return dayOf(date, 0) ?? referenceDate
}

/** The calendar date of a meal of a record's day, told by when its first dish was. */
function calendarDay(day: DayKey, first: string): Meal['day'] {
  const date = new Date(
    Date.UTC(day.y, day.m - 1, day.d + (minuteOf(first) >= midnight ? 1 : 0)),
  )
  const { y, m, d } = referenceDate
  const ago = Math.round((Date.UTC(y, m - 1, d) - date.getTime()) / 86400000)
  if (ago === 0) return 'today'
  if (ago === 1) return 'yesterday'
  const year = date.getUTCFullYear()
  return {
    ...(year === y ? {} : { year }),
    month: date.getUTCMonth() + 1,
    day: date.getUTCDate(),
  }
}

/**
 * The last time a dish can be given. On the day it is now, no time still to come; the time the
 * dish already has can always stay.
 * @param meals - Every meal.
 * @param dishId - The dish.
 * @param clock - The time of the phone.
 * @returns The clock time, or undefined for a dish of a day that is over.
 */
export function latestTime(
  meals: readonly Meal[],
  dishId: string,
  clock: string,
): string | undefined {
  const meal = meals.find(({ dishes }) => dishes.some((d) => d.id === dishId))
  const own = meal?.dishes.find((d) => d.id === dishId)?.time
  if (!meal || !own) return undefined
  const { y, m, d } = referenceDate
  // Before 5:00 it is still the day before.
  const early = minuteOf(clock) >= midnight ? 1 : 0
  const today = dayOf(new Date(Date.UTC(y, m - 1, d - early, 12)), 0)
  if (!today || dayId(recordDay(meal)) !== dayId(today)) return undefined
  return minuteOf(own) > minuteOf(clock) ? own : clock
}

/** A meal of the given dishes, in their order, under the same day and key. */
function withDishes(meal: Meal, dishes: readonly Dish[]): Meal {
  const ordered = [...dishes].sort(
    (a, b) => minuteOf(b.time) - minuteOf(a.time),
  )
  return {
    ...meal,
    id: mealKey(meal),
    day: calendarDay(recordDay(meal), ordered.at(-1)?.time ?? ''),
    dishes: ordered,
  }
}

/** How far a minute is from the dishes of a meal: 0 between its first and its last. */
function distance(dishes: readonly Dish[], at: number): number {
  const minutes = dishes.map((dish) => minuteOf(dish.time))
  return Math.max(0, Math.min(...minutes) - at, at - Math.max(...minutes))
}

/**
 * What a new time does to a dish and its meals. It goes to the meal of the same day that is
 * nearest, at most three hours away, and stays where it is when no other is nearer. The only dish
 * of a meal takes its meal along instead of starting another.
 * @param meals - Every meal.
 * @param dishId - The dish.
 * @param time - Its new clock time, of the same record's day.
 * @returns The move, with every meal as it is after it.
 */
export function moveInTime(
  meals: readonly Meal[],
  dishId: string,
  time: string,
): TimeMove {
  const from = meals.find((meal) => meal.dishes.some((d) => d.id === dishId))
  const before = from?.dishes.find((d) => d.id === dishId)
  if (!from || !before || before.time === time) return { kind: 'same', meals }
  const dish = { ...before, time }
  const at = minuteOf(time)
  const others = from.dishes.filter((d) => d.id !== dishId)
  const own = distance(others.length > 0 ? others : [before], at)
  const day = dayId(recordDay(from))
  const nearest = meals
    .filter((meal) => meal !== from && dayId(recordDay(meal)) === day)
    .map((meal) => ({ meal, away: distance(meal.dishes, at) }))
    .filter(({ away }) => away <= sameMealMinutes && away < own)
    .sort((a, b) => a.away - b.away)[0]?.meal
  if (!nearest && (others.length === 0 || own <= sameMealMinutes)) {
    const to = withDishes(from, [dish, ...others])
    return {
      kind: 'same',
      meals: meals.map((meal) => (meal === from ? to : meal)),
    }
  }
  const left = others.length > 0 ? withDishes(from, others) : undefined
  // The memo of a meal with nothing left goes along, in the order of their times.
  const memo = (joined: Meal) =>
    left
      ? joined.memo
      : [from, joined]
          .sort((a, b) => firstMinute(a) - firstMinute(b))
          .map((meal) => meal.memo)
          .filter(Boolean)
          .join('\n') || undefined
  const to = nearest
    ? {
        ...withDishes(nearest, [dish, ...nearest.dishes]),
        memo: memo(nearest),
      }
    : {
        id: `${dishId}-meal`,
        now: false,
        day: calendarDay(recordDay(from), time),
        place: from.place,
        area: from.area,
        dishes: [dish],
      }
  return {
    kind: !nearest
      ? 'new'
      : firstMinute(nearest) > firstMinute(from)
        ? 'next'
        : 'previous',
    from,
    left,
    joined: nearest,
    to,
    meals: [
      ...meals.flatMap((meal) =>
        meal === from ? (left ?? []) : meal === nearest ? to : meal,
      ),
      ...(nearest ? [] : [to]),
    ],
  }
}

/** When a meal began, in the record's day. */
function firstMinute(meal: Meal): number {
  return minuteOf(meal.dishes.at(-1)?.time ?? '')
}

/** Puts the meal of the latest dish first: it is the one on the strip. */
function newestFirst(a: Meal, b: Meal): number {
  return (
    dayId(recordDay(b)).localeCompare(dayId(recordDay(a))) ||
    minuteOf(b.dishes[0]?.time ?? '') - minuteOf(a.dishes[0]?.time ?? '')
  )
}

/**
 * The meals as the records keep them: the one with the latest dish on the strip, the others behind
 * it. One that was not on the strip before takes the next shot only while it is near the clock.
 * @param meals - Every meal.
 * @param strip - The meal on the strip until now.
 * @param clock - The time of the phone.
 * @returns The meal of the strip, and the others newest first.
 */
export function stripAndPast(
  meals: readonly Meal[],
  strip: Meal | null,
  clock: string,
): { readonly meal: Meal | null; readonly past: readonly Meal[] } {
  const [first, ...rest] = [...meals].sort(newestFirst)
  if (!first) return { meal: null, past: [] }
  const since = minuteOf(clock) - minuteOf(first.dishes[0]?.time ?? '')
  const stays = strip !== null && mealKey(strip) === mealKey(first)
  const now = stays
    ? strip.now
    : dayId(recordDay(first)) === dayId(referenceDate) &&
      since >= 0 &&
      since <= sameMealMinutes
  return {
    meal: { ...first, now },
    past: rest.map((meal) => (meal.now ? { ...meal, now: false } : meal)),
  }
}
