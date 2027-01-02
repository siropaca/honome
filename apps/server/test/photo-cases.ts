import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { headers, recordLimits, routes, saveRecordBody } from '@honome/api'
import {
  assertReleasedResponse,
  checkReleasedContracts,
} from '@honome/api/released'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import { saveCapture } from '../src/records/record-data.ts'
import { capture } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

/** Exercises the photo protocol through the normal authenticated API. */
export async function photoCases(t: TestContext, db: Db) {
  const store = memoryPhotoStore()
  const { app, owner, post, head, a, b, clock } = await recordClient(db, {
    photos: store,
  })
  const { epoch } = await head()
  const bytes = addPhotoFixtureSignature(Uint8Array.of(0, 1, 2, 3, 255))
  const request = {
    owner,
    epoch,
    itemId: id(),
    photoId: id(),
    saveId: id(),
    sha256: createHash('sha256').update(bytes).digest('hex'),
    byteCount: bytes.length,
    mediaType: 'image/heic',
  }
  const transfer = {
    [headers.owner]: owner,
    [headers.epoch]: epoch,
    [headers.photoId]: request.photoId,
    [headers.saveId]: request.saveId,
    'Content-Length': String(bytes.length),
    'Content-Type': request.mediaType,
  }
  /** Uploads a stream with the reserved transfer headers. */
  function put(raw: BodyInit, extraHeaders = transfer, actor = a) {
    return send(app, 'PUT', routes['photos-content'].path, {
      raw,
      extraHeaders,
      bearer: actor.session.accessToken,
    })
  }
  /** Requests a reservation with the selected overrides. */
  function prepare(changes: Partial<typeof request> = {}) {
    return post(routes['photos-prepare'].path, { ...request, ...changes })
  }
  await t.test(
    'reservation, ownership, corruption and lost replies',
    async () => {
      const res = await prepare()
      assert.equal(res.status, 200, await res.clone().text())
      assert.equal(
        routes['photos-prepare'].response.parse(await res.json()).state,
        'upload',
      )
      await expectProblem(await put(bytes, transfer, b), 'owner_mismatch')
      await expectProblem(
        await put(bytes, { ...transfer, 'Content-Length': '6' }),
        'content_mismatch',
      )
      const wrongChecksum = Buffer.from(bytes)
      wrongChecksum[wrongChecksum.length - 1] ^= 1
      await expectProblem(await put(wrongChecksum), 'content_mismatch')
      const stream = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(bytes.subarray(0, 2))
          controller.error(new Error('test disconnect'))
        },
      })
      await expectProblem(await put(stream), 'unavailable')
      const responses = await Promise.all([put(bytes), put(bytes)])
      assert.deepEqual(
        responses.map((response) => response.status).sort(),
        [201, 412],
      )
      assert.equal(
        await responses.find((response) => response.status === 412)?.text(),
        '',
      )
      assert.equal(
        routes['photos-prepare'].response.parse(await (await prepare()).json())
          .state,
        'ready',
      )
      await expectProblem(
        await post(routes['photos-read'].path, {
          owner,
          epoch,
          photoId: request.photoId,
        }),
        'record_not_found',
      )
    },
  )
  await t.test(
    'accepts a JPEG original and refuses its bytes in a PNG reservation',
    async () => {
      const jpeg = addPhotoFixtureSignature(
        Uint8Array.of(0xe0, 0, 2, 0xff, 0xd9),
        'image/jpeg',
      )
      const data = {
        itemId: id(),
        saveId: id(),
        byteCount: jpeg.length,
        sha256: createHash('sha256').update(jpeg).digest('hex'),
      }
      for (const [mediaType, status] of [
        ['image/jpeg', 201],
        ['image/png', 422],
      ] as const) {
        const photoId = id()
        assert.equal(
          (await prepare({ ...data, photoId, mediaType })).status,
          200,
        )
        const response = await put(jpeg, {
          ...transfer,
          [headers.photoId]: photoId,
          [headers.saveId]: data.saveId,
          'Content-Type': mediaType,
          'Content-Length': String(jpeg.length),
        })
        assert.equal(response.status, status)
        if (status === 422) await expectProblem(response, 'content_mismatch')
        assert.deepEqual(
          await store.inspect({ owner, photoId }),
          status === 201
            ? { byteCount: data.byteCount, sha256: data.sha256 }
            : null,
        )
      }
    },
  )
  await t.test(
    'valid bounds, expiration and immutable reservations',
    async () => {
      await expectProblem(
        await prepare({ byteCount: recordLimits.photoBytes + 1 }),
        'payload_too_large',
      )
      assert.equal(
        (
          await prepare({
            itemId: id(),
            saveId: id(),
            photoId: id(),
            byteCount: recordLimits.photoBytes,
          })
        ).status,
        200,
      )
      await expectProblem(
        await put(bytes, {
          ...transfer,
          'Content-Length': String(recordLimits.photoBytes + 1),
        }),
        'payload_too_large',
      )
      await expectProblem(await prepare({ saveId: id() }), 'busy')
      await db.query(
        'update photo_objects set expires_at = $3 where account_id = $1 and photo_id = $2',
        [owner, request.photoId, new Date(clock.now() - 1)],
      )
      await expectProblem(await put(bytes), 'busy')
      store.objects.delete(`photos/${owner}/${request.photoId}`)
      const replacement = id()
      for (const different of [
        { itemId: id() },
        { sha256: '0'.repeat(64) },
        { byteCount: request.byteCount + 1 },
        { mediaType: 'image/jpeg' },
      ]) {
        await expectProblem(
          await prepare({ saveId: replacement, ...different }),
          'content_mismatch',
        )
      }
      const fresh = await prepare({ saveId: replacement })
      assert.equal(fresh.status, 200)
      await expectProblem(await put(bytes), 'request_mismatch')
    },
  )
  await t.test(
    'the maximum-length original is accepted without truncation',
    async () => {
      const length = recordLimits.photoBytes
      const chunk = new Uint8Array(1_000_000).fill(47)
      const first = addPhotoFixtureSignature(chunk).subarray(0, chunk.length)
      const hash = createHash('sha256')
      hash.update(first)
      for (
        let remaining = length - first.length;
        remaining > 0;
        remaining -= chunk.length
      )
        hash.update(chunk.subarray(0, Math.min(remaining, chunk.length)))
      const sha256 = hash.digest('hex')
      const photoId = id()
      const saveId = id()
      assert.equal(
        (
          await prepare({
            itemId: id(),
            photoId,
            saveId,
            byteCount: length,
            sha256,
          })
        ).status,
        200,
      )
      let remaining = length
      const body = new ReadableStream<Uint8Array>({
        pull(controller) {
          if (!remaining) return controller.close()
          const next =
            remaining === length
              ? first
              : chunk.subarray(0, Math.min(remaining, chunk.length))
          controller.enqueue(next)
          remaining -= next.length
        },
      })
      assert.equal(
        (
          await put(body, {
            ...transfer,
            [headers.photoId]: photoId,
            [headers.saveId]: saveId,
            'Content-Length': String(length),
          })
        ).status,
        201,
      )
      const object = store.objects.get(`photos/${owner}/${photoId}`)
      assert.equal(object?.length, length)
      assert.equal(
        createHash('sha256')
          .update(object ?? Buffer.alloc(0))
          .digest('hex'),
        sha256,
      )
      store.objects.delete(`photos/${owner}/${photoId}`)
    },
  )
}

/** Checks the first-arrival subset through the authenticated head route. */
export async function pendingPhotoCases(db: Db) {
  const { owner, head, post, b } = await recordClient(db)
  const empty = await head()
  assert.deepEqual(empty.pendingPhotoIds, [])
  const limit = recordLimits.photosPerHead
  const photos = Array.from({ length: limit + 1 }, id).sort()
  const [first, verified, corrupt, unlinked] = photos
  const next = photos.at(-1)
  assert.ok(first && verified && corrupt && unlinked && next)

  async function link(account: string, photoId: string) {
    const source = capture(account)
    const saved = saveRecordBody.parse({
      ...source,
      photo: { ...source.photo, photoId },
      link: { ...source.link, photoId },
    })
    await db.transaction((sql) => saveCapture(sql, saved))
  }
  for (const photoId of [first, verified, corrupt, next])
    await link(owner, photoId)
  await link(b.account.id, unlinked)

  await db.query(
    `insert into photo_objects(account_id, photo_id, item_id, object_key, state, verified_at)
     select $1, photo_id, coalesce(
       (select item_id from item_photos l where l.account_id=$1 and l.photo_id=pending.photo_id),
       gen_random_uuid()
     ), photo_id::text,
       case when photo_id=$3 then 'corrupt' else 'missing' end,
       case when photo_id=$4 then now() end
     from unnest($2::uuid[]) as pending(photo_id)`,
    [owner, photos, corrupt, verified],
  )
  const route = routes['records-head']
  const firstPage = await head()
  assert.deepEqual(firstPage.needPhotoIds, photos.slice(0, limit))
  assert.deepEqual(firstPage.pendingPhotoIds, [first])
  assert.equal(firstPage.more, true)
  const releases = checkReleasedContracts(831)
  assertReleasedResponse(releases, 'records-head', firstPage)
  const readAfter = async (afterPhotoId: string) => {
    const response = await post(route.path, {
      owner,
      epoch: empty.epoch,
      cursor: 0,
      anchor: null,
      afterPhotoId,
    })
    assert.equal(response.status, 200)
    return route.response.parse(await response.json())
  }
  const lastPage = await readAfter(
    firstPage.needPhotoIds.at(-1) ?? assert.fail('Expected a photo cursor'),
  )
  assert.deepEqual(lastPage.needPhotoIds, [next])
  assert.deepEqual(lastPage.pendingPhotoIds, [next])
  assert.equal(lastPage.more, false)
  assertReleasedResponse(releases, 'records-head', lastPage)
  const afterLast = await readAfter(next)
  assert.deepEqual(afterLast.needPhotoIds, [])
  assert.deepEqual(afterLast.pendingPhotoIds, [])
  assert.equal(afterLast.more, false)
}
