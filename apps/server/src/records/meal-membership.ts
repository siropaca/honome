import { readRecordBody } from '@honome/api'
import {
  type ArrangementSave,
  type ArrangeOperation,
  resolveRecordArrangements,
} from '@honome/domain'
import type { Sql } from '../deps.ts'

type MembershipRecord =
  | (ArrangementSave & { removed: false })
  | { itemId: string; removed: true }

/** Reads the owner's validated arrangement history with normalized clocks. */
export async function readMealArrangements(sql: Sql, owner: string) {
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
  return arrangements
}

/** Includes every component connected by a pair, even when a later operation splits it. */
function includePairedItems(
  itemIds: Set<string>,
  arrangements: readonly ArrangeOperation[],
) {
  const groups = new Map<string, (readonly string[])[]>()
  for (const change of arrangements) {
    if (change.action !== 'pair') continue
    for (const itemId of change.items) {
      const previous = groups.get(itemId)
      if (previous) previous.push(change.items)
      else groups.set(itemId, [change.items])
    }
  }
  const visited = new Set<readonly string[]>()
  // Iteration also visits newly added members, including transitive overlaps.
  for (const itemId of itemIds) {
    for (const group of groups.get(itemId) ?? []) {
      if (visited.has(group)) continue
      visited.add(group)
      for (const member of group) itemIds.add(member)
    }
  }
}

/** Replays the shared resolver using only saves that can affect the requested items or meals. */
export async function readMealMembership(
  sql: Sql,
  owner: string,
  arrangements: readonly ArrangeOperation[],
  mealIds: readonly string[],
  itemIds: readonly string[] = [],
) {
  const { mealTargets } = resolveRecordArrangements({
    saves: [],
    photos: [],
    arrangements: arrangements.filter(({ action }) => action === 'merge'),
    edits: [],
    removals: [],
  })
  const targets = new Set(mealIds.map((id) => mealTargets[id] ?? id))
  const sources = new Set(targets)
  for (const [source, target] of Object.entries(mealTargets)) {
    if (target && targets.has(target)) sources.add(source)
  }

  const stored = sources.size
    ? await sql.query<{ itemId: string }>(
        `select m.item_id as "itemId" from unnest($2::uuid[]) as source(meal_id)
         cross join lateral (
           select item_id from memberships where account_id=$1 and meal_id=source.meal_id offset 0
         ) m`,
        [owner, [...sources]],
      )
    : []
  const candidates = new Set([
    ...itemIds,
    ...stored.map(({ itemId }) => itemId),
  ])
  for (const change of arrangements) {
    if (
      ((change.action === 'split' || change.action === 'move') &&
        sources.has(change.to)) ||
      (change.action === 'apart' && sources.has(change.from))
    ) {
      for (const itemId of change.items) candidates.add(itemId)
    }
  }
  includePairedItems(candidates, arrangements)
  const keys = [...candidates]
  const records = keys.length
    ? await sql.query<MembershipRecord>(
        `select original.* from unnest($2::uuid[]) as candidate(item_id)
         cross join lateral (
           select m.item_id as "itemId", m.meal_id as "mealId", i.method, null as name,
             (extract(epoch from i.at) * 1000)::float8 as "atMs",
             i.offset_min::int as "offsetMinutes", false as removed
           from memberships m
           join items i using (account_id, item_id, save_id)
           where m.account_id=$1 and m.item_id=candidate.item_id
           union all
           select r.item_id, null, null, null, 0, null, true from removed_items r
           where r.account_id=$1 and r.item_id=candidate.item_id
         ) original`,
        [owner, keys],
      )
    : []
  const saves: ArrangementSave[] = []
  const removals: { itemId: string }[] = []
  // Only identity survives a removal, but it can still connect overlapping pairs.
  const removedSaves: ArrangementSave[] = []
  for (const record of records) {
    const { itemId } = record
    if (record.removed) {
      removals.push({ itemId })
      removedSaves.push({
        itemId,
        mealId: '',
        method: 'camera',
        name: null,
        atMs: 0,
        offsetMinutes: null,
      })
    } else {
      const { mealId, method, name, atMs, offsetMinutes } = record
      saves.push({ itemId, mealId, method, name, atMs, offsetMinutes })
    }
  }
  const result = resolveRecordArrangements({
    saves: [...saves, ...removedSaves],
    photos: [],
    arrangements,
    edits: [],
    removals,
  })
  const mealByItem = new Map<string, string>()
  for (const { mealId, members } of result.dishes) {
    for (const { itemId } of members) mealByItem.set(itemId, mealId)
  }
  return {
    mealTargets: result.mealTargets,
    occupiedMeals: new Set(result.meals.map(({ mealId }) => mealId)),
    mealByItem,
    saves,
    sources,
  }
}

/** Resolves original assignment destinations without merging meals or pairing items. */
export function assignedMeals(
  saves: readonly ArrangementSave[],
  arrangements: readonly ArrangeOperation[],
) {
  return resolveRecordArrangements({
    saves,
    photos: [],
    arrangements: arrangements.filter(
      ({ action }) => action !== 'merge' && action !== 'pair',
    ),
    edits: [],
    removals: [],
  }).meals.map(({ mealId }) => mealId)
}

/** Reports whether a stored membership backs the requested, visible meal. */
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

  const arrangements = await readMealArrangements(sql, owner)
  const { occupiedMeals, mealTargets } = await readMealMembership(
    sql,
    owner,
    arrangements,
    [mealId],
  )
  const target = mealTargets[mealId] ?? mealId
  if (!occupiedMeals.has(target)) return 'empty'
  return presence.stored ? 'stored' : 'arranged'
}
