import { email } from '@honome/api'
import {
  createLocalJWKSet,
  decodeJwt,
  errors,
  importJWK,
  type JSONWebKeySet,
  type JWTVerifyGetKey,
  jwtVerify,
} from 'jose'
import * as z from 'zod'
import type { Clock, GoogleVerifier } from '../deps.ts'
import { ApiError, fail } from '../errors.ts'

const googleIssuers = ['https://accounts.google.com', 'accounts.google.com']
export const testIssuer = 'https://test.honome.invalid'
const googleKeys = 'https://www.googleapis.com/oauth2/v3/certs'
const keyFetchTimeout = 5_000

const claims = z.object({
  sub: z
    .string()
    .min(1)
    .max(255)
    .refine((value) => value.isWellFormed() && !value.includes('\0')),
  email,
  email_verified: z.boolean(),
  nonce: z.string().min(1),
  aud: z.string().min(1),
  azp: z.string().optional(),
  exp: z.number(),
  iat: z.number(),
})

const keySet = z.object({ keys: z.array(z.unknown()) })
const rsaKey = z.object({
  kty: z.literal('RSA'),
  kid: z.string().min(1),
  n: z.base64url().min(1),
  e: z.base64url().min(1),
  alg: z.literal('RS256').optional(),
  use: z.literal('sig').optional(),
  key_ops: z.tuple([z.literal('verify')]).optional(),
})

/** Filters unrelated or unusable keys before constructing the verifier. */
async function verificationKey(value: unknown) {
  const parsed = rsaKey.safeParse(value)
  if (!parsed.success) return undefined
  try {
    const key = await importJWK(parsed.data, 'RS256')
    if (
      key instanceof CryptoKey &&
      'modulusLength' in key.algorithm &&
      typeof key.algorithm.modulusLength === 'number' &&
      key.algorithm.modulusLength >= 2048
    ) {
      return parsed.data
    }
  } catch {
    // One malformed key does not make the other keys unusable.
  }
  return undefined
}

type KeyResolver = ReturnType<typeof createLocalJWKSet>
type VerifyOptions = {
  clock: Clock
  clientIds: readonly string[]
}
type GoogleOptions = VerifyOptions & { fetchKeys?: typeof fetch }
type TestOptions = VerifyOptions & { jwks: JSONWebKeySet }

/** Reads comma-separated environment values without supplying fallback client IDs. */
export function clientIdList(value: string | undefined): string[] {
  return (
    value
      ?.split(',')
      .map((id) => id.trim())
      .filter(Boolean) ?? []
  )
}

/** Builds the production verifier with a per-isolate cache of Google's public keys. */
export function googleVerifier(options: GoogleOptions): GoogleVerifier {
  const fetchKeys = options.fetchKeys ?? fetch
  let cached: { key: KeyResolver; expiresAt: number } | undefined
  let lastMissRefresh = -Infinity
  let keyRefreshUntil = -Infinity

  /** Loads a fresh JWKS without sharing a pending I/O promise across Worker requests. */
  async function load(): Promise<KeyResolver> {
    try {
      const response = await fetchKeys(googleKeys, {
        signal: AbortSignal.timeout(keyFetchTimeout),
        redirect: 'error',
      })
      if (!response.ok) fail('unavailable')
      const { keys } = keySet.parse(await response.json())
      const usable = (await Promise.all(keys.map(verificationKey))).filter(
        (key) => key !== undefined,
      )
      if (!usable.length) fail('unavailable')
      const maxAge = /(?:^|,)\s*max-age=(\d+)/i.exec(
        response.headers.get('Cache-Control') ?? '',
      )
      const ttl = maxAge ? Number(maxAge[1]) * 1000 : 300_000
      const key = createLocalJWKSet({ keys: usable })
      cached = { key, expiresAt: options.clock.now() + ttl }
      return key
    } catch {
      fail('unavailable')
    }
  }

  return verifier(options, googleIssuers, async (header, token) => {
    const now = options.clock.now()
    const existing = cached && cached.expiresAt > now ? cached.key : undefined
    const resolve = existing ?? (await load())
    try {
      return await resolve(header, token)
    } catch (error) {
      if (
        !(error instanceof errors.JWKSNoMatchingKey) ||
        !existing ||
        now < keyRefreshUntil ||
        now - lastMissRefresh < 30_000
      )
        throw error
      const refreshDeadline = now + keyFetchTimeout
      keyRefreshUntil = refreshDeadline
      try {
        const refreshed = await load()
        lastMissRefresh = options.clock.now()
        return refreshed(header, token)
      } finally {
        if (keyRefreshUntil === refreshDeadline) keyRefreshUntil = -Infinity
      }
    }
  })
}

/** Adds a separately signed issuer only when explicitly used by development wiring. */
export function developmentVerifier(
  google: GoogleVerifier,
  options: TestOptions,
): GoogleVerifier {
  const test = verifier(options, [testIssuer], createLocalJWKSet(options.jwks))
  return {
    verify: async (token) => {
      let issuer: string | undefined
      try {
        issuer = decodeJwt(token).iss
      } catch {
        fail('google_token_invalid')
      }
      return (issuer === testIssuer ? test : google).verify(token)
    },
  }
}

/** Restricts the signature algorithm and returns only the claims the server uses. */
function verifier(
  options: VerifyOptions,
  issuer: string[],
  resolve: JWTVerifyGetKey,
): GoogleVerifier {
  return {
    verify: async (token) => {
      try {
        // Reject invalid issuers and audiences before any remote key lookup.
        const decoded = decodeJwt(token)
        const unsigned = claims.parse(decoded)
        if (
          !issuer.includes(decoded.iss ?? '') ||
          !options.clientIds.includes(unsigned.aud)
        ) {
          fail('google_token_invalid')
        }
        const now = options.clock.now()
        const { payload } = await jwtVerify(token, resolve, {
          algorithms: ['RS256'],
          issuer,
          audience: [...options.clientIds],
          currentDate: new Date(now),
          clockTolerance: 60,
        })
        const verified = claims.parse(payload)
        const seconds = Math.floor(now / 1000)
        if (
          (verified.azp !== undefined && verified.azp !== verified.aud) ||
          verified.iat < seconds - 900 ||
          verified.iat > seconds + 60
        ) {
          fail('google_token_invalid')
        }
        if (!verified.email_verified) fail('email_not_verified')
        return {
          subject: verified.sub,
          email: verified.email,
          nonce: verified.nonce,
          clientId: verified.aud,
        }
      } catch (error) {
        if (error instanceof ApiError) throw error
        fail('google_token_invalid')
      }
    },
  }
}
