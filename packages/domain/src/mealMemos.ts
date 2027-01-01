import { normalizeItemMemo } from './itemEdits.ts'

export const normalizeMealMemo = normalizeItemMemo

export interface MealMemoEdit {
  readonly op: string
  readonly changedAt: number
  readonly value: string | null
}

/** Picks the winner independently of receipt order. */
export function resolveMealMemo(
  edits: readonly MealMemoEdit[],
): MealMemoEdit | undefined {
  return edits.reduce<MealMemoEdit | undefined>((winner, edit) => {
    return !winner ||
      edit.changedAt > winner.changedAt ||
      (edit.changedAt === winner.changedAt && edit.op > winner.op)
      ? edit
      : winner
  }, undefined)
}

/** Puts the whole memo on one line: lines are joined by a space, and blank ones are left out. */
export function mealMemoExcerpt(value: string | null): string | null {
  const lines = value?.split('\n').map((line) => line.trim()) ?? []
  return lines.filter(Boolean).join(' ') || null
}
