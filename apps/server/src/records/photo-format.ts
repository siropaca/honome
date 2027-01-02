import type { PhotoRecord } from '@honome/api'
import { withinDeadline } from '../deadline.ts'
import { ApiError, fail } from '../errors.ts'

const pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
const jpegSignature = [0xff, 0xd8, 0xff]
// https://www.iana.org/assignments/media-types/image/heic
const heicBrands = new Set(['heic', 'heix', 'heim', 'heis'])
const maxFormatProbeBytes = 4096

/** Identifies an ISO BMFF box or brand by its four ASCII bytes. */
function fourCC(bytes: Uint8Array, offset: number) {
  return String.fromCharCode(...bytes.subarray(offset, offset + 4))
}

/** Checks the signature and replays the original stream without buffering the photo. */
export async function checkPhotoFormat(
  body: ReadableStream<Uint8Array>,
  expected: Pick<PhotoRecord['photo'], 'mediaType' | 'byteCount'>,
  deadline?: AbortSignal,
): Promise<ReadableStream<Uint8Array>> {
  const reader = body.getReader()
  const prefix = new Uint8Array(maxFormatProbeBytes)
  const chunks: Uint8Array[] = []
  let copied = 0

  /** Reads enough prefix bytes while keeping the original chunks for replay. */
  async function readPrefix(length: number) {
    while (copied < length) {
      const { done, value } = await withinDeadline(deadline, () =>
        reader.read(),
      )
      if (done) return false
      if (!value.byteLength) continue
      chunks.push(value)
      const remaining = value.subarray(0, prefix.length - copied)
      prefix.set(remaining, copied)
      copied += remaining.length
    }
    return true
  }

  /** Checks HEIC brands rather than treating every HEIF container as HEIC. */
  async function isHeic() {
    const view = new DataView(prefix.buffer)
    const size = view.getUint32(0)
    const header = size === 1 ? 16 : 8
    if (!(await readPrefix(header + 8))) return false
    const boxLength = size === 1 ? Number(view.getBigUint64(8)) : size
    if (
      boxLength < header + 8 ||
      boxLength > expected.byteCount ||
      boxLength % 4 !== 0
    )
      return false
    const major = fourCC(prefix, header)
    if (heicBrands.has(major)) return true
    if (major === 'avif' || major === 'avis') return false
    const end = Math.min(boxLength, prefix.length)
    if (!(await readPrefix(end))) return false
    for (let offset = header + 8; offset < end; offset += 4) {
      if (heicBrands.has(fourCC(prefix, offset))) return true
    }
    return false
  }

  try {
    let actual: typeof expected.mediaType | undefined
    if (await readPrefix(jpegSignature.length)) {
      if (jpegSignature.every((byte, index) => prefix[index] === byte)) {
        actual = 'image/jpeg'
      } else if (await readPrefix(pngSignature.length)) {
        if (pngSignature.every((byte, index) => prefix[index] === byte))
          actual = 'image/png'
        else if (fourCC(prefix, 4) === 'ftyp' && (await isHeic()))
          actual = 'image/heic'
      }
    }
    if (actual !== expected.mediaType) fail('content_mismatch')
  } catch (error) {
    void reader.cancel().catch(() => undefined)
    reader.releaseLock()
    if (error instanceof ApiError) throw error
    fail('unavailable')
  }

  return new ReadableStream<Uint8Array>(
    {
      start(controller) {
        for (const chunk of chunks) controller.enqueue(chunk)
        chunks.length = 0
      },
      async pull(controller) {
        try {
          const { done, value } = await reader.read()
          if (done) {
            reader.releaseLock()
            controller.close()
          } else controller.enqueue(value)
        } catch (error) {
          reader.releaseLock()
          throw error
        }
      },
      cancel(reason) {
        const cancelled = reader.cancel(reason)
        reader.releaseLock()
        return cancelled
      },
    },
    { highWaterMark: 0 },
  )
}
