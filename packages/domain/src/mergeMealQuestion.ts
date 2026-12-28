export type MealQuestionReason = 'opened' | 'answered' | 'dayChanged'

export interface MealQuestionEnd {
  readonly endedAtMs: number
  readonly reason: MealQuestionReason
}

export interface MealQuestionState {
  readonly askedAtMs: number
  readonly offsetMin: number
  readonly end?: MealQuestionEnd
}

const reasonOrder: Record<MealQuestionReason, number> = {
  opened: 0,
  answered: 1,
  dayChanged: 2,
}

function firstEnd(left?: MealQuestionEnd, right?: MealQuestionEnd) {
  if (left === undefined) return right
  if (right === undefined) return left
  if (left.endedAtMs !== right.endedAtMs)
    return left.endedAtMs < right.endedAtMs ? left : right
  return reasonOrder[left.reason] <= reasonOrder[right.reason] ? left : right
}

/** Takes the earliest start and end independently, keeping each time with its associated value. */
export function mergeMealQuestion(
  left: MealQuestionState | null,
  right: MealQuestionState | null,
): MealQuestionState | null {
  if (left === null) return right
  if (right === null) return left
  const start =
    left.askedAtMs < right.askedAtMs ||
    (left.askedAtMs === right.askedAtMs && left.offsetMin <= right.offsetMin)
      ? left
      : right
  const end = firstEnd(left.end, right.end)
  const { askedAtMs, offsetMin } = start
  return end === undefined
    ? { askedAtMs, offsetMin }
    : { askedAtMs, offsetMin, end }
}
