import { photoRecordKinds, type RecordBody } from '@honome/api'
import {
  type ArrangeOperation,
  type RecordPlaceDecision,
  winningPlace,
} from '@honome/domain'
import type { Sql } from '../deps.ts'
import { failRecordOperation } from '../errors.ts'
import {
  assignedMeals,
  readMealArrangements,
  readMealMembership,
  readMealPresence,
} from './meal-membership.ts'
import { photoKey } from './photo-store.ts'

type Removal = Extract<RecordBody, { kind: 'remove' }>

/** Applies a removal and purges affected bodies while preserving sequence anchors. */
export async function removeCapture(
  sql: Sql,
  body: Removal,
  now: Date,
  deferMealCleanup = false,
) {
  const { owner, itemId, photoId, op, removedAt } = body
  const [membership] = await sql.query<{ meal_id: string; save_id: string }>(
    'select meal_id, save_id from memberships where account_id=$1 and item_id=$2',
    [owner, itemId],
  )
  const mealId = membership?.meal_id ?? null
  const arrangements =
    mealId && !deferMealCleanup ? await readMealArrangements(sql, owner) : []
  let displayedMealId = mealId
  if (arrangements.length) {
    const { mealByItem } = await readMealMembership(
      sql,
      owner,
      arrangements,
      [],
      [itemId],
    )
    displayedMealId = mealByItem.get(itemId) ?? mealId
  }
  const candidates = await sql.query<{
    photo_id: string
    item_id: string
    linked: boolean
  }>(
    `select o.photo_id, o.item_id, exists(
      select 1 from item_photos l where l.account_id=o.account_id and l.photo_id=o.photo_id and l.item_id=$2
    ) as linked from photo_objects o
    where o.account_id=$1 and (o.item_id=$2 or o.photo_id=$3 or exists(
      select 1 from item_photos l where l.account_id=o.account_id and l.photo_id=o.photo_id and l.item_id=$2
    )) order by o.photo_id for update of o`,
    [owner, itemId, photoId],
  )
  if (
    photoId &&
    ((candidates.some((row) => row.linked) &&
      !candidates.some((row) => row.linked && row.photo_id === photoId)) ||
      candidates.some(
        (row) =>
          row.photo_id === photoId && row.item_id !== itemId && !row.linked,
      ))
  )
    failRecordOperation('content_mismatch', op)
  if (photoId && !candidates.some((row) => row.photo_id === photoId)) {
    await sql.query(
      `insert into photo_objects(account_id, photo_id, item_id, object_key, state, retired_at)
      values ($1,$2,$3,$4,'retired',$5)`,
      [owner, photoId, itemId, photoKey({ owner, photoId }), now],
    )
  }

  await sql.query(
    'delete from item_photos where account_id=$1 and item_id=$2',
    [owner, itemId],
  )
  const retired = await sql.query<{ photo_id: string }>(
    `
    update photo_objects o set state='retired', retired_at=$3, expires_at=null
    where o.account_id=$1 and o.photo_id=any($2::uuid[]) and o.state in ('reserved','live','missing','corrupt')
      and not exists(select 1 from item_photos p where p.account_id=o.account_id and p.photo_id=o.photo_id)
    returning o.photo_id`,
    [owner, candidates.map((row) => row.photo_id), now],
  )
  const retiredIds = retired.map((row) => row.photo_id)
  const removedPhoto =
    photoId &&
    (!candidates.some((row) => row.photo_id === photoId) ||
      retiredIds.includes(photoId))
      ? photoId
      : (retiredIds[0] ?? null)
  await sql.query('insert into removed_items values ($1,$2,$3,$4,$5,$6)', [
    owner,
    itemId,
    op,
    removedAt,
    now,
    removedPhoto,
  ])
  await sql.query(
    'delete from roll_results where account_id=$1 and (save_id=$2 or photo_id=any($3::uuid[]))',
    [owner, membership?.save_id ?? null, retiredIds],
  )
  if (retiredIds.length) {
    for (const table of ['photo_sources', 'photo_locations', 'photos'])
      await sql.query(
        `delete from ${table} where account_id=$1 and photo_id=any($2::uuid[])`,
        [owner, retiredIds],
      )
  }
  await sql.query(
    'delete from item_locations where account_id=$1 and item_id=$2',
    [owner, itemId],
  )
  await sql.query(
    'delete from memberships where account_id=$1 and item_id=$2',
    [owner, itemId],
  )
  await sql.query('delete from items where account_id=$1 and item_id=$2', [
    owner,
    itemId,
  ])

  const emptyMeals =
    !deferMealCleanup && mealId && displayedMealId
      ? await cleanEmptyMeals(sql, owner, arrangements, mealId, displayedMealId)
      : []
  await sql.query(
    `update record_changes set kind='purged', body=null, digest=null
    where account_id=$1 and (
      (kind=any($5::text[]) and (item_id=$2 or save_id=$3))
      or (kind='edit' and item_id=$2)
      or (kind='roll' and photo_id=any($4::uuid[]))
    )`,
    [
      owner,
      itemId,
      membership?.save_id ?? null,
      retiredIds,
      [...photoRecordKinds, 'write', 'locate', 'roll'],
    ],
  )
  return { removedPhoto, mealId, emptyMeals }
}

/** Purges places only for meals left empty by the removal. */
async function cleanEmptyMeals(
  sql: Sql,
  owner: string,
  arrangements: readonly ArrangeOperation[],
  savedMeal: string,
  displayedMeal: string,
) {
  if (!arrangements.length) {
    if ((await readMealPresence(sql, owner, savedMeal)) !== 'empty') return []
    await purgeMealPlaces(sql, owner, [savedMeal])
    return [savedMeal]
  }
  const { sources, saves, occupiedMeals, mealTargets } =
    await readMealMembership(sql, owner, arrangements, [
      savedMeal,
      displayedMeal,
    ])
  const empty = [...sources].filter(
    (id) => !occupiedMeals.has(mealTargets[id] ?? id),
  )
  if (empty.length) {
    await purgeMealPlaces(sql, owner, empty, assignedMeals(saves, arrangements))
  }
  return empty
}

/** Purges location content, keeping meal rows that still back a surviving original. */
async function purgeMealPlaces(
  sql: Sql,
  owner: string,
  mealIds: readonly string[],
  assignments: readonly string[] = [],
) {
  const choices = await sql.query<RecordPlaceDecision>(
    `with recursive choices as (
       select * from place_decisions where account_id=$1 and meal_id=any($2::uuid[])
       union
       select parent.* from place_decisions parent join choices c
         on parent.account_id=c.account_id and parent.decision_id=c.previous_id
     )
     select decision_id as id, meal_id as "mealId", origin, depth::float8,
       previous_id as "previousId", seq::float8, null as "localOrder" from choices`,
    [owner, mealIds],
  )
  const winners = mealIds.map((mealId) =>
    winningPlace({ mealId, decisions: choices }),
  )
  const decisions = await sql.query<{ shop_id: string | null }>(
    `delete from place_decisions where account_id=$1 and meal_id=any($2::uuid[])
     returning shop_id`,
    [owner, mealIds],
  )
  await pruneMealReferences(
    sql,
    owner,
    mealIds,
    decisions.flatMap(({ shop_id }) => (shop_id ? [shop_id] : [])),
    assignments,
  )
  await sql.query(
    `update record_changes set kind='purged', body=null, digest=null,
       recoverable_place_digest=case when kind='place' and op=any($3::uuid[]) then digest end
     where account_id=$1 and meal_id=any($2::uuid[])
       and (kind='place' or recoverable_place_digest is not null)`,
    [owner, mealIds, winners],
  )
}

/** Removes unreferenced meal rows and shop registrations after deleting decisions. */
export async function pruneMealReferences(
  sql: Sql,
  owner: string,
  mealIds: readonly string[],
  shopIds: readonly string[],
  assignments: readonly string[],
) {
  await sql.query(
    `delete from meals e where account_id=$1 and meal_id=any($2::uuid[])
     and not (meal_id=any($3::uuid[]))
     and not exists(select 1 from memberships m where m.account_id=e.account_id and m.meal_id=e.meal_id)
     and not exists(select 1 from place_decisions d where d.account_id=e.account_id and d.meal_id=e.meal_id)`,
    [owner, mealIds, assignments],
  )
  await sql.query(
    `delete from shops s where account_id=$1 and shop_id=any($2::uuid[])
     and not exists(select 1 from place_decisions d where d.account_id=s.account_id and d.shop_id=s.shop_id)`,
    [owner, shopIds],
  )
}
