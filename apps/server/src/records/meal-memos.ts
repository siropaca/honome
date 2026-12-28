import { readRecordBody } from '@honome/api'
import type { Sql } from '../deps.ts'

export interface MealMemoTarget {
  owner: string
  mealId: string
}

export interface StoredMealMemo {
  account_id: string
  meal_id: string | null
  kind: string
  op: string
  body: Uint8Array | null
}

const utf8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true })

/** Reads only valid memo operations, including unmodified bytes for replay. */
export function readStoredMealMemo(row: StoredMealMemo) {
  if (!row.body || row.kind !== 'mealMemo') return undefined
  try {
    const body = utf8.decode(row.body)
    const parsed = readRecordBody(
      { op: row.op, kind: row.kind, body },
      row.account_id,
    )
    if (
      parsed.ok &&
      parsed.value.kind === 'mealMemo' &&
      parsed.value.mealId === row.meal_id
    )
      return { body, value: parsed.value }
  } catch (error) {
    if (!(error instanceof TypeError || error instanceof RangeError))
      throw error
  }
  return undefined
}

interface MemoHistory extends MealMemoTarget {
  latest: { op: string; at: string; clear: boolean }
  textOps: string[]
}

/** Streams one meal at a time without projecting untrusted JSON in SQL. */
async function* memoHistories(
  sql: Sql,
  emptyOnly: boolean,
  target?: MealMemoTarget,
) {
  let cursor: StoredMealMemo | undefined
  let meal: MemoHistory | undefined
  for (;;) {
    const rows: StoredMealMemo[] = await sql.query<StoredMealMemo>(
      `select c.account_id,c.meal_id,c.op,c.kind,c.body from record_changes c
      where c.kind='mealMemo' and c.meal_id is not null
        and ($1::uuid is null or (c.account_id,c.meal_id)=($1,$2::uuid))
        and ($3::uuid is null or (c.account_id,c.meal_id,c.op)>($3,$4::uuid,$5::uuid))
        ${
          emptyOnly
            ? `and not exists(select 1 from memberships m
          where m.account_id=c.account_id and m.meal_id=c.meal_id)`
            : ''
        }
      order by c.account_id,c.meal_id,c.op limit 128`,
      [
        target?.owner ?? null,
        target?.mealId ?? null,
        cursor?.account_id ?? null,
        cursor?.meal_id ?? null,
        cursor?.op ?? null,
      ],
    )
    for (const row of rows) {
      const parsed = readStoredMealMemo(row)
      if (!parsed) continue
      const { owner, mealId, op, changedAt, memo } = parsed.value
      const latest = { op, at: changedAt, clear: memo.value === null }
      if (!meal || meal.owner !== owner || meal.mealId !== mealId) {
        if (meal) yield meal
        meal = { owner, mealId, latest, textOps: [] }
      } else if (
        changedAt > meal.latest.at ||
        (changedAt === meal.latest.at && op > meal.latest.op)
      ) {
        meal.latest = latest
      }
      if (!latest.clear) meal.textOps.push(op)
    }
    if (rows.length < 128) break
    cursor = rows.at(-1)
  }
  if (meal) yield meal
}

/** Preserves sequence anchors and clear receipts, including old clears. */
export async function purgeMealMemos(sql: Sql, target?: MealMemoTarget) {
  for await (const meal of memoHistories(sql, true, target)) {
    if (!meal.latest.clear || !meal.textOps.length) continue
    await sql.query(
      `update record_changes set kind='purged',body=null,digest=null
       where account_id=$1 and meal_id=$2 and op=any($3::uuid[])`,
      [meal.owner, meal.mealId, meal.textOps],
    )
  }
}

/** Verifies restored snapshots against the same condition used by live commits. */
export async function countUnpurgedMealMemos(sql: Sql): Promise<number> {
  let count = 0
  for await (const meal of memoHistories(sql, true)) {
    if (meal.latest.clear) count += meal.textOps.length
  }
  return count
}

/** Reports only meal IDs where a clear hides saved text after a voided removal. */
export async function hiddenMemoAfterVoid(
  sql: Sql,
  targets: Iterable<MealMemoTarget>,
) {
  const ids = new Set<string>()
  for (const target of targets) {
    for await (const meal of memoHistories(sql, false, target)) {
      if (meal.latest.clear && meal.textOps.length) ids.add(meal.mealId)
    }
  }
  return [...ids].sort()
}
