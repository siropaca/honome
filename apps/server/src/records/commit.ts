import {
  isPhotoRecordKind,
  type PhotoRecord,
  photoRecord,
  photoRecordKinds,
  type RecordBody,
  type RecordEntry,
  type RecordOperationRequest,
  type recordCommitResult,
} from '@honome/api'
import type { infer as Infer } from 'zod'
import { sha256Hex, timeId } from '../auth/tokens.ts'
import { type Deps, type Sql, systemRandom } from '../deps.ts'
import { fail, failRecordOperation } from '../errors.ts'
import { readMealPresence } from './meal-membership.ts'
import { purgeMealMemos } from './meal-memos.ts'
import {
  type PhotoObject,
  photoObject,
  samePhotoObject,
} from './photo-objects.ts'
import { matchesPhoto, type PhotoChecksum, photoKey } from './photo-store.ts'
import {
  type Save,
  saveAttachment,
  saveCapture,
  saveItem,
  saveLocation,
  savePlace,
  saveRoll,
} from './record-data.ts'
import { removeCapture } from './remove.ts'
import { entryColumns, type RecordSnapshot } from './stream.ts'

export interface Command {
  wire: RecordOperationRequest
  body: Exclude<RecordBody, { kind: 'voidRemove' }>
}

type PhotoBody = Extract<
  Command['body'],
  { kind: (typeof photoRecordKinds)[number] }
>

type Receipt = Infer<typeof recordCommitResult>
type Probe = {
  row?: PhotoObject
  actual?: PhotoChecksum | null
  error?: unknown
}
type CommitOptions = {
  deferMealMemoPurge?: true
  deferMealCleanup?: boolean
  recordFirst?: boolean
  /** What to do with a place whose meal has no visible items. Omitted: refuse it. */
  emptyPlace?: 'keep' | 'purge' | undefined
}

/** Identifies an erased reservation that has never had a committed original. */
function isSweptReservation(row: PhotoObject) {
  return row.state === 'erased' && row.retiredAt === null
}

/** Identifies commands that carry an original photo. */
export function isPhotoCommand(body: Command['body']): body is PhotoBody {
  return isPhotoRecordKind(body.kind)
}

/** Inspects R2 without a DB lock, deferring failures until the operation actually needs bytes. */
export async function inspectOriginal(
  deps: Deps,
  body: PhotoBody,
  recordFirst = false,
): Promise<Probe> {
  const { itemId, saveId, photo } = photoRecord(body)
  const target = { owner: body.owner, photoId: photo.photoId }
  const row = await photoObject(deps.db, target)
  if (
    row
      ? row.itemId !== itemId ||
        row.saveId !== saveId ||
        (!['reserved', 'live', 'missing'].includes(row.state) &&
          !(recordFirst && isSweptReservation(row)))
      : !recordFirst
  )
    return { row }
  try {
    if (!deps.photos) fail('unavailable')
    if (!recordFirst) return { row, actual: await deps.photos.inspect(target) }
    let readBody = false
    let actual = await deps.photos.inspect(target, undefined, () => {
      readBody = true
    })
    if (actual && !readBody && !matchesPhoto(photo, actual))
      actual = await deps.photos.inspect(target, true)
    return { row, actual }
  } catch (error) {
    return { row, error }
  }
}

/** Applies the primary operation before its paired place while preserving request order in the reply. */
export async function commitCommands(
  sql: Sql,
  state: RecordSnapshot,
  requests: Command[],
  probe: Probe,
  now: Date,
  options?: CommitOptions,
) {
  const primary =
    requests.find((command) => command.body.kind !== 'place') ?? requests[0]
  const primaryKind = primary.body.kind
  const paired = requests.find((command) => command !== primary)
  const first = await apply(
    sql,
    state,
    primary,
    probe,
    now,
    paired?.body.kind === 'place' ? paired.body.decision.mealId : undefined,
    options,
  )
  if (!paired) {
    if (first.result === 'purged' && primary.body.kind === 'place')
      await restorePurgedPlace(
        sql,
        state,
        primary.body,
        primary.wire.digest,
        now,
      )
    return { ...state, results: [first] }
  }
  const second =
    first.result === 'alreadySaved' || first.result === 'needPhoto'
      ? { ...first, op: paired.wire.op }
      : await apply(sql, state, paired, probe, now, undefined, {
          emptyPlace:
            first.result !== 'committed'
              ? undefined
              : isPhotoCommand(primary.body) || primaryKind === 'write'
                ? 'keep'
                : primaryKind === 'locate'
                  ? 'purge'
                  : undefined,
        })
  return {
    ...state,
    results: requests[0] === primary ? [first, second] : [second, first],
  }
}

/** Restores the erased winner once, using the exact bytes supplied by a device. */
async function restorePurgedPlace(
  sql: Sql,
  state: RecordSnapshot,
  body: Extract<Command['body'], { kind: 'place' }>,
  digest: string,
  now: Date,
) {
  const { owner, op: erased } = body
  const meal = body.decision.mealId
  const [eligible] = await sql.query(
    `select 1 from record_changes c
      where c.account_id=$1 and c.op=$2 and c.meal_id=$3 and c.recoverable_place_digest=$4
        and not exists (select 1 from place_decisions p
          where p.account_id=c.account_id and p.meal_id=c.meal_id)`,
    [owner, erased, meal, digest],
  )
  if (!eligible || (await readMealPresence(sql, owner, meal)) === 'empty')
    return
  const op = timeId(now.getTime(), systemRandom)
  const recovered = {
    ...body,
    op,
    changedAt: now.toISOString(),
    saveId: null,
    decision: { ...body.decision, decisionId: op, saveId: null },
  }
  const raw = JSON.stringify(recovered)
  await apply(
    sql,
    state,
    {
      body: recovered,
      wire: { op, kind: 'place', body: raw, digest: await sha256Hex(raw) },
    },
    {},
    now,
  )
  await sql.query(
    'update record_changes set recoverable_place_digest=null where account_id=$1 and op=$2',
    [owner, erased],
  )
}

/** Uses stable entries for previously accepted and superseded commands. */
function receipt(
  wire: RecordOperationRequest,
  result: Receipt['result'],
  entry: RecordEntry | null = null,
  photoId: string | null = null,
): Receipt {
  return { op: wire.op, result, entry, photoId }
}

/** Resolves the item identity for item operations, including removed captures. */
async function relatedItem(sql: Sql, body: Command['body']) {
  if (isPhotoCommand(body)) return photoRecord(body).itemId
  switch (body.kind) {
    case 'place':
    case 'mealMemo':
    case 'arrange':
      return null
    case 'write':
      return body.item.itemId
    case 'locate':
    case 'remove':
    case 'edit':
      return body.itemId
    case 'roll': {
      const [row] = await sql.query<{ item_id: string | null }>(
        `select coalesce(
          (select item_id from record_changes where account_id=$1 and op=$2 and photo_id=$3 and kind=any($4::text[])),
          (select item_id from photo_objects where account_id=$1 and save_id=$2 and photo_id=$3),
          (select item_id from removed_items where account_id=$1 and photo_id=$3 order by item_id limit 1)
        ) as item_id`,
        [
          body.owner,
          body.saveId,
          body.photoId,
          [...photoRecordKinds, 'purged'],
        ],
      )
      return row.item_id
    }
  }
}

/** Resolves retries and removals before validating changes to the current materialized rows. */
async function apply(
  sql: Sql,
  state: RecordSnapshot,
  { wire, body }: Command,
  probe: Probe,
  now: Date,
  pairedMeal?: string,
  options?: CommitOptions,
): Promise<Receipt> {
  const { owner, op } = body
  const [previous] = await sql.query<RecordEntry & { item_id: string | null }>(
    `select ${entryColumns}, item_id from record_changes where account_id=$1 and op=$2`,
    [owner, op],
  )
  const itemId = await relatedItem(sql, body)
  if (body.kind === 'remove' && previous?.kind === 'voidRemove') {
    if (previous.item_id !== body.itemId)
      failRecordOperation('request_mismatch', op)
    const { item_id: _itemId, ...entry } = previous
    return receipt(wire, 'voidRemove', entry)
  }
  if (itemId) {
    const [tombstone] = await sql.query<RecordEntry>(
      `select c.seq::float8 as seq, c.op, c.kind,
      convert_from(c.body, 'UTF8') as body, c.digest
      from removed_items r join record_changes c on c.account_id=r.account_id and c.op=r.op
      where r.account_id=$1 and r.item_id=$2`,
      [owner, itemId],
    )
    if (tombstone && tombstone.op !== op)
      return receipt(wire, 'removed', tombstone)
  }
  if (previous) {
    const { item_id: previousItemId, ...entry } = previous
    // A purged row with an arrangement's op belongs to a different request.
    if (entry.kind === 'purged' && body.kind !== 'arrange')
      return receipt(wire, 'purged', entry)
    if (entry.body !== wire.body || entry.digest !== wire.digest)
      failRecordOperation(
        body.kind === 'write' &&
          entry.kind === 'write' &&
          itemId === previousItemId
          ? 'content_mismatch'
          : 'request_mismatch',
        op,
      )
    if (
      isPhotoCommand(body) &&
      !(await acceptPhoto(sql, body, probe, now, options?.recordFirst, true))
    )
      return receipt(wire, 'needPhoto', null, body.photo.photoId)
    return receipt(wire, 'committed', entry)
  }

  if (
    (body.kind === 'save' ||
      body.kind === 'pick' ||
      body.kind === 'write' ||
      body.kind === 'locate') &&
    body.pairedPlaceId &&
    !pairedMeal
  )
    failRecordOperation('content_mismatch', op)

  const seq = state.high + 1
  let mealId: string | null = null
  let photoId: string | null = null
  let emptyMeals: readonly string[] = []
  let purged = false
  switch (body.kind) {
    case 'save':
    case 'pick':
    case 'write': {
      mealId = body.membership.mealId
      const [existing] = await sql.query<{ save_id: string }>(
        'select save_id from items where account_id=$1 and item_id=$2',
        [owner, body.item.itemId],
      )
      if (existing) {
        if (body.kind === 'save')
          return alreadySaved(sql, wire, body, existing.save_id)
        failRecordOperation('content_mismatch', op)
      }
      if (body.kind === 'write') {
        await saveItem(sql, body)
        break
      }
      photoId = body.photo.photoId
      if (!(await acceptPhoto(sql, body, probe, now, options?.recordFirst)))
        return receipt(wire, 'needPhoto', null, photoId)
      await saveCapture(sql, body)
      break
    }
    case 'attach':
      await requireRecordedItem(sql, owner, body.itemId)
      photoId = body.photo.photoId
      if (!(await acceptPhoto(sql, body, probe, now, options?.recordFirst)))
        return receipt(wire, 'needPhoto', null, photoId)
      await saveAttachment(sql, body)
      break
    case 'locate': {
      const [membership] = await sql.query<{ meal_id: string }>(
        'select meal_id from memberships where account_id=$1 and item_id=$2 and save_id=$3',
        [owner, body.itemId, body.saveId],
      )
      if (!membership) fail('record_not_found')
      mealId = membership.meal_id
      if (pairedMeal && pairedMeal !== mealId)
        failRecordOperation('content_mismatch', op)
      await saveLocation(sql, body)
      break
    }
    case 'place': {
      mealId = body.decision.mealId
      const presence = await readMealPresence(sql, owner, mealId)
      if (presence === 'empty') {
        // Other devices hold a paired operation until this op arrives, even when the
        // place has nowhere to apply.
        if (options?.emptyPlace === 'purge') {
          purged = true
          break
        }
        // The recorded item has already moved away. Keep its place, as when the recording comes
        // first, so that the order of arrival does not change the result.
        if (options?.emptyPlace !== 'keep') return receipt(wire, 'emptyMeal')
      }
      // The place keeps its original meal ID, even if its live dishes are displayed elsewhere.
      if (presence === 'arranged')
        await sql.query(
          'insert into meals values ($1,$2) on conflict do nothing',
          [owner, mealId],
        )
      await savePlace(sql, body, seq)
      break
    }
    case 'roll': {
      photoId = body.photoId
      const [link] = await sql.query(
        'select 1 from item_photos where account_id=$1 and photo_id=$2 and save_id=$3 limit 1',
        [owner, photoId, body.saveId],
      )
      if (!link) fail('record_not_found')
      await saveRoll(sql, body)
      break
    }
    case 'remove': {
      const removed = await removeCapture(
        sql,
        body,
        now,
        options?.deferMealCleanup,
      )
      mealId = removed.mealId
      photoId = removed.removedPhoto
      emptyMeals = removed.emptyMeals
      break
    }
    case 'edit':
      await requireRecordedItem(sql, owner, body.itemId)
      break
    case 'mealMemo': {
      mealId = body.mealId
      if (
        body.memo.value !== null &&
        (await readMealPresence(sql, owner, mealId)) === 'empty'
      )
        return receipt(wire, 'emptyMeal')
      break
    }
    case 'arrange':
      // Retain the operation independently of the current membership and item lifetimes.
      break
  }
  await sql.query(
    `insert into record_changes(account_id, seq, op, kind, save_id,
    item_id, meal_id, photo_id, body, digest, committed_at)
    values($1,$2,$3,$4,$5,$6,$7,$8,convert_to($9,'UTF8'),$10,$11)`,
    [
      owner,
      seq,
      op,
      purged ? 'purged' : body.kind,
      isPhotoCommand(body)
        ? photoRecord(body).saveId
        : body.kind !== 'edit' &&
            body.kind !== 'mealMemo' &&
            body.kind !== 'arrange' &&
            'saveId' in body
          ? body.saveId
          : null,
      itemId,
      mealId,
      photoId,
      purged ? null : wire.body,
      purged ? null : wire.digest,
      now,
    ],
  )
  if (!options?.deferMealMemoPurge) {
    for (const empty of emptyMeals)
      await purgeMealMemos(sql, { owner, mealId: empty }, { knownEmpty: true })
    if (body.kind === 'mealMemo' && body.memo.value === null)
      await purgeMealMemos(sql, { owner, mealId: body.mealId })
  }
  await sql.query('update sync_heads set high=$2 where account_id=$1', [
    owner,
    seq,
  ])
  state.high = seq
  return receipt(wire, purged ? 'purged' : 'committed', {
    seq,
    op,
    kind: purged ? 'purged' : body.kind,
    body: purged ? null : wire.body,
    digest: purged ? null : wire.digest,
  })
}

/** Requires a live original item, regardless of its current displayed meal or pair. */
async function requireRecordedItem(sql: Sql, owner: string, itemId: string) {
  const [present] = await sql.query(
    `select 1 from items i join memberships m using(account_id,item_id,save_id)
    where i.account_id=$1 and i.item_id=$2`,
    [owner, itemId],
  )
  if (!present) fail('record_not_found')
}

/** Applies the original-verification mode consistently to new records and retries. */
async function acceptPhoto(
  sql: Sql,
  body: PhotoBody,
  probe: Probe,
  now: Date,
  recordFirst = false,
  accepted = false,
) {
  if (!recordFirst) return verifyCapture(sql, body, probe, now)
  await recordFirstPhoto(sql, body, probe, now, accepted)
  return true
}

/** Resolves competing camera saves of the same capture. */
async function alreadySaved(
  sql: Sql,
  wire: RecordOperationRequest,
  body: Save,
  saveId: string,
) {
  const [original] = await sql.query<RecordEntry>(
    `select c.seq::float8 as seq, c.op, c.kind,
    convert_from(c.body, 'UTF8') as body, c.digest from record_changes c
    join photos p on p.account_id=c.account_id and p.photo_id=c.photo_id
    where c.account_id=$1 and c.op=$2 and c.kind='save' and p.photo_id=$3
      and p.sha256=$4 and p.byte_count=$5 and p.media_type=$6`,
    [
      body.owner,
      saveId,
      body.photo.photoId,
      body.photo.sha256,
      body.photo.byteCount,
      body.photo.mediaType,
    ],
  )
  if (!original) failRecordOperation('content_mismatch', body.op)
  return receipt(wire, 'alreadySaved', original)
}

/** Records an unverified original, or certifies it using an unchanged storage probe. */
async function recordFirstPhoto(
  sql: Sql,
  body: PhotoBody,
  probe: Probe,
  now: Date,
  accepted = false,
) {
  const { owner } = body
  const record = photoRecord(body)
  const { op, saveId, itemId, photo } = record
  const { photoId, sha256, byteCount, mediaType } = photo
  const target = { owner, photoId }
  const row = await photoObject(sql, target, true)
  const verified = Boolean(probe.actual && matchesPhoto(photo, probe.actual))
  const currentProbe =
    samePhotoObject(probe.row, row) && probe.row?.linked === row?.linked
  if (
    accepted &&
    (!verified || row?.state !== 'missing' || !row.linked || !currentProbe)
  )
    return

  if (row) {
    checkCapturePhoto(row, record)
    if (row.saveId !== saveId) {
      if (row.state === 'reserved' && row.expiresAt && row.expiresAt > now)
        failRecordOperation('busy', op)
      failRecordOperation('request_mismatch', op)
    }
  }
  if (!currentProbe) failRecordOperation('busy', op)
  if (row?.state === 'live') return

  const state = verified ? 'live' : 'missing'
  const verifiedAt = verified ? now : null
  if (row) {
    await sql.query(
      `update photo_objects set state=$3, expires_at=null, verified_at=$4
       where account_id=$1 and photo_id=$2`,
      [owner, photoId, state, verifiedAt],
    )
  } else {
    await sql.query(
      `insert into photo_objects(account_id, photo_id, item_id, save_id, object_key,
         sha256, byte_count, media_type, state, verified_at)
       values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,
      [
        owner,
        photoId,
        itemId,
        saveId,
        photoKey(target),
        sha256,
        byteCount,
        mediaType,
        state,
        verifiedAt,
      ],
    )
  }
}

/** Checks both commit paths against the same immutable reserved metadata. */
function checkCapturePhoto(
  row: PhotoObject,
  { op, itemId, photo }: PhotoRecord,
) {
  if (
    row.state === 'retired' ||
    (row.state === 'erased' && !isSweptReservation(row))
  )
    failRecordOperation('retired', op)
  if (row.state === 'corrupt' || row.state === 'erasing')
    failRecordOperation('busy', op)
  if (
    row.itemId !== itemId ||
    row.sha256 !== photo.sha256 ||
    row.byteCount !== photo.byteCount ||
    row.mediaType !== photo.mediaType
  )
    failRecordOperation('content_mismatch', op)
}

/** Checks the reserved metadata under lock and publishes only a complete original. */
async function verifyCapture(
  sql: Sql,
  body: PhotoBody,
  probe: Probe,
  now: Date,
) {
  const record = photoRecord(body)
  const { op, saveId, photo } = record
  const target = { owner: body.owner, photoId: photo.photoId }
  const row = await photoObject(sql, target, true)
  if (!row) return false
  checkCapturePhoto(row, record)
  if (row.saveId !== saveId) {
    if (row.linked) failRecordOperation('request_mismatch', op)
    if (row.state === 'reserved' && row.expiresAt && row.expiresAt > now)
      failRecordOperation('busy', op)
    return false
  }
  if (
    row.state === 'erased' ||
    (row.state === 'reserved' && row.expiresAt && row.expiresAt <= now)
  )
    return false
  if (!samePhotoObject(probe.row, row)) {
    if (
      row.state === 'live' &&
      row.linked &&
      probe.actual &&
      matchesPhoto(photo, probe.actual)
    )
      return true
    failRecordOperation('busy', op)
  }
  if (probe.error) throw probe.error
  if (!probe.actual) {
    if (row.state === 'live')
      await sql.query(
        "update photo_objects set state='missing', expires_at=null where account_id=$1 and photo_id=$2",
        [target.owner, target.photoId],
      )
    return false
  }
  if (!matchesPhoto(photo, probe.actual))
    failRecordOperation('content_mismatch', op)
  if (row.state !== 'live')
    await sql.query(
      `update photo_objects
      set state='live', expires_at=null, verified_at=$3 where account_id=$1 and photo_id=$2`,
      [target.owner, target.photoId, now],
    )
  return true
}
