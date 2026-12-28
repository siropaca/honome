import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { test } from 'node:test'
import { headers } from '@honome/api'
import photoWorker from '../src/photo-worker.ts'
import {
  photoObjectChecksum,
  photoObjectLength,
} from '../src/records/photo-store.ts'
import { id } from './record-cases.ts'

const original = Uint8Array.of(1, 2, 3, 4, 5)
const digest = createHash('sha256').update(original).digest()

function fixture(
  body: ReadableStream<Uint8Array>,
  output?: (source: ReadableStream<Uint8Array>) => Promise<Response>,
) {
  const request = new Request(
    `https://photos.internal/${randomUUID()}/${id()}`,
    {
      headers: {
        [headers.preview]: '512',
        [photoObjectLength]: String(original.length),
        [photoObjectChecksum]: digest.toString('hex'),
      },
    },
  )
  return photoWorker.fetch(request, {
    PHOTOS: {
      head: async () => null,
      put: async () => null,
      get: async () => ({
        size: original.length,
        checksums: { sha256: Uint8Array.from(digest).buffer },
        body,
      }),
    },
    IMAGES: output && {
      input: (source) => ({
        transform: () => ({
          output: async () => {
            const response = await output(source)
            return { response: () => response }
          },
        }),
      }),
    },
  })
}

test('a missing Images binding responds with 503', async () => {
  assert.equal((await fixture(new Blob([original]).stream())).status, 503)
})

test('both a truncated R2 stream and a rejected R2 read respond with 503', async () => {
  for (const rejected of [false, true]) {
    let read = false
    const body = new ReadableStream<Uint8Array>({
      pull(controller) {
        if (!read) controller.enqueue(original.subarray(0, 2))
        else if (rejected) controller.error(new Error('fixture R2 disconnect'))
        else controller.close()
        read = true
      },
    })
    const result = await fixture(
      body,
      async (source) =>
        new Response(await new Response(source).arrayBuffer(), {
          headers: { 'Content-Type': 'image/jpeg' },
        }),
    )
    assert.equal(result.status, 503)
  }
})

test('an empty or non-JPEG transformation responds with 422', async () => {
  for (const [bytes, type] of [
    [null, 'image/jpeg'],
    [original, 'image/png'],
  ] as const) {
    const result = await fixture(
      new Blob([original]).stream(),
      async (source) => {
        await new Response(source).arrayBuffer()
        return new Response(bytes, { headers: { 'Content-Type': type } })
      },
    )
    assert.equal(result.status, 422)
  }
})

test('a rejected conversion cancels R2 even when Images holds a reader and logs only the number', async (t) => {
  const logged = t.mock.method(console, 'warn', () => {})
  const cancelled = Promise.withResolvers<void>()
  const body = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(original.subarray(0, 2))
    },
    cancel() {
      cancelled.resolve()
    },
  })
  const result = await fixture(body, async (source) => {
    await source.getReader().read()
    throw Object.assign(new Error('fixture private information'), {
      code: 9422,
    })
  })
  assert.equal(result.status, 422)
  assert.deepEqual(
    logged.mock.calls.map(({ arguments: args }) => args),
    [[9422]],
  )
  assert.equal(
    await Promise.race([
      cancelled.promise.then(() => true),
      new Promise((resolve) => setImmediate(() => resolve(false))),
    ]),
    true,
  )
})

test('an Images cancellation during an outstanding read is a conversion failure', async (t) => {
  const logged = t.mock.method(console, 'warn', () => {})
  const pulling = Promise.withResolvers<void>()
  const finish = Promise.withResolvers<void>()
  const body = new ReadableStream<Uint8Array>({
    pull() {
      pulling.resolve()
      return finish.promise
    },
    cancel() {
      finish.resolve()
    },
  })
  const result = await fixture(body, async (source) => {
    const reader = source.getReader()
    const read = reader.read()
    await pulling.promise
    await reader.cancel()
    await read
    throw Object.assign(new Error('fixture transformation failure'), {
      code: 9516,
    })
  })
  assert.equal(result.status, 422)
  assert.deepEqual(
    logged.mock.calls.map(({ arguments: args }) => args),
    [[9516]],
  )
})
