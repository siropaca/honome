import type { RecordBody } from '@honome/api'
import type { Sql } from '../deps.ts'
import { failRecordOperation } from '../errors.ts'
import { photoKey } from './photo-store.ts'

type Removal = Extract<RecordBody, { kind: 'remove' }>

/** Applies a removal and purges affected bodies while preserving sequence anchors. */
export async function removeCapture(sql: Sql, body: Removal, now: Date) {
  const { owner, itemId, photoId, op, removedAt } = body
  const [membership] = await sql.query<{ meal_id: string; save_id: string }>(
    'select meal_id, save_id from memberships where account_id=$1 and item_id=$2',
    [owner, itemId],
  )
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
  await sql.query(
    'delete from photos where account_id=$1 and photo_id=any($2::uuid[])',
    [owner, retiredIds],
  )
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

  const mealId = membership?.meal_id ?? null
  const decisions = await sql.query<{
    shop_id: string | null
    decision_id: string
  }>(
    `
    delete from place_decisions d where account_id=$1 and meal_id=$2
      and not exists(select 1 from memberships m where m.account_id=d.account_id and m.meal_id=d.meal_id)
    returning shop_id, decision_id`,
    [owner, mealId],
  )
  await sql.query(
    `delete from meals e where account_id=$1 and meal_id=$2
    and not exists(select 1 from memberships m where m.account_id=e.account_id and m.meal_id=e.meal_id)`,
    [owner, mealId],
  )
  await sql.query(
    `delete from shops s where account_id=$1 and shop_id=any($2::uuid[])
    and not exists(select 1 from place_decisions d where d.account_id=s.account_id and d.shop_id=s.shop_id)`,
    [owner, decisions.flatMap((row) => (row.shop_id ? [row.shop_id] : []))],
  )
  await sql.query(
    `update record_changes set kind='purged', body=null, digest=null
    where account_id=$1 and (
      (kind in ('save','locate','roll') and (item_id=$2 or save_id=$3))
      or (kind='edit' and item_id=$2)
      or (kind='roll' and photo_id=any($4::uuid[]))
      or (kind='place' and op=any($5::uuid[]))
    )`,
    [
      owner,
      itemId,
      membership?.save_id ?? null,
      retiredIds,
      decisions.map((row) => row.decision_id),
    ],
  )
  return { removedPhoto, mealId }
}
