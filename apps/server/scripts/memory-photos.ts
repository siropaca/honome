import { createHash } from 'node:crypto'
import { fail } from '../src/errors.ts'
import {
  matchesPhoto,
  type PhotoStore,
  photoKey,
} from '../src/records/photo-store.ts'

/** Provides disposable local storage with atomic create-once semantics. */
export function memoryPhotoStore() {
  const objects = new Map<string, Buffer>()
  return {
    objects,
    inspect: async (target) => {
      const bytes = objects.get(photoKey(target))
      return bytes
        ? {
            byteCount: bytes.length,
            sha256: createHash('sha256').update(bytes).digest('hex'),
          }
        : null
    },
    put: async (target, body, expected) => {
      const key = photoKey(target)
      if (objects.has(key)) {
        void body.cancel().catch(() => undefined)
        return 'existing'
      }
      const reader = body.getReader()
      const chunks: Uint8Array[] = []
      let size = 0
      const hash = createHash('sha256')
      try {
        while (true) {
          const { done, value } = await reader
            .read()
            .catch(() => fail('unavailable'))
          if (done) break
          size += value.byteLength
          if (size > expected.byteCount) {
            void reader.cancel().catch(() => undefined)
            fail('content_mismatch')
          }
          hash.update(value)
          chunks.push(value)
        }
      } finally {
        reader.releaseLock()
      }
      if (
        !matchesPhoto(expected, { byteCount: size, sha256: hash.digest('hex') })
      )
        fail('content_mismatch')
      if (objects.has(key)) return 'existing'
      objects.set(key, Buffer.concat(chunks))
      return 'created'
    },
    get: async (target) => {
      const bytes = objects.get(photoKey(target))
      if (!bytes) return null
      const body = new Response(Uint8Array.from(bytes)).body
      if (!body) throw new Error('Missing test body')
      return { body, byteCount: bytes.length }
    },
  } satisfies PhotoStore & { objects: Map<string, Buffer> }
}
