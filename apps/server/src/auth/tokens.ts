import { uuidV7 } from '@honome/domain'
import type { Random } from '../deps.ts'

export const minute = 60_000
export const day = 24 * 60 * minute
export const attemptLifetime = 15 * minute

/** Encodes random bytes with the RFC 4648 URL-safe alphabet. */
export function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '')
}

/** Decodes an already validated base64url value. */
export function decodeBase64url(value: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(
    atob(value.replaceAll('-', '+').replaceAll('_', '/')),
    (code) => code.charCodeAt(0),
  )
}

/** Hashes secret bytes or UTF-8 text. */
export async function sha256(
  value: string | Uint8Array<ArrayBuffer>,
): Promise<Uint8Array<ArrayBuffer>> {
  const bytes =
    typeof value === 'string' ? new TextEncoder().encode(value) : value
  return new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))
}

/** Encodes a SHA-256 digest in lowercase hexadecimal. */
export async function sha256Hex(value: string): Promise<string> {
  return hex(await sha256(value))
}

/** Encodes bytes without relying on platform-specific Buffer APIs. */
export function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join(
    '',
  )
}

/** Compares fixed-length digests without branching on their contents. */
export function equalDigests(first: Uint8Array, second: Uint8Array): boolean {
  if (first.length !== 32 || second.length !== 32) return false
  let difference = 0
  for (let index = 0; index < 32; index++)
    difference |= first[index] ^ second[index]
  return difference === 0
}

/** Generates 32 bytes of entropy in the wire format. */
export function randomSecret(random: Random): string {
  return base64url(random.bytes(32))
}

/** Creates the shared UUID v7 representation. */
export function timeId(now: number, random: Random): string {
  return uuidV7(now, random.bytes(10))
}
