export interface PhotoChecksum {
  byteCount: number
  sha256: string
}

export interface PhotoTarget {
  owner: string
  photoId: string
}

// Private binding protocol for callers that give a full body read its own deadline.
export const deferPhotoBody = 'X-Defer-Photo-Body'
export const verifyPhotoBody = 'X-Verify-Body'
export const photoBodyRequired = 202
export const photoObjectLength = 'X-Object-Length'
export const photoObjectChecksum = 'X-Checksum-Sha256'

export type PhotoPreview =
  | { state: 'ready'; bytes: ArrayBuffer }
  | { state: 'missing' | 'corrupt' | 'unavailable' }

export interface PhotoStore {
  /** Checks stored bytes or trusted storage checksums without opening a DB lease. */
  inspect(
    target: PhotoTarget,
    reread?: boolean,
    beforeReread?: () => void,
  ): Promise<PhotoChecksum | null>
  /** Conditionally creates an immutable original after checking length and SHA-256. */
  put(
    target: PhotoTarget,
    body: ReadableStream<Uint8Array>,
    expected: PhotoChecksum,
  ): Promise<'created' | 'existing'>
  /** Opens an original without making its storage address public. */
  get(
    target: PhotoTarget,
  ): Promise<{ body: ReadableStream<Uint8Array>; byteCount: number } | null>
  /** Verifies one original and converts its bytes without storing another object. */
  preview?(
    target: PhotoTarget,
    expected: PhotoChecksum,
    signal?: AbortSignal,
  ): Promise<PhotoPreview>
}

/** Derives the only allowed object key for an authenticated photo target. */
export function photoKey({ owner, photoId }: PhotoTarget) {
  return `photos/${owner}/${photoId}`
}

/** Checks whether an observed object is the reserved original. */
export function matchesPhoto(expected: PhotoChecksum, actual: PhotoChecksum) {
  return (
    expected.byteCount === actual.byteCount && expected.sha256 === actual.sha256
  )
}
