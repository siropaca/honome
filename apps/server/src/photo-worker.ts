import { photoTransferHeaders, recordLimits } from '@honome/api'
import { originalChecksum } from './records/photo-checksum.ts'
import {
  deferPhotoBody,
  photoBodyRequired,
  photoKey,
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

const uuid = photoTransferHeaders.shape
const checksumHeader = 'X-Checksum-Sha256'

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
    env: { PHOTOS: PhotoBucket },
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
          const sha = request.headers.get(checksumHeader) ?? ''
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
              'X-Object-Length': String(length),
              [checksumHeader]: digest,
              'Cache-Control': 'no-store',
            },
          })
        }
        case 'GET': {
          const obj = await env.PHOTOS.get(key)
          if (!obj) return new Response(null, { status: 404 })
          return new Response(obj.body, {
            headers: {
              'Content-Length': String(obj.size),
              'X-Object-Length': String(obj.size),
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
