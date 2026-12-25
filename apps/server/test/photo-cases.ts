import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { headers, recordLimits, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import type { Db } from '../src/deps.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

/** Exercises the photo protocol through the normal authenticated API. */
export async function photoCases(t: TestContext, db: Db) {
  const store = memoryPhotoStore()
  const { app, owner, post, head, a, b, clock } = await recordClient(db, {
    photos: store,
  })
  const { epoch } = await head()
  const bytes = Buffer.from([0, 1, 2, 3, 255])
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
      await expectProblem(
        await put(Buffer.alloc(bytes.length)),
        'content_mismatch',
      )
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
      const hash = createHash('sha256')
      for (let remaining = length; remaining > 0; remaining -= chunk.length)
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
          const next = chunk.subarray(0, Math.min(remaining, chunk.length))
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
