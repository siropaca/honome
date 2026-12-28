import { dayStartHour } from './dates.ts'
import { type FeelingAnswer, feelingForAnswer } from './itemEdits.ts'

const dayMs = 24 * 60 * 60 * 1000
const sevenDaysMs = 7 * dayMs

export interface FeelingQuestionItem {
  readonly id: string
  readonly atMs: number
  readonly name?: string | null
  readonly answer?: FeelingAnswer | null
}

export interface FeelingQuestionState {
  readonly mealId: string
  readonly askedAtMs: number
  readonly offsetMin: number
  readonly endedAtMs?: number | null
}

export interface FeelingQuestionInput {
  readonly nowMs: number
  readonly candidateMealId?: string | null
  readonly band: 'empty' | 'current' | 'previous'
  readonly mealId?: string | null
  readonly canShow: boolean
  readonly items: readonly FeelingQuestionItem[]
  readonly ratedNames: readonly string[]
  readonly question?: FeelingQuestionState | null
  readonly startedHere: boolean
  readonly answeredAtMs?: number | null
  readonly nextDayAtMs: number
  /** Next change already scheduled by the band. */
  readonly refreshAtMs?: number | null
}

export interface FeelingQuestionEnd {
  readonly mealId: string
  readonly endedAtMs: number
  readonly reason: 'answered' | 'dayChanged'
}

export interface FeelingQuestionResult {
  readonly display: 'none' | 'start' | 'continue'
  readonly mealId: string | null
  readonly itemId: string | null
  readonly end: FeelingQuestionEnd | null
  readonly refreshAtMs: number | null
}

/** Pins the next 05:00 to the offset recorded when the question was first shown. */
function dayEnd(question: FeelingQuestionState): number {
  const shifted =
    (question.askedAtMs % dayMs) +
    (question.offsetMin - dayStartHour * 60) * 60_000
  const elapsed = ((shifted % dayMs) + dayMs) % dayMs
  return question.askedAtMs + dayMs - elapsed
}

/** Closes an open question even when its meal is no longer visible. */
function questionEnd(
  { question, nowMs, answeredAtMs }: FeelingQuestionInput,
  dayEndAtMs: number | null,
): FeelingQuestionEnd | null {
  if (!question || question.endedAtMs != null) return null
  const { mealId, askedAtMs } = question
  const answer = answeredAtMs == null ? null : Math.max(answeredAtMs, askedAtMs)
  if (
    dayEndAtMs !== null &&
    dayEndAtMs <= nowMs &&
    (answer === null || dayEndAtMs < answer)
  )
    return { mealId, endedAtMs: dayEndAtMs, reason: 'dayChanged' }
  return answer === null
    ? null
    : { mealId, endedAtMs: answer, reason: 'answered' }
}

/** Decides the question for the previous meal captured at foreground entry. Names are pretrimmed. */
export function feelingQuestion(
  input: FeelingQuestionInput,
): FeelingQuestionResult {
  const {
    nowMs,
    candidateMealId,
    band,
    mealId,
    canShow,
    items,
    ratedNames,
    question,
    startedHere,
    nextDayAtMs,
  } = input
  const dayEndAtMs = question == null ? null : dayEnd(question)
  const end = questionEnd(input, dayEndAtMs)
  const firstAtMs = items.reduce<number | null>(
    (first, item) => (first === null ? item.atMs : Math.min(first, item.atMs)),
    null,
  )
  const waitingForEnd =
    question != null && question.endedAtMs == null && end === null
  const isCandidate =
    band === 'previous' && mealId != null && mealId === candidateMealId
  const recent =
    firstAtMs !== null && firstAtMs <= nowMs && nowMs - firstAtMs <= sevenDaysMs
  let display: FeelingQuestionResult['display'] = 'none'
  if (
    canShow &&
    isCandidate &&
    recent &&
    (question == null
      ? nextDayAtMs > nowMs
      : waitingForEnd && startedHere && question.mealId === mealId) &&
    !items.some((item) => feelingForAnswer(item.answer) !== null)
  ) {
    const known = new Set(ratedNames)
    if (
      items.some(
        ({ name, answer }) => answer == null && (!name || !known.has(name)),
      )
    )
      display = question == null ? 'start' : 'continue'
  }

  const upcoming = [
    input.refreshAtMs,
    isCandidate && recent && firstAtMs !== null
      ? firstAtMs + sevenDaysMs + 1
      : null,
    waitingForEnd ? dayEndAtMs : null,
    display === 'start' ? nextDayAtMs : null,
  ].filter((at): at is number => at != null && at > nowMs)

  return {
    display,
    mealId: display === 'none' ? null : (mealId ?? null),
    itemId:
      display !== 'none' && items.length === 1 ? (items[0]?.id ?? null) : null,
    end,
    refreshAtMs: upcoming.length ? Math.min(...upcoming) : null,
  }
}
