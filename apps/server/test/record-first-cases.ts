import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { headers, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import { fail } from '../src/errors.ts'
import {
  type ErasureBucket,
  erasePhotos,
} from '../src/records/photo-erasure.ts'
import { photoObject } from '../src/records/photo-objects.ts'
import { type PhotoStore, photoKey } from '../src/records/photo-store.ts'
import {
  capture,
  captureFixtureBytes,
  command,
  editItem,
  place,
} from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

const bytes = captureFixtureBytes
type Capture = ReturnType<typeof capture>

async function fixture(db: Db) {
  const store = memoryPhotoStore()
  const hooks: Partial<PhotoStore> = {}
  const client = await recordClient(db, {
    photos: {
      ...store,
      inspect: (...args) =>
        hooks.inspect ? hooks.inspect(...args) : store.inspect(args[0]),
      put: (...args) => (hooks.put ? hooks.put(...args) : store.put(...args)),
      get: (target) => (hooks.get ? hooks.get(target) : store.get(target)),
      preview: (...args) =>
        hooks.preview
          ? hooks.preview(...args)
          : Promise.resolve({ state: 'unavailable' }),
    },
  })
  const { owner, post, app, a, head } = client
  const { epoch } = await head()
  function target(value: Capture) {
    return { owner, photoId: value.photo.photoId }
  }
  function commit(
    operations: ReturnType<typeof command>[],
    recordFirst?: boolean,
    build = recordFirst ? 964 : 963,
  ) {
    return send(app, 'POST', routes['records-commit'].path, {
      bearer: a.session.accessToken,
      build,
      body: { owner, epoch, operations, recordFirst },
    })
  }
  function prepare(value: Capture) {
    return post(routes['photos-prepare'].path, {
      ...target(value),
      epoch,
      itemId: value.item.itemId,
      saveId: value.saveId,
      sha256: value.photo.sha256,
      byteCount: value.photo.byteCount,
      mediaType: value.photo.mediaType,
    })
  }
  function put(value: Capture, original = bytes) {
    return send(app, 'PUT', routes['photos-content'].path, {
      bearer: a.session.accessToken,
      build: 963,
      raw: original,
      extraHeaders: {
        [headers.owner]: owner,
        [headers.epoch]: epoch,
        [headers.photoId]: value.photo.photoId,
        [headers.saveId]: value.saveId,
        'Content-Length': String(original.length),
        'Content-Type': value.photo.mediaType,
      },
    })
  }
  function remove(value: Capture) {
    const at = new Date(client.clock.now()).toISOString()
    return commit([
      command({
        ...target(value),
        op: id(),
        kind: 'remove',
        itemId: value.item.itemId,
        changedAt: at,
        removedAt: at,
      }),
    ])
  }
  return {
    ...client,
    epoch,
    store,
    hooks,
    commit,
    prepare,
    put,
    remove,
    target,
    row: (value: Capture) => photoObject(db, target(value)),
    key: (value: Capture) => photoKey(target(value)),
  }
}

async function committed(response: Response) {
  assert.equal(response.status, 200, await response.clone().text())
  return routes['records-commit'].response.parse(await response.json())
}

async function prepared(response: Response) {
  assert.equal(response.status, 200, await response.clone().text())
  return routes['photos-prepare'].response.parse(await response.json())
}

export async function recordFirstCases(t: TestContext, db: Db) {
  await t.test(
    'record first publishes a pair and retries without advancing its sequence',
    async () => {
      const f = await fixture(db)
      const saved = capture(f.owner, true)
      assert.ok(saved.pairedPlaceId)
      const decision = place(
        f.owner,
        saved.membership.mealId,
        saved.pairedPlaceId,
        saved.saveId,
      )
      const wire = command(saved, JSON.stringify(saved, null, 1))
      const operations = [wire, command(decision)]
      const lost = await f.commit(operations, true)
      assert.equal(lost.status, 200)
      await lost.body?.cancel()
      const first = await committed(await f.commit(operations, true))
      assert.equal(first.high, 2)
      assert.deepEqual(
        first.results.map(({ result }) => result),
        ['committed', 'committed'],
      )
      assert.equal(first.results[0]?.entry?.body, wire.body)
      assert.equal((await f.row(saved))?.state, 'missing')
      assert.equal((await f.row(saved))?.verifiedAt, null)
      assert.equal((await f.row(saved))?.expiresAt, null)
      assert.deepEqual((await f.head()).pendingPhotoIds, [saved.photo.photoId])
      assert.deepEqual(await committed(await f.commit(operations, true)), first)
      const changed = command(saved, JSON.stringify(saved))
      await expectProblem(await f.commit([changed], true), 'request_mismatch')
      const noImage = await committed(await f.commit([wire]))
      assert.equal(noImage.results[0]?.result, 'needPhoto')
      assert.equal(noImage.high, first.high)
      f.store.objects.set(f.key(saved), bytes)
      const verified = await committed(await f.commit([wire]))
      assert.deepEqual(verified.results, first.results.slice(0, 1))
      assert.equal(verified.high, first.high)
      const live = await f.row(saved)
      assert.equal(live?.state, 'live')
      assert.ok(live?.verifiedAt)
      f.hooks.inspect = async () => fail('unavailable')
      assert.deepEqual(await committed(await f.commit(operations, true)), first)
      f.hooks.inspect = async () => null
      assert.deepEqual(await committed(await f.commit(operations, true)), first)
      assert.deepEqual(await f.row(saved), live)
      assert.equal(
        (
          await committed(
            await f.commit([command(editItem(f.owner, saved.item.itemId))]),
          )
        ).high,
        3,
      )
    },
  )

  await t.test(
    'record first probes a restored original without a database row',
    async () => {
      const f = await fixture(db)
      for (const result of [
        'matching',
        'absent',
        'unavailable',
        'reread-matches',
        'different',
      ] as const) {
        const saved = capture(f.owner)
        const probeCalls: (boolean | undefined)[] = []
        const actual =
          result === 'different'
            ? addPhotoFixtureSignature(Uint8Array.of(11, 12, 13))
            : bytes
        if (result !== 'absent' && result !== 'unavailable')
          f.store.objects.set(f.key(saved), actual)
        f.hooks.inspect = async (target, reread) => {
          probeCalls.push(reread)
          if (result === 'unavailable') fail('unavailable')
          if (result === 'reread-matches' && !reread)
            return { byteCount: bytes.length, sha256: '0'.repeat(64) }
          return f.store.inspect(target)
        }
        const receipt = await committed(await f.commit([command(saved)], true))
        assert.equal(receipt.results[0]?.result, 'committed')
        const live = result === 'matching' || result === 'reread-matches'
        const photo = await f.row(saved)
        assert.equal(photo?.state, live ? 'live' : 'missing')
        assert.equal(Boolean(photo?.verifiedAt), live)
        assert.equal(photo?.expiresAt, null)
        assert.equal(photo?.linked, true)
        assert.deepEqual(
          probeCalls,
          (live && result === 'reread-matches') || result === 'different'
            ? [undefined, true]
            : [undefined],
        )
        if (result === 'different')
          assert.deepEqual(f.store.objects.get(f.key(saved)), actual)
      }
    },
  )

  await t.test(
    'record first takes over only matching reservations and discards a stale probe',
    async () => {
      const f = await fixture(db)
      for (const state of ['reserved', 'erased'] as const) {
        const saved = capture(f.owner)
        assert.equal((await prepared(await f.prepare(saved))).state, 'upload')
        await db.query(
          'update photo_objects set state=$3 where account_id=$1 and photo_id=$2',
          [f.owner, saved.photo.photoId, state],
        )
        assert.equal(
          (await committed(await f.commit([command(saved)], true))).results[0]
            ?.result,
          'committed',
        )
        assert.equal((await f.row(saved))?.state, 'missing')
        assert.equal((await f.row(saved))?.expiresAt, null)
      }
      const saved = capture(f.owner)
      const high = (await f.head()).high
      await f.prepare(saved)
      f.hooks.inspect = async () => {
        await db.query(
          'update photo_objects set expires_at=$3 where account_id=$1 and photo_id=$2',
          [f.owner, saved.photo.photoId, new Date(f.clock.now() + 90_000)],
        )
        return { byteCount: saved.photo.byteCount, sha256: saved.photo.sha256 }
      }
      await expectProblem(await f.commit([command(saved)], true), 'busy')
      assert.equal((await f.row(saved))?.state, 'reserved')
      assert.equal((await f.row(saved))?.verifiedAt, null)
      assert.equal((await f.head()).high, high)
    },
  )
  await t.test(
    'removal arriving during the first storage probe wins',
    async () => {
      const f = await fixture(db)
      const saved = capture(f.owner)
      f.hooks.inspect = async () => {
        const removed = await committed(await f.remove(saved))
        assert.equal(removed.results[0]?.result, 'committed')
        return { byteCount: saved.photo.byteCount, sha256: saved.photo.sha256 }
      }
      const result = await committed(await f.commit([command(saved)], true))
      assert.equal(result.results[0]?.result, 'removed')
      assert.equal(result.high, 1)
      assert.equal((await f.row(saved))?.state, 'retired')
      assert.equal((await f.row(saved))?.verifiedAt, null)
    },
  )
}

const day = 24 * 60 * 60 * 1000

function storageBucket(objects: Map<string, Buffer>): ErasureBucket {
  return {
    async get(key) {
      const original = objects.get(key)
      if (!original) return null
      const body = new Response(Uint8Array.from(original)).body
      assert.ok(body)
      return { size: original.length, body }
    },
    async head(key) {
      return objects.has(key) ? {} : null
    },
    async delete(key) {
      objects.delete(key)
    },
  }
}

export async function recordFirstTransferCases(t: TestContext, db: Db) {
  await t.test(
    'pairing preserves both originals and only the removed item is retired and erased',
    async () => {
      const f = await fixture(db)
      const first = capture(f.owner)
      const second = capture(f.owner)
      second.membership.mealId = first.membership.mealId
      second.membership.action = 'add'
      for (const saved of [first, second]) {
        f.store.objects.set(f.key(saved), bytes)
        const reply = await committed(await f.commit([command(saved)], true))
        assert.equal(reply.results[0].result, 'committed')
        assert.equal((await f.row(saved))?.state, 'live')
      }
      const pair = command({
        owner: f.owner,
        op: id(),
        kind: 'arrange',
        action: 'pair',
        from: first.membership.mealId,
        itemId: first.item.itemId,
        items: [first.item.itemId, second.item.itemId],
        changedAt: '2026-12-31T10:00:00.001Z',
        nameOp: null,
        feelingOp: null,
      })
      const arranged = await committed(await f.commit([pair]))
      assert.equal(arranged.results[0].result, 'committed')
      for (const saved of [first, second]) {
        assert.equal((await f.row(saved))?.state, 'live')
        assert.equal(f.store.objects.has(f.key(saved)), true)
      }
      const removal = await committed(await f.remove(first))
      assert.equal(removal.results[0].result, 'committed')
      assert.equal((await f.row(first))?.state, 'retired')
      assert.equal((await f.row(second))?.state, 'live')
      const retried = await committed(await f.commit([pair]))
      assert.deepEqual(retried.results, arranged.results)
      const late = await committed(await f.commit([command(first)], true))
      assert.equal(late.results[0].result, 'removed')
      assert.deepEqual(late.results[0].entry, removal.results[0].entry)
      await expectProblem(await f.prepare(first), 'retired')

      for (const delay of [29 * day, 29 * day + 20 * 60_000]) {
        const report = await erasePhotos(db, storageBucket(f.store.objects), {
          now: () => f.clock.now() + delay,
        })
        assert.equal(report.failedDb, 0)
        assert.equal(report.failedR2, 0)
      }
      assert.equal((await f.row(first))?.state, 'erased')
      assert.equal(f.store.objects.has(f.key(first)), false)
      assert.equal(f.store.objects.has(f.key(second)), true)

      f.store.objects.delete(f.key(second))
      await expectProblem(
        await f.post(routes['photos-read'].path, {
          ...f.target(second),
          epoch: f.epoch,
        }),
        'photo_missing',
      )
      assert.equal((await f.row(second))?.state, 'missing')
      assert.equal((await prepared(await f.prepare(second))).state, 'upload')
      assert.equal((await f.put(second)).status, 201)
      const retry = await committed(await f.commit([command(second)], true))
      assert.equal(retry.results[0].result, 'committed')
      assert.equal((await f.row(second))?.state, 'live')
      assert.equal(f.store.objects.has(f.key(second)), true)
    },
  )

  await t.test(
    'first upload, an existing object, and the 963 transfer certify only what was verified',
    async () => {
      const f = await fixture(db)
      for (const mode of ['created', 'existing', 'legacy'] as const) {
        const saved = capture(f.owner)
        const wire = command(saved)
        const early =
          mode !== 'legacy'
            ? await committed(await f.commit([wire], true))
            : null
        if (early) assert.equal(early.results[0]?.result, 'committed')
        const p = await prepared(await f.prepare(saved))
        assert.equal(p.state, 'upload')
        assert.notEqual(p.verifiedLive, true)
        const before = await f.row(saved)
        assert.ok(before?.expiresAt)
        assert.equal(before.verifiedAt, null)
        if (mode === 'existing') {
          // Even a matching object cannot be certified by a 412.
          f.store.objects.set(f.key(saved), bytes)
          assert.equal(
            (await prepared(await f.prepare(saved))).verifiedLive,
            false,
          )
        }
        const put = await f.put(saved)
        assert.equal(put.status, mode === 'existing' ? 412 : 201)
        assert.equal(await put.text(), '')
        if (mode === 'created') {
          const after = await f.row(saved)
          assert.equal(after?.state, 'live')
          assert.ok(after.verifiedAt)
          assert.equal(after.expiresAt, null)
          assert.equal(
            (await prepared(await f.prepare(saved))).verifiedLive,
            true,
          )
        } else {
          assert.deepEqual(await f.row(saved), before)
        }
        const receipt = await committed(await f.commit([wire]))
        assert.equal(receipt.results[0]?.result, 'committed')
        if (early) assert.deepEqual(receipt, early)
        assert.ok((await f.row(saved))?.verifiedAt)
      }

      const saved = capture(f.owner)
      const wire = command(saved)
      const early = await committed(await f.commit([wire], true))
      await f.prepare(saved)
      await expectProblem(
        await f.put(saved, Buffer.alloc(bytes.length)),
        'content_mismatch',
      )
      f.store.objects.set(f.key(saved), Buffer.alloc(bytes.length))
      assert.equal((await f.put(saved)).status, 412)
      assert.equal((await f.row(saved))?.verifiedAt, null)
      await expectProblem(await f.commit([wire]), 'content_mismatch')
      assert.deepEqual(await committed(await f.commit([wire], true)), early)
      assert.deepEqual(
        f.store.objects.get(f.key(saved)),
        Buffer.alloc(bytes.length),
      )
      assert.equal((await f.row(saved))?.verifiedAt, null)
    },
  )

  await t.test(
    'initially missing originals cannot be read, even after a reservation expires',
    async () => {
      const f = await fixture(db)
      const saved = capture(f.owner)
      await committed(await f.commit([command(saved)], true))
      assert.equal((await f.row(saved))?.expiresAt, null)
      await f.prepare(saved)
      const before = await f.row(saved)
      assert.ok(before?.expiresAt)
      const failRead = async () =>
        assert.fail('Missing photos must not access storage')
      f.hooks.get = failRead
      f.hooks.preview = failRead
      f.hooks.inspect = failRead
      for (const size of [undefined, 512]) {
        await expectProblem(
          await f.post(routes['photos-read'].path, {
            ...f.target(saved),
            epoch: f.epoch,
            size,
          }),
          'photo_missing',
        )
        assert.deepEqual(await f.row(saved), before)
      }
      await db.query(
        'update photo_objects set expires_at=$3 where account_id=$1 and photo_id=$2',
        [f.owner, saved.photo.photoId, new Date(f.clock.now() - 1)],
      )
      const expired = await f.row(saved)
      await expectProblem(await f.put(saved), 'busy')
      assert.deepEqual(await f.row(saved), expired)
      f.hooks.inspect = undefined
      assert.equal((await prepared(await f.prepare(saved))).state, 'upload')
      const renewed = await f.row(saved)
      assert.ok(
        renewed?.expiresAt && renewed.expiresAt.getTime() > f.clock.now(),
      )
      assert.equal(renewed.verifiedAt, null)
    },
  )

  await t.test(
    'removal before, during, and after transfer wins and erases the originals',
    async () => {
      const f = await fixture(db)
      for (const when of ['before', 'during', 'after'] as const) {
        const saved = capture(f.owner)
        const wire = command(saved)
        let removing: Awaited<ReturnType<typeof committed>>
        if (when === 'before') {
          f.store.objects.set(f.key(saved), bytes)
          removing = await committed(await f.remove(saved))
          await expectProblem(await f.put(saved), 'retired')
        } else {
          await committed(await f.commit([wire], true))
          await f.prepare(saved)
          if (when === 'after') {
            assert.equal((await f.put(saved)).status, 201)
            assert.equal((await f.row(saved))?.state, 'live')
            removing = await committed(await f.remove(saved))
          } else {
            const stored = Promise.withResolvers<void>()
            const released = Promise.withResolvers<void>()
            f.hooks.put = async (...args) => {
              const result = await f.store.put(...args)
              stored.resolve()
              await released.promise
              return result
            }
            const putting = f.put(saved)
            try {
              await Promise.race([
                stored.promise,
                putting.then(() => assert.fail('PUT did not start')),
              ])
              removing = await committed(await f.remove(saved))
            } finally {
              released.resolve()
              f.hooks.put = undefined
            }
            await expectProblem(await putting, 'retired')
          }
        }
        assert.equal(removing.results[0]?.result, 'committed')
        for (const first of [true, undefined]) {
          const late = await committed(await f.commit([wire], first))
          assert.equal(late.results[0]?.result, 'removed')
          assert.deepEqual(late.results[0]?.entry, removing.results[0]?.entry)
          assert.equal(late.high, removing.high)
        }
        const retired = await f.row(saved)
        assert.equal(retired?.state, 'retired')
        assert.equal(retired.linked, false)
        assert.equal(retired.verifiedAt !== null, when === 'after')
        assert.equal(retired.retiredAt?.getTime(), f.clock.now())
        for (const delay of [29 * day, 29 * day + 20 * 60_000]) {
          const cleanup = await erasePhotos(
            db,
            storageBucket(f.store.objects),
            {
              now: () => f.clock.now() + delay,
            },
          )
          assert.equal(cleanup.failedDb, 0)
        }
        assert.equal((await f.row(saved))?.state, 'erased')
        assert.equal(f.store.objects.has(f.key(saved)), false)
      }
    },
  )

  await t.test(
    'erasure ignores first arrivals and verifies a recovered corrupt original',
    async () => {
      const f = await fixture(db)
      const bucket = storageBucket(f.store.objects)
      const before = await erasePhotos(db, bucket, f.clock)
      const pending = capture(f.owner)
      await committed(await f.commit([command(pending)], true))
      await f.prepare(pending)
      const saved = capture(f.owner)
      await committed(await f.commit([command(saved)], true))
      const wrong = capture(f.owner)
      await committed(await f.commit([command(wrong)], true))
      await db.query(
        "update photo_objects set state='corrupt' where account_id=$1 and photo_id=any($2::uuid[])",
        [f.owner, [saved.photo.photoId, wrong.photo.photoId]],
      )
      f.store.objects.set(f.key(saved), bytes)
      f.store.objects.set(f.key(wrong), Buffer.alloc(bytes.length))
      f.clock.advance(2 * day)
      const report = await erasePhotos(db, bucket, f.clock)
      assert.equal(report.failedDb, 0)
      assert.equal(report.missingObjects, before.missingObjects)
      assert.equal(report.recovered, 1)
      assert.equal(report.missing, 1)
      assert.equal((await f.row(pending))?.state, 'missing')
      assert.equal((await f.row(pending))?.verifiedAt, null)
      assert.equal((await f.row(wrong))?.state, 'missing')
      assert.equal((await f.row(wrong))?.verifiedAt, null)
      assert.equal((await f.row(saved))?.state, 'live')
      assert.equal((await f.row(saved))?.verifiedAt?.getTime(), f.clock.now())
    },
  )
}
