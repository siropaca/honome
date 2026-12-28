import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { test } from 'node:test'
import { prepareDeadline, withPhotoPreviewDeadline } from '../src/deadline.ts'
import photoWorker from '../src/photo-worker.ts'
import { boundPhotoStore } from '../src/records/photo-binding.ts'

test('the preview deadline aborts an unfinished operation at 30 seconds', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  let expired = false
  const preview = withPhotoPreviewDeadline(
    new AbortController().signal,
    (signal) => {
      signal.addEventListener(
        'abort',
        () => {
          expired = true
        },
        { once: true },
      )
      return new Promise<never>(() => {})
    },
  )
  const rejected = assert.rejects(preview, { message: 'unavailable' })
  t.mock.timers.tick(29_999)
  assert.equal(expired, false)
  t.mock.timers.tick(1)
  assert.equal(expired, true)
  await rejected
})

test('prepare extends only for a reread and still honors disconnection', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const connection = new AbortController()
  const metadata = prepareDeadline(connection.signal, 0)
  const reread = prepareDeadline(connection.signal, 0)
  reread.extendForReread()
  t.mock.timers.tick(12_000)
  assert.equal(metadata.signal.aborted, true)
  assert.equal(reread.signal.aborted, false)
  metadata.extendForReread()
  assert.equal(metadata.signal.aborted, true)
  t.mock.timers.tick(211_000)
  assert.equal(reread.signal.aborted, false)
  t.mock.timers.tick(3_000)
  assert.equal(reread.signal.aborted, true)
  const disconnected = prepareDeadline(connection.signal, 0)
  disconnected.extendForReread()
  connection.abort()
  assert.equal(disconnected.signal.aborted, true)
  for (const track of [metadata, reread, disconnected]) track.close()
})

test('prepare extends before an R2 read only when full verification is needed', async () => {
  const bytes = new Uint8Array([1, 2, 3])
  const stored = createHash('sha256').update(bytes).digest()
  for (const mode of ['metadata', 'absentChecksum', 'forced'] as const) {
    const checksums =
      mode === 'absentChecksum'
        ? {}
        : { sha256: Uint8Array.from(stored).buffer }
    let extensions = 0
    let reads = 0
    const bucket = {
      head: async () => ({ size: bytes.length, checksums }),
      get: async () => {
        assert.equal(extensions, 1)
        reads++
        return {
          size: bytes.length,
          checksums,
          body: new ReadableStream<Uint8Array>({
            start(controller) {
              controller.enqueue(bytes)
              controller.close()
            },
          }),
        }
      },
      put: async () => null,
    }
    const store = boundPhotoStore(
      { fetch: (request) => photoWorker.fetch(request, { PHOTOS: bucket }) },
      () => undefined,
    )
    const result = await store.inspect(
      { owner: randomUUID(), photoId: '00000000-0000-7000-8000-000000000001' },
      mode === 'forced',
      () => {
        extensions++
      },
    )
    assert.deepEqual(result, {
      byteCount: bytes.length,
      sha256: stored.toString('hex'),
    })
    assert.equal(extensions, mode === 'metadata' ? 0 : 1)
    assert.equal(reads, extensions)
  }
})
