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

/** Keeps the first sentence terminator or stops just before a newline. */
export function mealMemoExcerpt(value: string | null): string | null {
  if (!value) return null
  const end = value.search(/[。！？\n]/u)
  return (
    (end < 0 ? value : value.slice(0, end + (value[end] === '\n' ? 0 : 1))) ||
    null
  )
}
