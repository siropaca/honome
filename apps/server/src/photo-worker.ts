import {
  headers,
  photoPreviewSize,
  photoTransferHeaders,
  recordLimits,
} from '@honome/api'
import { withinDeadline, withPhotoPreviewDeadline } from './deadline.ts'
import { originalChecksum } from './records/photo-checksum.ts'
import {
  deferPhotoBody,
  matchesPhoto,
  photoBodyRequired,
  photoKey,
  photoObjectChecksum,
  photoObjectLength,
  verifyPhotoBody,
} from './records/photo-store.ts'

interface ObjectHead {
  size: number
  checksums: { sha256?: ArrayBuffer }
}

interface PhotoBucket {
  /** Returns the metadata of a complete object, or null if it is absent. */
  head(key: string): Promise<ObjectHead | null>
  /** Opens a complete object for reading. */
  get(
    key: string,
  ): Promise<(ObjectHead & { body: ReadableStream<Uint8Array> }) | null>
  /** Writes once and requires a matching checksum. */
  put(
    key: string,
    body: ReadableStream<Uint8Array>,
    options: { onlyIf: Headers; sha256: string },
  ): Promise<ObjectHead | null>
}

declare const FixedLengthStream: new (
  length: number,
) => TransformStream<Uint8Array, Uint8Array>

interface ImagesBinding {
  input(body: ReadableStream<Uint8Array>): {
    transform(options: { width: number; height: number; fit: 'scale-down' }): {
      output(options: { format: 'image/jpeg'; quality: number }): Promise<{
        response(): Response
      }>
    }
  }
}

const uuid = photoTransferHeaders.shape
// https://developers.cloudflare.com/images/get-started/limits/#limits-for-the-images-binding
const maxPreviewInputBytes = 20_000_000

/** Converts only bytes from the R2 object verified against the reservation. */
async function createPreview(
  request: Request,
  bucket: PhotoBucket,
  key: string,
  images: ImagesBinding | undefined,
  signal: AbortSignal,
) {
  if (!images) return new Response(null, { status: 503 })
  const length = request.headers.get(photoObjectLength) ?? ''
  const sha256 = request.headers.get(photoObjectChecksum) ?? ''
  const expected = { byteCount: Number(length), sha256 }
  if (
    request.headers.get(headers.preview) !== String(photoPreviewSize) ||
    !/^[1-9][0-9]*$/.test(length) ||
    expected.byteCount > recordLimits.photoBytes ||
    !/^[a-f0-9]{64}$/.test(sha256)
  )
    return new Response(null, { status: 400 })
  const original = await bucket.get(key)
  if (!original) return new Response(null, { status: 404 })
  let body = original.body
  try {
    signal.throwIfAborted()
    if (original.size !== expected.byteCount)
      return new Response(null, { status: 409 })
    if (original.size > maxPreviewInputBytes)
      return new Response(null, { status: 422 })
    const checksum = original.checksums.sha256
    if (!checksum || Buffer.from(checksum).toString('hex') !== sha256) {
      // Legacy objects may lack R2 checksum metadata. Verify the same stream before converting.
      const [source, check] = body.tee()
      body = source
      const actual = await originalChecksum(
        { size: original.size, body: check },
        signal,
      )
      if (!matchesPhoto(expected, actual))
        return new Response(null, { status: 409 })
    }
    return await transformPreview(body, original.size, images, signal)
  } finally {
    void body.cancel().catch(() => undefined)
  }
}

/** Owns the R2 reader so a failed converter cannot hide a read error or hold the source open. */
async function transformPreview(
  body: ReadableStream<Uint8Array>,
  size: number,
  images: ImagesBinding,
  signal: AbortSignal,
) {
  const reader = body.getReader()
  let count = 0
  let complete = false
  let storageFailed = false
  let cancelled = false
  function cancelSource() {
    cancelled = true
    return reader.cancel()
  }
  const source = new ReadableStream<Uint8Array>(
    {
      async pull(controller) {
        try {
          const { done, value } = await reader.read()
          if (cancelled) return
          if (done) {
            if (count !== size) throw new Error('Incomplete original')
            complete = true
            controller.close()
          } else {
            count += value.byteLength
            if (count > size) throw new Error('Invalid original length')
            controller.enqueue(value)
          }
        } catch (error) {
          if (cancelled) return
          storageFailed = true
          controller.error(error)
        }
      },
      cancel: cancelSource,
    },
    { highWaterMark: 0 },
  )
  try {
    const response = await withinDeadline(signal, async () => {
      const transformed = await images
        .input(source)
        .transform({
          width: photoPreviewSize,
          height: photoPreviewSize,
          fit: 'scale-down',
        })
        .output({ format: 'image/jpeg', quality: 82 })
      const result = transformed.response()
      if (signal.aborted) void result.body?.cancel().catch(() => undefined)
      return result
    })
    if (storageFailed) {
      void response.body?.cancel().catch(() => undefined)
      return new Response(null, { status: 503 })
    }
    if (!response.ok || response.headers.get('Content-Type') !== 'image/jpeg') {
      void response.body?.cancel().catch(() => undefined)
      const bindingError = /^err=(\d{4})$/.exec(
        response.headers.get('cf-images-binding') ?? '',
      )
      if (bindingError) console.warn(Number(bindingError[1]))
      return new Response(null, { status: 422 })
    }
    const bytes = await withinDeadline(signal, () => response.arrayBuffer())
    if (!bytes.byteLength) return new Response(null, { status: 422 })
    if (!complete) return new Response(null, { status: 503 })
    return new Response(bytes, {
      headers: {
        [headers.preview]: String(photoPreviewSize),
        'Content-Type': 'image/jpeg',
        'Content-Length': String(bytes.byteLength),
        'Cache-Control': 'no-store',
      },
    })
  } catch (error) {
    if (storageFailed || signal.aborted)
      return new Response(null, { status: 503 })
    if (
      error instanceof Error &&
      'code' in error &&
      typeof error.code === 'number' &&
      Number.isInteger(error.code) &&
      error.code >= 1000 &&
      error.code <= 9999
    )
      console.warn(error.code)
    return new Response(null, { status: 422 })
  } finally {
    void cancelSource().catch(() => undefined)
    reader.releaseLock()
  }
}

/** Supplies a known length to R2 and preserves source cancellation. */
async function createOriginal(
  bucket: PhotoBucket,
  key: string,
  body: ReadableStream<Uint8Array>,
  length: number,
  sha256: string,
) {
  const fixed = new FixedLengthStream(length)
  const pipe = new AbortController()
  const forwarding = body.pipeTo(fixed.writable, { signal: pipe.signal })
  void forwarding.catch(() => undefined)
  try {
    const stored = await bucket.put(key, fixed.readable, {
      onlyIf: new Headers({ 'If-None-Match': '*' }),
      sha256,
    })
    if (stored) await forwarding
    return new Response(null, { status: stored ? 201 : 412 })
  } catch (error) {
    if (error instanceof Error && /checksum|digest|sha256/i.test(error.message))
      return new Response(null, { status: 422 })
    return new Response(null, { status: 503 })
  } finally {
    pipe.abort()
  }
}

export default {
  /** Accepts only service-bound operations on canonical photo keys. */
  async fetch(
    request: Request,
    env: { PHOTOS: PhotoBucket; IMAGES?: ImagesBinding },
  ): Promise<Response> {
    const [empty, owner, photoId, ...extra] = new URL(
      request.url,
    ).pathname.split('/')
    if (
      empty !== '' ||
      extra.length ||
      !uuid['X-HONOME-Owner'].safeParse(owner).success ||
      !uuid['X-HONOME-Photo-Id'].safeParse(photoId).success
    )
      return new Response(null, { status: 404 })
    const key = photoKey({ owner, photoId })
    try {
      switch (request.method) {
        case 'PUT': {
          const size = request.headers.get('Content-Length') ?? ''
          const length = Number(size)
          const sha = request.headers.get(photoObjectChecksum) ?? ''
          if (
            !request.body ||
            !/^[1-9][0-9]*$/.test(size) ||
            length > recordLimits.photoBytes ||
            !/^[a-f0-9]{64}$/.test(sha)
          )
            return new Response(null, { status: 422 })
          return await createOriginal(
            env.PHOTOS,
            key,
            request.body,
            length,
            sha,
          )
        }
        case 'HEAD': {
          const head = await env.PHOTOS.head(key)
          if (!head) return new Response(null, { status: 404 })
          let digest: string
          let length = head.size
          const verify = request.headers.get(verifyPhotoBody) === '1'
          if (head.checksums.sha256 && !verify) {
            digest = Buffer.from(head.checksums.sha256).toString('hex')
          } else {
            if (!verify && request.headers.get(deferPhotoBody) === '1')
              return new Response(null, { status: photoBodyRequired })
            const obj = await env.PHOTOS.get(key)
            if (!obj) return new Response(null, { status: 404 })
            const original = await originalChecksum(obj, request.signal)
            digest = original.sha256
            length = original.byteCount
          }
          return new Response(null, {
            headers: {
              'Content-Length': String(length),
              [photoObjectLength]: String(length),
              [photoObjectChecksum]: digest,
              'Cache-Control': 'no-store',
            },
          })
        }
        case 'GET': {
          if (request.headers.has(headers.preview))
            return await withPhotoPreviewDeadline(request.signal, (signal) =>
              createPreview(request, env.PHOTOS, key, env.IMAGES, signal),
            )
          const obj = await env.PHOTOS.get(key)
          if (!obj) return new Response(null, { status: 404 })
          return new Response(obj.body, {
            headers: {
              'Content-Length': String(obj.size),
              [photoObjectLength]: String(obj.size),
              'Cache-Control': 'no-store',
            },
          })
        }
        default:
          return new Response(null, { status: 405 })
      }
    } catch {
      return new Response(null, { status: 503 })
    }
  },
}
