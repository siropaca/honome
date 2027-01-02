import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { attachRecordBody, headers, photoRecord, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import {
  readMealArrangements,
  readMealMembership,
} from '../src/records/meal-membership.ts'
import { photoObject } from '../src/records/photo-objects.ts'
import { arrangeMove } from './arrange-cases.ts'
import {
  capture,
  captureFixtureBytes,
  command,
  editItem,
  place,
} from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'
import { writtenItem } from './written-item-cases.ts'

const commitRoute = routes['records-commit']
const originalBytes = captureFixtureBytes

/** Builds a photo captured independently of the written item it accompanies. */
export function attachment(
  owner: string,
  itemId: string,
  original = originalBytes,
) {
  const { op, photo, changedAt } = capture(owner)
  return attachRecordBody.parse({
    owner,
    op,
    itemId,
    changedAt,
    kind: 'attach',
    photo: {
      ...photo,
      saveId: op,
      sha256: createHash('sha256').update(original).digest('hex'),
      byteCount: original.length,
      clockSource: 'unknown',
      at: null,
      offsetMin: null,
      zone: null,
    },
    source: { installId: crypto.randomUUID(), localId: 'fixture/1' },
    photoLocation: {
      state: 'fixed',
      position: {
        lat: 1,
        lon: 2,
        source: 'photo',
        measuredAt: changedAt,
        accuracyM: null,
        reduced: false,
      },
      region: null,
      resolvedAt: changedAt,
    },
  })
}

/** Builds the same item-only removal sent by the previous iPhone version. */
export function removeWrittenItem(written: ReturnType<typeof writtenItem>) {
  return command({
    owner: written.owner,
    op: id(),
    kind: 'remove',
    itemId: written.item.itemId,
    photoId: null,
    changedAt: written.changedAt,
    removedAt: written.changedAt,
  })
}

/** Reads the stable order and operation identity of the item's photos. */
export function attachedLinks(db: Db, owner: string, itemId: string) {
  return db.query<{ photoId: string; saveId: string; ordinal: number }>(
    `select photo_id as "photoId", save_id as "saveId", ordinal::int from item_photos
      where account_id=$1 and item_id=$2 order by ordinal`,
    [owner, itemId],
  )
}

/** Checks that retirement keeps its erasure schedule and removes all photo metadata. */
export async function assertRetiredAttachments(
  db: Db,
  owner: string,
  photoIds: string[],
) {
  assert.deepEqual(
    await db.query(
      `select photo_id, state, retired_at is not null and expires_at is null as scheduled
        from photo_objects where account_id=$1 and photo_id=any($2::uuid[]) order by photo_id`,
      [owner, photoIds],
    ),
    [...photoIds].sort().map((photo_id) => ({
      photo_id,
      state: 'retired',
      scheduled: true,
    })),
  )
  for (const table of [
    'photos',
    'item_photos',
    'photo_sources',
    'photo_locations',
  ])
    assert.deepEqual(
      await db.query(
        `select 1 from ${table} where account_id=$1 and photo_id=any($2::uuid[])`,
        [owner, photoIds],
      ),
      [],
    )
}

/** Exercises record-first, verification, arrangement, and old-build removal over HTTP. */
export async function attachmentCases(t: TestContext, db: Db) {
  const { a, app, owner, head, post } = await recordClient(db, {
    photos: memoryPhotoStore(),
  })
  const { epoch } = await head()

  /** Sends a commit with the specified build and original-verification mode. */
  function submit(
    operations: ReturnType<typeof command>[],
    recordFirst = false,
    build?: number,
  ) {
    return send(app, 'POST', commitRoute.path, {
      bearer: a.session.accessToken,
      build,
      body: { owner, epoch, operations, recordFirst },
    })
  }

  /** Decodes a successful receipt from the shared contract. */
  async function accepted(response: Response) {
    assert.equal(response.status, 200, await response.clone().text())
    return commitRoute.response.parse(await response.json())
  }

  /** Requires the server to retain the supplied original operation. */
  async function commit(wire: ReturnType<typeof command>, recordFirst = false) {
    const [result] = (await accepted(await submit([wire], recordFirst))).results
    assert.equal(result.result, 'committed')
    assert.deepEqual(result.entry, { ...wire, seq: result.entry?.seq })
    return result.entry
  }

  /** Reserves the original under the attachment's operation ID. */
  function prepare(body: ReturnType<typeof attachment>, saveId = body.op) {
    const { itemId, photo } = photoRecord(body)
    return post(routes['photos-prepare'].path, {
      owner,
      epoch,
      itemId,
      saveId,
      photoId: photo.photoId,
      sha256: photo.sha256,
      byteCount: photo.byteCount,
      mediaType: photo.mediaType,
    })
  }

  /** Uploads the unchanged original associated with the fixture. */
  async function upload(
    body: ReturnType<typeof attachment>,
    original = originalBytes,
  ) {
    const { saveId, photo } = photoRecord(body)
    const reservation = await prepare(body)
    assert.equal(reservation.status, 200, await reservation.clone().text())
    assert.equal(
      routes['photos-prepare'].response.parse(await reservation.json()).state,
      'upload',
    )
    const response = await send(app, 'PUT', routes['photos-content'].path, {
      bearer: a.session.accessToken,
      raw: original,
      extraHeaders: {
        [headers.owner]: owner,
        [headers.epoch]: epoch,
        [headers.photoId]: photo.photoId,
        [headers.saveId]: saveId,
        'Content-Length': String(photo.byteCount),
        'Content-Type': photo.mediaType,
      },
    })
    assert.equal(response.status, 201, await response.text())
  }

  await t.test(
    'accepts only a standalone attachment with a live item and matching save ID',
    async () => {
      const written = writtenItem(owner, id())
      const body = attachment(owner, written.item.itemId)
      const wire = command(body)
      const before = await head()
      for (const recordFirst of [true, false])
        await expectProblem(
          await submit([wire], recordFirst),
          'record_not_found',
        )
      assert.deepEqual(await head(), before)
      assert.equal(
        await photoObject(db, { owner, photoId: body.photo.photoId }),
        undefined,
      )
      await commit(command(written))
      const choice = command(
        place(owner, written.membership.mealId, id(), body.op),
      )
      for (const operations of [
        [wire, choice],
        [choice, wire],
      ])
        await expectProblem(await submit(operations, true), 'invalid_request')
      await expectProblem(
        await submit(
          [command({ ...body, photo: { ...body.photo, saveId: written.op } })],
          true,
        ),
        'content_mismatch',
      )
      assert.equal((await prepare(body, written.op)).status, 200)
      await expectProblem(await submit([wire], true), 'busy')
      assert.deepEqual(await attachedLinks(db, owner, body.itemId), [])
    },
  )

  await t.test(
    'keeps both photos in receipt order and erases their metadata on a 1177 removal',
    async () => {
      const written = writtenItem(owner, id())
      const itemId = written.item.itemId
      const save = command(written)
      const edit = command({
        ...editItem(owner, itemId),
        memo: { value: 'Fixture memo' },
      })
      await commit(save)
      await commit(edit)
      // The order of client operation IDs differs from the order accepted by the server.
      const [
        { body: first, original: firstOriginal },
        { body: second, original: secondOriginal },
      ] = [originalBytes, addPhotoFixtureSignature(Uint8Array.of(31, 32, 33))]
        .map((original) => ({
          original,
          body: attachment(owner, itemId, original),
        }))
        .sort((a, b) => b.body.op.localeCompare(a.body.op))
      const firstWire = command(first, JSON.stringify(first, null, 2))
      const secondWire = command(second)
      const [waiting] = (await accepted(await submit([firstWire]))).results
      assert.equal(waiting.result, 'needPhoto')
      assert.equal(waiting.photoId, first.photo.photoId)

      const firstEntry = await commit(firstWire, true)
      assert.ok((await head()).pendingPhotoIds?.includes(first.photo.photoId))
      assert.deepEqual(await commit(firstWire, true), firstEntry)
      await expectProblem(
        await submit([command(first)], true),
        'request_mismatch',
      )
      await upload(first, firstOriginal)
      assert.deepEqual(await commit(firstWire), firstEntry)
      const [verified] = await db.query(
        'select state, verified_at from photo_objects where account_id=$1 and photo_id=$2',
        [owner, first.photo.photoId],
      )
      assert.equal(verified.state, 'live')
      assert.ok(verified.verified_at)
      const duplicateOp = id()
      const duplicate = command({
        ...first,
        op: duplicateOp,
        photo: { ...first.photo, saveId: duplicateOp },
      })
      for (const recordFirst of [true, false])
        await expectProblem(
          await submit([duplicate], recordFirst),
          'request_mismatch',
        )

      await upload(second, secondOriginal)
      const secondEntry = await commit(secondWire)
      assert.ok(secondEntry && firstEntry && secondEntry.seq > firstEntry.seq)
      assert.deepEqual(await attachedLinks(db, owner, itemId), [
        { photoId: first.photo.photoId, saveId: first.op, ordinal: 0 },
        { photoId: second.photo.photoId, saveId: second.op, ordinal: 1 },
      ])
      assert.deepEqual(
        await db.query(
          `select c.save_id,c.item_id,c.meal_id,c.photo_id,p.at,s.install_id,s.local_id,
        l.state,(l.position).lat,(l.position).lon,(l.position).source
        from record_changes c join photos p using(account_id,photo_id)
        join photo_sources s using(account_id,photo_id)
        join photo_locations l using(account_id,photo_id)
        where c.account_id=$1 and c.op=$2`,
          [owner, first.op],
        ),
        [
          {
            save_id: first.op,
            item_id: itemId,
            meal_id: null,
            photo_id: first.photo.photoId,
            at: null,
            install_id: first.source.installId,
            local_id: first.source.localId,
            state: 'fixed',
            lat: first.photoLocation.position?.lat,
            lon: first.photoLocation.position?.lon,
            source: 'photo',
          },
        ],
      )

      const remove = removeWrittenItem(written)
      const [removed] = (await accepted(await submit([remove], false, 1177)))
        .results
      assert.equal(removed.result, 'committed')
      assert.equal(removed.entry?.body, remove.body)
      const photoIds = [first.photo.photoId, second.photo.photoId]
      await assertRetiredAttachments(db, owner, photoIds)
      const purged = [save.op, edit.op, first.op, second.op]
      assert.deepEqual(
        await db.query(
          'select op,kind,body,digest from record_changes where account_id=$1 and op=any($2::uuid[]) order by seq',
          [owner, purged],
        ),
        purged.map((op) => ({ op, kind: 'purged', body: null, digest: null })),
      )
      for (const wire of [firstWire, secondWire]) {
        const [late] = (await accepted(await submit([wire], true))).results
        assert.equal(late.result, 'removed')
        assert.deepEqual(late.entry, removed.entry)
      }

      const survivor = writtenItem(owner, id())
      await commit(command(survivor))
      const reused = attachment(owner, survivor.item.itemId)
      reused.photo = { ...first.photo, saveId: reused.op }
      await expectProblem(await submit([command(reused)], true), 'retired')
    },
  )

  await t.test(
    'retires an uploaded reservation even if attach reaches the server after remove',
    async () => {
      const written = writtenItem(owner, id())
      const body = attachment(owner, written.item.itemId)
      await commit(command(written))
      await upload(body)
      const removal = await commit(removeWrittenItem(written))
      const before = await head()
      const rejected = await accepted(await submit([command(body)], true))
      assert.equal(rejected.high, before.high)
      assert.equal(rejected.results[0].result, 'removed')
      assert.deepEqual(rejected.results[0].entry, removal)
      await assertRetiredAttachments(db, owner, [body.photo.photoId])
      await expectProblem(await prepare(body), 'retired')
    },
  )

  await t.test(
    'keeps the photo with the original item across a move and pairing',
    async () => {
      const written = writtenItem(owner, id())
      const itemId = written.item.itemId
      const move = arrangeMove(owner, itemId, written.membership.mealId)
      const neighbor = writtenItem(owner, move.to)
      const body = attachment(owner, itemId)
      await commit(command(written))
      await commit(command(neighbor))
      await commit(command(move))
      const pair = {
        owner,
        op: id(),
        kind: 'arrange',
        action: 'pair',
        from: move.to,
        itemId,
        items: [itemId, neighbor.item.itemId],
        changedAt: '2026-12-31T10:00:00.002Z',
        nameOp: null,
        feelingOp: null,
      }
      await commit(command(pair))
      const queries = [
        'select to_jsonb(i) as value from items i where account_id=$1 and item_id=$2',
        'select to_jsonb(m) as value from memberships m where account_id=$1 and item_id=$2',
        'select to_jsonb(l) as value from item_locations l where account_id=$1 and item_id=$2',
      ]
      const before = await Promise.all(
        queries.map((sql) => db.query(sql, [owner, itemId])),
      )
      await commit(command(body), true)
      const after = await Promise.all(
        queries.map((sql) => db.query(sql, [owner, itemId])),
      )
      assert.deepEqual(after, before)
      const arrangements = await readMealArrangements(db, owner)
      assert.deepEqual(
        arrangements.map(({ op }) => op),
        [move.op, pair.op],
      )
      const { mealByItem } = await readMealMembership(db, owner, arrangements, [
        move.to,
      ])
      assert.equal(mealByItem.get(itemId), move.to)
      await commit(
        command({
          ...pair,
          action: 'apart',
          op: id(),
          changedAt: '2026-12-31T10:00:00.003Z',
        }),
      )
      await commit(removeWrittenItem(neighbor))
      assert.deepEqual(await attachedLinks(db, owner, itemId), [
        { photoId: body.photo.photoId, saveId: body.op, ordinal: 0 },
      ])
      await commit(removeWrittenItem(written))
      await assertRetiredAttachments(db, owner, [body.photo.photoId])
    },
  )
}
