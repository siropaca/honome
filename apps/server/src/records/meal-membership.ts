import { readRecordBody } from '@honome/api'
import {
  type ArrangementSave,
  type ArrangeOperation,
  resolveRecordArrangements,
} from '@honome/domain'
import type { Sql } from '../deps.ts'

/** Checks visible membership under the record lock and reports whether a stored membership backs the requested meal. */
export async function readMealPresence(
  sql: Sql,
  owner: string,
  mealId: string,
): Promise<'stored' | 'arranged' | 'empty'> {
  const [presence] = await sql.query<{ stored: boolean; arranged: boolean }>(
    `select
       exists(select 1 from memberships where account_id=$1 and meal_id=$2) as stored,
       exists(select 1 from record_changes where account_id=$1 and kind='arrange') as arranged`,
    [owner, mealId],
  )
  if (!presence.arranged) return presence.stored ? 'stored' : 'empty'

  const rows = await sql.query<{ op: string; kind: string; body: string }>(
    `select op, kind, convert_from(body, 'UTF8') as body
     from record_changes where account_id=$1 and kind='arrange' order by seq`,
    [owner],
  )
  const arrangements: ArrangeOperation[] = []
  for (const row of rows) {
    const parsed = readRecordBody(row, owner)
    if (parsed.ok && parsed.value.kind === 'arrange') {
      arrangements.push({
        ...parsed.value,
        changedAt: Date.parse(parsed.value.changedAt),
      })
    }
  }

  // Removal deletes the membership and original photo link in the same transaction.
  const saves = await sql.query<ArrangementSave>(
    `select m.item_id as "itemId", m.meal_id as "mealId", p.photo_id as "photoId",
       (extract(epoch from i.at) * 1000)::float8 as "atMs",
       i.offset_min::int as "offsetMinutes"
     from memberships m
     join items i using (account_id, item_id, save_id)
     join item_photos p using (account_id, item_id, save_id)
     where m.account_id=$1`,
    [owner],
  )
  const { meals, mealTargets } = resolveRecordArrangements({
    saves,
    arrangements,
    edits: [],
    removals: [],
  })
  const target = mealTargets[mealId] ?? mealId
  if (!meals.some((meal) => meal.mealId === target)) return 'empty'
  return presence.stored ? 'stored' : 'arranged'
}
