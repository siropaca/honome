import type { Feeling } from './model.ts'

/** An answer to the feeling question, including opting out of rating the item. */
export type FeelingAnswer = Feeling | 'declined'

/** Projects an answer onto the ratings shared by rankings and taste summaries. */
export function feelingForAnswer(
  answer?: FeelingAnswer | null,
): Feeling | null {
  return answer === 'declined' ? null : (answer ?? null)
}

/** The fields written by an item edit, with times in UTC milliseconds. */
export interface ItemEdit {
  /** Canonical lowercase operation ID. Retries carry the same edit. */
  readonly op: string
  readonly changedAt: number
  readonly name?: { readonly value: string | null }
  readonly memo?: { readonly value: string | null }
  readonly feeling?: {
    readonly value: FeelingAnswer | null
    readonly answeredAt: number
    readonly surface: string
  }
}

interface CurrentField<T> {
  readonly value: T | null
  /** Null only when this field has no edits yet. */
  readonly changedAt: number | null
}

/** The current values and last edit times for one item. */
export interface CurrentItemFields {
  readonly name: CurrentField<string>
  readonly memo: CurrentField<string>
  readonly feeling: CurrentField<FeelingAnswer> & {
    readonly answeredAt: number | null
  }
}

const fields = ['name', 'memo', 'feeling'] as const

/** Picks each field's latest edit from a single item's edits, independent of receipt order. */
export function resolveItemEdits(
  edits: readonly ItemEdit[],
): CurrentItemFields {
  const winners: Partial<Record<(typeof fields)[number], ItemEdit>> = {}
  for (const edit of edits) {
    for (const field of fields) {
      if (edit[field] === undefined) continue
      const winner = winners[field]
      if (
        !winner ||
        edit.changedAt > winner.changedAt ||
        (edit.changedAt === winner.changedAt && edit.op > winner.op)
      )
        winners[field] = edit
    }
  }

  const { name, memo, feeling } = winners
  return {
    name: {
      value: name?.name?.value ?? null,
      changedAt: name?.changedAt ?? null,
    },
    memo: {
      value: memo?.memo?.value ?? null,
      changedAt: memo?.changedAt ?? null,
    },
    feeling: {
      value: feeling?.feeling?.value ?? null,
      changedAt: feeling?.changedAt ?? null,
      answeredAt: feeling?.feeling?.answeredAt ?? null,
    },
  }
}

/** Advances past the times observed when opening the fields being written. */
export function nextItemEditChangedAt(
  nowMs: number,
  observedChangedAt: readonly (number | null)[],
): number {
  let changedAt = nowMs
  for (const observed of observedChangedAt) {
    if (observed !== null) changedAt = Math.max(changedAt, observed + 1)
  }
  return changedAt
}

/** Rejects text that cannot be stored without changing or losing code points. */
function requireItemText(input: string): void {
  if (input.includes('\0') || /\p{Surrogate}/u.test(input))
    throw new TypeError('Item text contains NUL or an unpaired surrogate')
}

/** Trims the name and maps empty text or the supplied display label to null. */
export function normalizeItemName(
  input: string,
  unnamedLabel: string,
): string | null {
  requireItemText(input)
  const name = input.replace(/[\r\n\u2028\u2029]+/gu, ' ').trim()
  return name === '' || name === unnamedLabel ? null : name
}

/** Normalizes line endings, preserving whitespace and mapping empty text to null. */
export function normalizeItemMemo(input: string): string | null {
  requireItemText(input)
  return input === '' ? null : input.replace(/\r\n|[\r\u2028\u2029]/gu, '\n')
}

/** The memo as a screen shows it: blank space and lines at its end stay in the record only. */
export function displayedMemo(value: string | null): string | null {
  return value?.trimEnd() || null
}

export type MemoCompletion =
  | { readonly kind: 'unchanged' | 'tooLong' | 'invalidText' }
  | { readonly kind: 'changed'; readonly value: string | null }

/** Finalizes either kind of memo when the user presses Done. */
export function finalizeMemo(
  input: string,
  previous: string | null,
): MemoCompletion {
  const original = previous ?? ''
  if (input === original) return { kind: 'unchanged' }
  let trimmed: string
  try {
    trimmed = displayedMemo(normalizeItemMemo(input)) ?? ''
  } catch {
    return { kind: 'invalidText' }
  }
  if (trimmed === original) return { kind: 'unchanged' }
  if (new TextEncoder().encode(trimmed).length > 65_536)
    return { kind: 'tooLong' }
  return { kind: 'changed', value: trimmed || null }
}
