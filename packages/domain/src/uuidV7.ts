/**
 * Formats a UUID v7 (RFC 9562 §5.7) from a 48-bit Unix timestamp and 10 bytes supplied by the
 * caller. The version and variant overwrite six bits of the supplied bytes.
 * @param timestampMs - Milliseconds since the Unix epoch.
 * @param randomBytes - Ten integer bytes, each 0 through 255.
 * @returns The lowercase UUID.
 */
export function uuidV7(
  timestampMs: number,
  randomBytes: ArrayLike<number>,
): string {
  if (
    !Number.isInteger(timestampMs) ||
    timestampMs < 0 ||
    timestampMs >= 2 ** 48
  ) {
    throw new RangeError('UUID v7 timestamp must fit in 48 unsigned bits')
  }
  const bytes = Array.from(randomBytes)
  if (
    bytes.length !== 10 ||
    bytes.some((byte) => !Number.isInteger(byte) || byte < 0 || byte > 255)
  ) {
    throw new RangeError('UUID v7 needs ten random bytes')
  }
  const tail = bytes.map((byte, index) => {
    let value = byte
    if (index === 0) value = 0x70 | (byte & 0x0f)
    if (index === 2) value = 0x80 | (byte & 0x3f)
    return value.toString(16).padStart(2, '0')
  })
  const hex = timestampMs.toString(16).padStart(12, '0') + tail.join('')
  return [
    hex.slice(0, 8),
    hex.slice(8, 12),
    hex.slice(12, 16),
    hex.slice(16, 20),
    hex.slice(20),
  ].join('-')
}

/** Extracts the timestamp of a UUID v7, ignoring legacy identifiers. */
function uuidV7Timestamp(id: string): number | null {
  const match =
    /^([\da-f]{8})-([\da-f]{4})-7[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/iu.exec(
      id,
    )
  return match ? Number.parseInt(`${match[1]}${match[2]}`, 16) : null
}

/** Advances the UUID clock past items already at the same instant in the destination meal. */
export function addedItemIdTimestamp(input: {
  readonly nowMs: number
  readonly atMs: number
  readonly items: readonly { readonly itemId: string; readonly atMs: number }[]
}): number {
  let timestamp = input.nowMs
  for (const item of input.items) {
    if (item.atMs !== input.atMs) continue
    const previous = uuidV7Timestamp(item.itemId)
    if (previous !== null) timestamp = Math.max(timestamp, previous + 1)
  }
  return timestamp
}
