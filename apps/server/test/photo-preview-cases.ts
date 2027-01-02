import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { setImmediate as nextTurn } from 'node:timers/promises'
import { headers, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import photoWorker from '../src/photo-worker.ts'
import { boundPhotoStore } from '../src/records/photo-binding.ts'
import { capture, command, pickFromCapture } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

/** Exercises the authenticated API plus its private photo binding on either database. */
export async function photoPreviewCases(t: TestContext, db: Db) {
  const memory = memoryPhotoStore()
  const original = Uint8Array.from(
    addPhotoFixtureSignature(Uint8Array.of(1, 2, 3, 4, 5), 'image/png'),
  )
  const jpeg = Uint8Array.of(255, 216, 255, 217)
  let transformations = 0
  let oldObject = false
  let reportedSize: number | undefined
  let transform: (() => Promise<void>) | undefined
  let denyPreviews = false
  const charges: string[] = []
  const env = {
    PHOTOS: {
      head: async () => null,
      get: async (key: string) => {
        const bytes = memory.objects.get(key)
        if (!bytes) return null
        return {
          size: reportedSize ?? bytes.length,
          checksums: oldObject
            ? {}
            : {
                sha256: new Uint8Array(
                  createHash('sha256').update(bytes).digest(),
                ).buffer,
              },
          body: new Blob([new Uint8Array(bytes)]).stream(),
        }
      },
      put: async () => null,
    },
    IMAGES: {
      input: (body: ReadableStream<Uint8Array>) => ({
        transform: (options: unknown) => {
          assert.deepEqual(options, {
            width: 512,
            height: 512,
            fit: 'scale-down',
          })
          return {
            output: async (options: unknown) => {
              assert.deepEqual(options, { format: 'image/jpeg', quality: 82 })
              assert.deepEqual(
                new Uint8Array(await new Response(body).arrayBuffer()),
                original,
              )
              transformations++
              await transform?.()
              return {
                response: () =>
                  new Response(jpeg, {
                    headers: { 'Content-Type': 'image/jpeg' },
                  }),
              }
            },
          }
        },
      }),
    },
  }
  const bound = boundPhotoStore(
    { fetch: (request) => photoWorker.fetch(request, env) },
    () => undefined,
  )
  const photos = { ...memory, preview: bound.preview }
  const { a, b, app, owner, head, post, clock } = await recordClient(db, {
    photos,
    rateLimiter: {
      allow: async (bucket, key) => {
        charges.push(`${bucket}:${key}`)
        return bucket !== 'photoPreview' || !denyPreviews
      },
    },
  })
  const { epoch } = await head()
  const captured = capture(owner)
  const save = pickFromCapture(captured, {
    photoId: captured.photo.photoId,
    mediaType: 'image/png',
    sha256: createHash('sha256').update(original).digest('hex'),
    byteCount: original.length,
  })
  const saveId = save.photo.saveId
  const { photoId, mediaType } = save.photo
  const key = `photos/${owner}/${photoId}`
  const target = { owner, epoch, photoId }
  /** Reads the preview unless the request explicitly asks for the original. */
  function read(patch: Record<string, unknown> = {}, actor = a) {
    return post(
      routes['photos-read'].path,
      { ...target, size: 512, ...patch },
      actor,
    )
  }
  /** Requests a reservation for exactly the supplied bytes and declaration. */
  function prepare(transfer = target, declared: string = mediaType) {
    return post(routes['photos-prepare'].path, {
      ...transfer,
      itemId: save.item.itemId,
      saveId,
      sha256: save.photo.sha256,
      byteCount: original.length,
      mediaType: declared,
    })
  }
  /** Splits the signature across chunks to exercise streamed format detection. */
  function upload(transfer = target, declared: string = mediaType) {
    return send(app, 'PUT', routes['photos-content'].path, {
      bearer: a.session.accessToken,
      raw: new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(original.subarray(0, 2))
          controller.enqueue(original.subarray(2, 7))
          controller.enqueue(original.subarray(7))
          controller.close()
        },
      }),
      extraHeaders: {
        [headers.owner]: owner,
        [headers.epoch]: epoch,
        [headers.photoId]: transfer.photoId,
        [headers.saveId]: saveId,
        'Content-Type': declared,
        'Content-Length': String(original.length),
      },
    })
  }
  await t.test(
    'refuses PNG bytes declared and reserved as HEIC or JPEG',
    async () => {
      for (const declared of ['image/heic', 'image/jpeg']) {
        const other = { ...target, photoId: id() }
        assert.equal((await prepare(other, declared)).status, 200)
        await expectProblem(await upload(other, declared), 'content_mismatch')
        assert.equal(await memory.inspect(other), null)
      }
    },
  )
  assert.equal((await prepare()).status, 200)
  assert.equal((await upload()).status, 201)
  assert.equal((await upload()).status, 412)
  assert.equal(
    routes['photos-prepare'].response.parse(await (await prepare()).json())
      .state,
    'ready',
  )

  await t.test(
    'rejects invalid size, unlinked originals, other accounts and stale generations',
    async () => {
      for (const size of [null, '512', 256, 513])
        await expectProblem(await read({ size }), 'invalid_request')
      await expectProblem(await read(), 'record_not_found')
      await expectProblem(await read({}, b), 'owner_mismatch')
      await expectProblem(
        await read({ owner: b.account.id }, b),
        'record_not_found',
      )
      await expectProblem(
        await read({ epoch: crypto.randomUUID() }),
        'sync_reset',
      )
      assert.equal(transformations, 0)
    },
  )

  const saved = await post(routes['records-commit'].path, {
    owner,
    epoch,
    operations: [command(save)],
  })
  const receipt = routes['records-commit'].response.parse(await saved.json())
  assert.equal(receipt.results[0].result, 'committed')

  await t.test(
    'returns only the preview with its own length and keeps the original budget separate',
    async () => {
      for (const legacy of [false, true]) {
        oldObject = legacy
        const response = await read()
        assert.equal(response.status, 200)
        assert.equal(response.headers.get('Cache-Control'), 'no-store')
        assert.equal(response.headers.get('X-HONOME-Preview'), '512')
        assert.equal(response.headers.get('Content-Type'), 'image/jpeg')
        assert.equal(
          response.headers.get('Content-Length'),
          String(jpeg.length),
        )
        assert.equal(response.headers.get(headers.owner), owner)
        assert.equal(response.headers.get(headers.epoch), epoch)
        assert.equal(response.headers.get(headers.photoId), photoId)
        assert.equal(response.headers.get(headers.saveId), saveId)
        assert.deepEqual(new Uint8Array(await response.arrayBuffer()), jpeg)
      }
      oldObject = false
      assert.equal(transformations, 2)
      denyPreviews = true
      const limited = await read()
      assert.equal(limited.headers.get('Retry-After'), '60')
      await expectProblem(limited, 'rate_limited')
      const response = await read({ size: undefined })
      assert.equal(response.status, 200)
      assert.equal(response.headers.get('X-HONOME-Preview'), null)
      assert.equal(response.headers.get('Content-Type'), mediaType)
      assert.deepEqual(new Uint8Array(await response.arrayBuffer()), original)
      assert.deepEqual(charges.slice(-2), [
        `photoPreview:${owner}`,
        `photoTransfer:${owner}`,
      ])
      denyPreviews = false
    },
  )

  await t.test(
    'conversion failure leaves the verified original readable',
    async () => {
      transform = async () => {
        throw new Error('fixture conversion failure')
      }
      await expectProblem(await read(), 'preview_unavailable')
      assert.equal((await read({ size: undefined })).status, 200)
      transform = undefined
    },
  )

  await t.test(
    'local storage without an Images binding can still serve the original',
    async () => {
      photos.preview = undefined
      try {
        await expectProblem(await read(), 'unavailable')
        const response = await read({ size: undefined })
        assert.equal(response.status, 200)
        assert.deepEqual(new Uint8Array(await response.arrayBuffer()), original)
      } finally {
        photos.preview = bound.preview
      }
    },
  )

  await t.test(
    'checks the byte limit without rereading a legacy original',
    async () => {
      const expected = { sha256: save.photo.sha256, byteCount: 20_000_001 }
      reportedSize = expected.byteCount
      oldObject = true
      try {
        const count = transformations
        assert.deepEqual(await bound.preview?.(target, expected), {
          state: 'unavailable',
        })
        assert.equal(transformations, count)
      } finally {
        reportedSize = undefined
        oldObject = false
      }
    },
  )

  await t.test(
    'skips Images when a committed photo exceeds the pixel limits',
    async () => {
      const count = transformations
      try {
        for (const [width, height] of [
          [10_001, 10_000],
          [12_001, 1],
        ]) {
          await db.query(
            'update photos set pixel_w = $3, pixel_h = $4 where account_id = $1 and photo_id = $2',
            [owner, photoId, width, height],
          )
          await expectProblem(await read(), 'preview_unavailable')
          await expectProblem(await read(), 'preview_unavailable')
          const response = await read({ size: undefined })
          assert.equal(response.status, 200)
          assert.deepEqual(
            new Uint8Array(await response.arrayBuffer()),
            original,
          )
        }
        assert.equal(transformations, count)
      } finally {
        await db.query(
          'update photos set pixel_w = 1, pixel_h = 1 where account_id = $1 and photo_id = $2',
          [owner, photoId],
        )
      }
    },
  )

  await t.test(
    'current storage length, checksum and absence are checked before conversion',
    async () => {
      const count = transformations
      for (const [replacement, problem, state] of [
        [Buffer.from([1]), 'photo_corrupt', 'corrupt'],
        [Buffer.alloc(original.length), 'photo_corrupt', 'corrupt'],
        [null, 'photo_missing', 'missing'],
      ] as const) {
        if (replacement) memory.objects.set(key, replacement)
        else memory.objects.delete(key)
        await expectProblem(await read(), problem)
        const [row] = await db.query<{ state: string }>(
          'select state from photo_objects where account_id=$1 and photo_id=$2',
          [owner, photoId],
        )
        assert.equal(row.state, state)
        memory.objects.set(key, Buffer.from(original))
        await db.query(
          "update photo_objects set state='live' where account_id=$1 and photo_id=$2",
          [owner, photoId],
        )
      }
      assert.equal(transformations, count)
    },
  )

  await t.test(
    'rechecks the restore generation after the conversion',
    async () => {
      transform = async () => {
        await db.query('update restore_state set epoch=gen_random_uuid()')
      }
      try {
        await expectProblem(await read(), 'sync_reset')
      } finally {
        transform = undefined
        await db.query('update restore_state set epoch=$1', [epoch])
      }
    },
  )

  await t.test('rejects a session that expires while converting', async () => {
    const elapsed = 366 * 24 * 60 * 60 * 1000
    transform = async () => clock.advance(elapsed)
    try {
      await expectProblem(await read(), 'access_token_invalid')
    } finally {
      transform = undefined
      clock.advance(-elapsed)
    }
  })

  await t.test(
    'times out a preview that stays in conversion',
    { timeout: 10_000 },
    async () => {
      const entered = Promise.withResolvers<void>()
      const release = Promise.withResolvers<void>()
      transform = async () => {
        entered.resolve()
        await release.promise
      }
      const deadline = new AbortController()
      const pending = send(app, 'POST', routes['photos-read'].path, {
        bearer: a.session.accessToken,
        body: { ...target, size: 512 },
        metadata: { deadline: deadline.signal },
      })
      try {
        await entered.promise
        deadline.abort()
        const response = await Promise.race([pending, nextTurn()])
        assert.ok(response, 'The request must end before the converter returns')
        await expectProblem(response, 'unavailable')
      } finally {
        release.resolve()
        await pending
        transform = undefined
      }
    },
  )

  await t.test(
    'rechecks a removal that commits while the preview is being made',
    async () => {
      transform = async () => {
        const removed = await post(routes['records-commit'].path, {
          owner,
          epoch,
          operations: [
            command({
              owner,
              op: id(),
              kind: 'remove',
              changedAt: save.changedAt,
              itemId: save.item.itemId,
              removedAt: save.changedAt,
              photoId,
            }),
          ],
        })
        const result = routes['records-commit'].response.parse(
          await removed.json(),
        )
        assert.equal(result.results[0].result, 'committed')
      }
      await expectProblem(await read(), 'record_not_found')
      assert.ok(memory.objects.has(key))
    },
  )
}
