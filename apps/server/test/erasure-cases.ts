import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import type { TestContext } from 'node:test'
import {
  headers,
  recordsCommitResponse,
  routes,
  saveRecordBody,
} from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import photoWorker from '../src/photo-worker.ts'
import {
  type ErasureBucket,
  erasePhotos,
} from '../src/records/photo-erasure.ts'
import { photoKey } from '../src/records/photo-store.ts'
import { saveCapture } from '../src/records/record-data.ts'
import { capture, captureFixtureBytes, command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, fakeClock, send } from './support.ts'

export const minute = 60_000
const day = 24 * 60 * minute
const original = captureFixtureBytes
type Capture = ReturnType<typeof capture>

/** Sets up the public API and an independent eraser using the same fake R2 objects. */
export async function erasureFixture(db: Db, apiDb = db) {
  const storage = memoryPhotoStore()
  const client = await recordClient(apiDb, { photos: storage })
  const { owner, post, app, a } = client
  const clock = fakeClock()
  const { epoch } = await client.head()
  const removedAt = new Date(clock.now() - 29 * day)
  const deleted: string[] = []
  const bucket: ErasureBucket = {
    head: async (key) =>
      storage.objects.has(key)
        ? { size: storage.objects.get(key)?.length }
        : null,
    get: async (key) => {
      const bytes = storage.objects.get(key)
      if (!bytes) return null
      const body = new Response(Uint8Array.from(bytes)).body
      assert.ok(body)
      return { body, size: bytes.length }
    },
    delete: async (key) => {
      deleted.push(key)
      storage.objects.delete(key)
    },
  }

  /** Returns a capture and a canonical R2 key, optionally with a real materialized reference. */
  async function seed(
    state: string,
    options: {
      linked?: boolean
      hasBytes?: boolean
      expires?: Date
      retired?: Date
    } = {},
  ) {
    const value = capture(owner)
    const { itemId } = value.item
    const { photoId, mediaType, byteCount, sha256 } = value.photo
    const key = photoKey({ owner, photoId })
    await db.query(
      `insert into photo_objects(account_id,photo_id,item_id,save_id,object_key,
        sha256,byte_count,media_type,state,expires_at,retired_at)
        values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)`,
      [
        owner,
        photoId,
        itemId,
        value.saveId,
        key,
        sha256,
        byteCount,
        mediaType,
        state,
        options.expires ?? null,
        options.retired ?? (state === 'retired' ? removedAt : null),
      ],
    )
    if (options.linked)
      await db.transaction((sql) =>
        saveCapture(sql, saveRecordBody.parse(value)),
      )
    if (options.hasBytes !== false) storage.objects.set(key, original)
    return { value, key }
  }

  /** Reads lifecycle state independently of the public API. */
  async function state(value: Capture) {
    const [row] = await db.query<{ state: string }>(
      'select state from photo_objects where account_id=$1 and photo_id=$2',
      [owner, value.photo.photoId],
    )
    return row.state
  }

  /** Runs one scheduled sweep with the fixture clock and optional cloud fault. */
  function sweep(replacement = bucket) {
    return erasePhotos(db, replacement, clock)
  }

  /** Commits one capture or returns the normal API problem. */
  function commit(value: Capture) {
    return post(routes['records-commit'].path, {
      owner,
      epoch,
      operations: [command(value)],
    })
  }

  /** Renews the original reservation through the public API. */
  function prepare(value: Capture) {
    const { photoId, mediaType, byteCount, sha256 } = value.photo
    return post(routes['photos-prepare'].path, {
      owner,
      epoch,
      itemId: value.item.itemId,
      saveId: value.saveId,
      photoId,
      mediaType,
      byteCount,
      sha256,
    })
  }

  /** Transfers the fixture bytes under the original reservation. */
  function put(value: Capture, bytes = original, method = 'PUT') {
    return send(app, method, routes['photos-content'].path, {
      bearer: a.session.accessToken,
      raw: bytes,
      extraHeaders: {
        [headers.owner]: owner,
        [headers.epoch]: epoch,
        [headers.photoId]: value.photo.photoId,
        [headers.saveId]: value.saveId,
        'Content-Length': String(bytes.length),
        'Content-Type': value.photo.mediaType,
      },
    })
  }

  return {
    ...client,
    clock,
    seed,
    state,
    sweep,
    bucket,
    deleted,
    storage,
    commit,
    prepare,
    put,
  }
}

/** Verifies erasure behavior using the same protocol on PostgreSQL and PGlite. */
export async function erasureCases(t: TestContext, db: Db) {
  const {
    seed,
    state,
    clock,
    sweep,
    bucket,
    deleted,
    storage,
    commit,
    prepare,
    put,
    owner,
  } = await erasureFixture(db)
  await t.test(
    '29-day retention, references and the awaited erasing state',
    async () => {
      const boundary = clock.now() - 29 * day
      const tooYoung = await seed('retired', {
        retired: new Date(boundary + 1),
      })
      const due = await seed('retired')
      const shared = await seed('retired', { linked: true })
      const live = await seed('live', { linked: true })
      const noWork = await sweep()
      assert.equal(noWork.completed, 1)
      assert.equal(noWork.waiting, 1)
      assert.equal(await state(due.value), 'erasing')
      assert.equal(deleted.length, 0)
      assert.equal(await state(shared.value), 'retired')
      assert.equal(await state(tooYoung.value), 'retired')
      clock.advance(20 * minute)
      assert.equal((await sweep()).erased, 1)
      assert.equal(await state(due.value), 'erased')
      assert.equal(storage.objects.has(due.key), false)
      assert.equal(await state(live.value), 'live')
      assert.equal(storage.objects.has(shared.key), true)
      assert.equal(storage.objects.has(live.key), true)
      assert.ok(!deleted.includes(shared.key) && !deleted.includes(live.key))
      clock.advance(20 * minute)
      await sweep()
      assert.equal(await state(tooYoung.value), 'erased')
    },
  )

  await t.test(
    'the public API and the transfer Worker cannot delete or overwrite a photo',
    async () => {
      const saved = await seed('reserved', {
        expires: new Date(clock.now() + minute),
      })
      assert.equal((await put(saved.value, original, 'DELETE')).status, 404)
      assert.equal(
        (
          await put(
            saved.value,
            addPhotoFixtureSignature(Uint8Array.of(99, 20, 30)),
          )
        ).status,
        412,
      )
      assert.deepEqual(storage.objects.get(saved.key), original)
      const response = await photoWorker.fetch(
        new Request(
          `https://photos.invalid/${owner}/${saved.value.photo.photoId}`,
          {
            method: 'DELETE',
          },
        ),
        {
          PHOTOS: {
            get: async () => {
              throw new Error('unexpected read')
            },
            head: async () => {
              throw new Error('unexpected head')
            },
            put: async () => {
              throw new Error('unexpected write')
            },
          },
        },
      )
      assert.equal(response.status, 405)
      assert.equal((await commit(saved.value)).status, 200)
    },
  )

  await t.test(
    'resumes after failed deletion and after deletion without absence confirmation',
    async () => {
      const due = await seed('erasing', {
        expires: new Date(clock.now()),
        retired: new Date(clock.now() - 30 * day),
      })
      const blocked = await sweep({
        ...bucket,
        delete: async () => {
          throw new Error('private details')
        },
      })
      assert.equal(blocked.failedR2, 1)
      assert.equal(blocked.completed, 0)
      assert.equal(blocked.overdue, 1)
      assert.equal(await state(due.value), 'erasing')
      assert.equal(storage.objects.has(due.key), true)
      assert.equal((await sweep()).erased, 0)
      clock.advance(20 * minute)
      const uncertain = await sweep({
        ...bucket,
        head: async () => {
          throw new Error('private details')
        },
      })
      assert.equal(uncertain.failedR2, 1)
      assert.equal(storage.objects.has(due.key), false)
      assert.equal(await state(due.value), 'erasing')
      clock.advance(20 * minute)
      assert.equal((await sweep()).erased, 1)
      assert.equal(await state(due.value), 'erased')
      const empty = await sweep()
      assert.equal(empty.completed, 1)
      assert.equal(empty.erased, 0)
      assert.equal(empty.overdue, 0)
    },
  )

  await t.test(
    'a corrupt object is independently read and only proven bad bytes are deleted',
    async () => {
      const good = await seed('corrupt', { linked: true })
      const wrong = await seed('corrupt', { linked: true })
      const gone = await seed('corrupt', { linked: true, hasBytes: false })
      const unreadable = await seed('corrupt', { linked: true })
      const truncated = await seed('corrupt', { linked: true })
      await db.query(
        'update photo_objects set verified_at=$3 where account_id=$1 and photo_id=any($2::uuid[])',
        [
          owner,
          [wrong.value.photo.photoId, gone.value.photo.photoId],
          new Date(clock.now() - day),
        ],
      )
      storage.objects.set(wrong.key, Buffer.from([1, 2, 3]))
      const report = await sweep({
        ...bucket,
        get: async (key) => {
          if (key === truncated.key) {
            const body = new Response(Uint8Array.of(1, 2)).body
            assert.ok(body)
            return { size: 3, body }
          }
          if (key !== unreadable.key) return bucket.get(key)
          return {
            size: 3,
            body: new ReadableStream({
              start(controller) {
                controller.error(new Error('cut'))
              },
            }),
          }
        },
      })
      assert.equal(report.recovered, 1)
      assert.equal(report.missing, 2)
      assert.equal(report.missingObjects, 2)
      assert.equal(report.corruptObjects, 5)
      assert.equal(report.failedR2, 2)
      assert.equal(await state(good.value), 'live')
      assert.equal(await state(gone.value), 'missing')
      assert.equal(await state(wrong.value), 'missing')
      assert.equal(await state(unreadable.value), 'corrupt')
      assert.equal(await state(truncated.value), 'corrupt')
      assert.equal(storage.objects.has(truncated.key), true)
      assert.ok(
        deleted.includes(wrong.key) &&
          !deleted.includes(good.key) &&
          !deleted.includes(unreadable.key),
      )
      assert.equal((await prepare(wrong.value)).status, 200)
      assert.equal((await put(wrong.value)).status, 201)
    },
  )

  await t.test(
    'only an erased reservation can be reused with its original metadata',
    async () => {
      const expired = await seed('reserved', { expires: new Date(clock.now()) })
      const permanent = await seed('retired', {
        retired: new Date(clock.now() - 29 * day),
      })
      await sweep()
      await expectProblem(await prepare(expired.value), 'busy')
      clock.advance(20 * minute - 1)
      assert.equal((await sweep()).erased, 0)
      assert.equal(await state(expired.value), 'erasing')
      clock.advance(1)
      await sweep()
      assert.equal(await state(expired.value), 'erased')
      const retry = await commit(expired.value)
      assert.equal(retry.status, 200)
      assert.equal(
        recordsCommitResponse.parse(await retry.json()).results[0].result,
        'needPhoto',
      )
      await expectProblem(
        await prepare({
          ...expired.value,
          photo: { ...expired.value.photo, sha256: '0'.repeat(64) },
        }),
        'content_mismatch',
      )
      assert.equal((await prepare(expired.value)).status, 200)
      assert.equal((await put(expired.value)).status, 201)
      const saved = await commit(expired.value)
      assert.equal(saved.status, 200)
      assert.equal(
        recordsCommitResponse.parse(await saved.json()).results[0].result,
        'committed',
      )
      await expectProblem(await commit(permanent.value), 'retired')
      await expectProblem(await prepare(permanent.value), 'retired')
    },
  )
  await t.test(
    'the sweep leases at most 100 at a time and leaves work for the next run at ten minutes',
    async () => {
      const start = clock.now()
      const ids = Array.from({ length: 101 }, id)
      await db.query(
        `insert into photo_objects(account_id,photo_id,item_id,object_key,state,expires_at)
      select $1::uuid,p,p,'photos/' || $1::uuid::text || '/' || p::text,'erasing',$3
      from unnest($2::uuid[]) as ids(p)`,
        [owner, ids, new Date(start)],
      )
      const unknown = photoKey({ owner, photoId: id() })
      storage.objects.set(unknown, original)
      const nearlyDue = await seed('retired', {
        retired: new Date(start - 30 * day + minute),
      })
      const report = await sweep({
        ...bucket,
        delete: async (key) => {
          await bucket.delete(key)
          clock.advance(10 * minute)
        },
      })
      assert.equal(report.interrupted, 1)
      assert.equal(report.completed, 0)
      assert.equal(report.dueWithin12h, 1)
      assert.equal(report.overdue, 0)
      assert.equal(storage.objects.has(nearlyDue.key), true)
      const [counts] = await db.query<{ leased: number; available: number }>(
        `select count(*) filter (where expires_at > $3)::int as leased,
        count(*) filter (where expires_at = $3)::int as available
        from photo_objects where account_id=$1 and photo_id=any($2::uuid[])`,
        [owner, ids, new Date(start)],
      )
      assert.deepEqual(counts, { leased: 98, available: 2 })
      assert.equal(storage.objects.has(unknown), true)
      assert.ok(!deleted.includes(unknown))
    },
  )
  await t.test('the earliest retired originals are deleted first', async () => {
    const newer = await seed('erasing', {
      expires: new Date(clock.now()),
      retired: new Date(clock.now() - 29 * day),
    })
    const older = await seed('erasing', {
      expires: new Date(clock.now()),
      retired: new Date(clock.now() - 30 * day),
    })
    const recentDeletes = deleted.length
    await sweep()
    assert.deepEqual(
      deleted
        .slice(recentDeletes)
        .filter((key) => key === older.key || key === newer.key),
      [older.key, newer.key],
    )
  })
  await t.test(
    'recovered bytes survive the reservation deadline without a commit',
    async () => {
      for (const retainsRow of [false, true]) {
        const fixture = await erasureFixture(db)
        const recovered = await fixture.seed('reserved', {
          expires: new Date(fixture.clock.now()),
        })
        if (retainsRow) {
          await db.query(
            await readFile(
              new URL(
                '../../../infra/db/restore-photo-reservations.sql',
                import.meta.url,
              ),
              'utf8',
            ),
          )
        } else {
          await db.query(
            'delete from photo_objects where account_id=$1 and photo_id=$2',
            [fixture.owner, recovered.value.photo.photoId],
          )
        }
        const abandoned = capture(fixture.owner)
        assert.equal((await fixture.prepare(abandoned)).status, 200)
        assert.equal((await fixture.put(abandoned)).status, 201)
        const response = await fixture.prepare(recovered.value)
        assert.equal(response.status, 200)
        assert.equal((await response.json()).state, 'ready')
        fixture.clock.advance(day + minute)
        await fixture.sweep()
        fixture.clock.advance(20 * minute)
        await fixture.sweep()
        assert.deepEqual(fixture.storage.objects.get(recovered.key), original)
        assert.equal(await fixture.state(abandoned), 'erased')
        const reply = await fixture.commit(recovered.value)
        assert.equal(reply.status, 200)
        assert.equal(
          recordsCommitResponse.parse(await reply.json()).results[0].result,
          'committed',
        )
      }
    },
  )
}
