import { createHash } from 'node:crypto'
import { withinDeadline } from '../deadline.ts'

export interface PhotoBytes {
  size: number
  body: ReadableStream<Uint8Array>
}

/** Computes the checksum only after reading a complete original. */
export async function originalChecksum(
  obj: PhotoBytes,
  deadline?: AbortSignal,
) {
  const hash = createHash('sha256')
  let length = 0
  const reader = obj.body.getReader()
  try {
    for (;;) {
      const { done, value } = await withinDeadline(deadline, () =>
        reader.read(),
      )
      if (done) break
      length += value.length
      if (length > obj.size) throw new Error('Invalid original length')
      hash.update(value)
    }
    if (length !== obj.size) throw new Error('Incomplete original')
    return { byteCount: length, sha256: hash.digest('hex') }
  } catch (error) {
    void reader.cancel().catch(() => undefined)
    throw error
  } finally {
    reader.releaseLock()
  }
}
