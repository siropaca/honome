import { headers, photoPreviewSize } from '@honome/api'
import { fail } from '../errors.ts'
import {
  deferPhotoBody,
  type PhotoStore,
  type PhotoTarget,
  photoBodyRequired,
  photoObjectChecksum,
  photoObjectLength,
  verifyPhotoBody,
} from './photo-store.ts'

declare const FixedLengthStream: new (
  length: number,
) => TransformStream<Uint8Array, Uint8Array>

export interface PhotoBinding {
  /** Sends only canonical object requests over the private Service Binding. */
  fetch(request: Request): Promise<Response>
}

/** Adapts a Cloudflare service binding to the original storage port. */
export function boundPhotoStore(
  binding: PhotoBinding,
  signal: () => AbortSignal | undefined,
): PhotoStore {
  /** Forwards one private operation and maps its small status vocabulary. */
  async function send(
    target: PhotoTarget,
    init: RequestInit & { duplex?: 'half' },
    preview = false,
    deadline = signal(),
  ) {
    const response = await binding
      .fetch(
        new Request(
          `https://photos.internal/${target.owner}/${target.photoId}`,
          { ...init, signal: deadline },
        ),
      )
      .catch(() => fail('unavailable'))
    if (preview && (response.status === 422 || response.status === 409))
      return response
    if (response.status === 422) fail('content_mismatch')
    if (!response.ok && response.status !== 404 && response.status !== 412)
      fail('unavailable')
    return response
  }
  return {
    inspect: async (target, reread, beforeReread) => {
      let res: Response | undefined
      if (!reread) {
        res = await send(target, {
          method: 'HEAD',
          headers: beforeReread ? { [deferPhotoBody]: '1' } : {},
        })
      }
      if (!res || res.status === photoBodyRequired) {
        beforeReread?.()
        res = await send(target, {
          method: 'HEAD',
          headers: { [verifyPhotoBody]: '1' },
        })
      }
      if (res.status === 404) return null
      const byteCount = Number(res.headers.get(photoObjectLength) ?? NaN)
      const sha256 = res.headers.get(photoObjectChecksum) ?? ''
      if (
        !Number.isSafeInteger(byteCount) ||
        byteCount < 0 ||
        !/^[0-9a-f]{64}$/.test(sha256)
      )
        fail('unavailable')
      return { byteCount, sha256 }
    },
    put: async (target, body, expected) => {
      // A header alone does not fix the length of a Worker subrequest's body.
      const fixed = new FixedLengthStream(expected.byteCount)
      const stop = new AbortController()
      const deadline = signal()
      const pipe = body.pipeTo(fixed.writable, {
        signal: deadline
          ? AbortSignal.any([stop.signal, deadline])
          : stop.signal,
      })
      void pipe.catch(() => undefined)
      try {
        const res = await send(target, {
          method: 'PUT',
          duplex: 'half',
          body: fixed.readable,
          headers: {
            'Content-Length': String(expected.byteCount),
            [photoObjectChecksum]: expected.sha256,
          },
        })
        if (res.status === 201) {
          await pipe.catch(() => fail('unavailable'))
          return 'created'
        }
        if (res.status === 412) return 'existing'
        return fail('unavailable')
      } finally {
        stop.abort()
      }
    },
    get: async (target) => {
      const res = await send(target, { method: 'GET' })
      if (res.status === 404) return null
      if (!res.body) fail('unavailable')
      return {
        body: res.body,
        byteCount: Number(res.headers.get(photoObjectLength) ?? NaN),
      }
    },
    preview: async (target, expected, deadline) => {
      const res = await send(
        target,
        {
          method: 'GET',
          headers: {
            [headers.preview]: String(photoPreviewSize),
            [photoObjectLength]: String(expected.byteCount),
            [photoObjectChecksum]: expected.sha256,
          },
        },
        true,
        deadline,
      )
      if (res.status === 404) return { state: 'missing' }
      if (res.status === 409) return { state: 'corrupt' }
      if (res.status === 422) return { state: 'unavailable' }
      if (
        res.status !== 200 ||
        res.headers.get(headers.preview) !== String(photoPreviewSize) ||
        res.headers.get('Content-Type') !== 'image/jpeg'
      ) {
        void res.body?.cancel().catch(() => undefined)
        fail('unavailable')
      }
      const bytes = await res.arrayBuffer().catch(() => fail('unavailable'))
      if (
        !bytes.byteLength ||
        res.headers.get('Content-Length') !== String(bytes.byteLength)
      )
        fail('unavailable')
      return { state: 'ready', bytes }
    },
  }
}
