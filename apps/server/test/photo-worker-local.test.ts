import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { headers, photoPreviewSize } from '@honome/api'
import { unstable_startWorker } from 'wrangler'
import {
  photoObjectChecksum,
  photoObjectLength,
} from '../src/records/photo-store.ts'

test('workerd stores, verifies, serves and resizes a PNG through local bindings', {
  timeout: 30_000,
}, async () => {
  const worker = await unstable_startWorker({
    name: 'photo-worker-local-test',
    entrypoint: fileURLToPath(
      new URL('../src/photo-worker.ts', import.meta.url),
    ),
    compatibilityDate: '2026-12-22',
    compatibilityFlags: ['nodejs_compat'],
    envFiles: [],
    sendMetrics: false,
    bindings: {
      PHOTOS: { type: 'r2_bucket', bucket_name: 'local-photos' },
      IMAGES: { type: 'images' },
    },
    dev: {
      server: { hostname: '127.0.0.1', port: 0 },
      inspector: false,
      persist: false,
      remote: false,
      watch: false,
      logLevel: 'error',
    },
  })
  try {
    const path = `https://photos.internal/${randomUUID()}/00000000-0000-7000-8000-000000000001`
    const png = Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNQcGgAAAFkAOHHE8n2AAAAAElFTkSuQmCC',
      'base64',
    )
    const checksum = createHash('sha256').update(png).digest('hex')
    const stored = await worker.fetch(path, {
      method: 'PUT',
      body: png,
      headers: {
        'Content-Length': String(png.length),
        [photoObjectChecksum]: checksum,
      },
    })
    assert.equal(stored.status, 201)

    const verified = await worker.fetch(path, { method: 'HEAD' })
    assert.equal(verified.status, 200)
    assert.equal(verified.headers.get(photoObjectChecksum), checksum)
    assert.equal(verified.headers.get(photoObjectLength), String(png.length))

    const preview = await worker.fetch(path, {
      headers: {
        [headers.preview]: String(photoPreviewSize),
        [photoObjectLength]: String(png.length),
        [photoObjectChecksum]: checksum,
      },
    })
    assert.equal(preview.status, 200)
    assert.equal(preview.headers.get('Content-Type'), 'image/jpeg')
    assert.equal(preview.headers.get(headers.preview), String(photoPreviewSize))
    assert.deepEqual(
      Buffer.from(await preview.arrayBuffer()).subarray(0, 3),
      Buffer.from([255, 216, 255]),
    )

    const original = await worker.fetch(path)
    assert.equal(original.status, 200)
    assert.deepEqual(Buffer.from(await original.arrayBuffer()), png)
  } finally {
    await worker.dispose()
  }
})
