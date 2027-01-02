import { dayId, recordDayClock } from './dates.ts'

interface MealStart {
  readonly mealId: string
  readonly atMs: number | null
  readonly offsetMinutes: number | null
  readonly wallTime?: string | null
}

export interface AdjacentRecordMealsInput {
  readonly mealId: string
  /** Whether the list includes all meals for the selected meal's day. */
  readonly complete: boolean
  readonly meals: readonly MealStart[]
}

interface AdjacentMeals {
  readonly previous: string | null
  readonly next: string | null
}

/** Finds the meals just before and after the selected meal on its capture day. */
export function adjacentRecordMeals(
  input: AdjacentRecordMealsInput,
): AdjacentMeals {
  const { mealId, complete, meals } = input
  const empty = { previous: null, next: null }
  if (!complete) return empty
  const selected = meals.find((meal) => meal.mealId === mealId)
  if (!selected || selected.atMs === null) return empty
  const day = recordDayClock(
    selected.atMs,
    selected.offsetMinutes,
    selected.wallTime,
  )?.day
  if (!day) return empty
  const selectedDay = dayId(day)
  const sameDay = meals.flatMap((meal) => {
    if (meal.atMs === null) return []
    const day = recordDayClock(
      meal.atMs,
      meal.offsetMinutes,
      meal.wallTime,
    )?.day
    return day && dayId(day) === selectedDay
      ? [{ mealId: meal.mealId, atMs: meal.atMs }]
      : []
  })
  sameDay.sort(
    (a, b) =>
      a.atMs - b.atMs ||
      (a.mealId < b.mealId ? -1 : a.mealId > b.mealId ? 1 : 0),
  )
  const index = sameDay.findIndex((meal) => meal.mealId === mealId)
  return {
    previous: sameDay[index - 1]?.mealId ?? null,
    next: sameDay[index + 1]?.mealId ?? null,
  }
}
