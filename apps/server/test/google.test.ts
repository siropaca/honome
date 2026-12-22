import assert from 'node:assert/strict'
import { test } from 'node:test'
import { generateKeyPair, SignJWT } from 'jose'
import { googleVerifier } from '../src/auth/google.ts'
import { ApiError } from '../src/errors.ts'
import { fakeClock, idToken, jwk, jwks, prodAudience } from './support.ts'

const issuer = 'https://accounts.google.com'
const signedClaims = { iss: issuer, aud: prodAudience, nonce: 'nonce' }

/** Prepares a Google verifier with fully local, signed JWTs. */
function setup(fetchKeys: typeof fetch = async () => Response.json(jwks)) {
  const clock = fakeClock()
  return {
    clock,
    verify: googleVerifier({ clock, clientIds: [prodAudience], fetchKeys })
      .verify,
  }
}

/** Asserts the public error classification from a verification failure. */
async function rejects(promise: Promise<unknown>, code: string) {
  await assert.rejects(
    promise,
    (error: unknown) => error instanceof ApiError && error.detail.code === code,
  )
}

test('Google verification returns verified claims only and accepts matching azp', async () => {
  const { clock, verify } = setup()
  const value = await verify(
    await idToken(clock, {
      ...signedClaims,
      name: 'Example Name',
      picture: 'https://example.com/image',
      azp: prodAudience,
    }),
  )
  assert.deepEqual(Object.keys(value).sort(), [
    'clientId',
    'email',
    'nonce',
    'subject',
  ])
  assert.equal(value.clientId, prodAudience)
  assert.equal(value.nonce, signedClaims.nonce)
})

test('Google verification checks expiration, iat, audience, azp, issuer and required fields', async () => {
  const { clock, verify } = setup()
  const now = Math.floor(clock.now() / 1000)
  for (const bad of [
    { exp: now - 61 },
    { exp: undefined },
    { iat: undefined },
    { iat: now + 61 },
    { iat: now - 901 },
    { iss: 'https://example.com' },
    { aud: [prodAudience, 'extra.example.com'] },
    { azp: 'other.example.com' },
    { aud: 'other.example.com' },
    { sub: '' },
    { nonce: undefined },
    { email: 'invalid' },
    { email_verified: 'true' },
  ])
    await rejects(
      verify(await idToken(clock, { ...signedClaims, ...bad })),
      'google_token_invalid',
    )
  await rejects(
    verify(await idToken(clock, { ...signedClaims, email_verified: false })),
    'email_not_verified',
  )
  for (const valid of [
    { exp: now - 59 },
    { iat: now + 60 },
    { iat: now - 900 },
  ]) {
    await verify(await idToken(clock, { ...signedClaims, ...valid }))
  }
})

test('alternate algorithms and incorrect signatures are rejected', async () => {
  const { clock, verify } = setup()
  const other = await generateKeyPair('RS256')
  const claims = {
    ...signedClaims,
    iat: Math.floor(clock.now() / 1000),
    exp: Math.floor(clock.now() / 1000) + 100,
    sub: 'google-subject',
    email: 'test@example.com',
    email_verified: true,
  }
  const replaced = await new SignJWT(claims)
    .setProtectedHeader({ alg: 'RS256', kid: jwk.kid })
    .sign(other.privateKey)
  const alternate = await new SignJWT(claims)
    .setProtectedHeader({ alg: 'HS256', kid: jwk.kid })
    .sign(crypto.getRandomValues(new Uint8Array(32)))
  for (const token of [replaced, alternate, 'not.a.jwt'])
    await rejects(verify(token), 'google_token_invalid')
})

test('Google key cache honors max-age and refreshes once on a new signing key', async () => {
  let fetches = 0
  const { clock, verify } = setup(async (url) => {
    assert.equal(String(url), 'https://www.googleapis.com/oauth2/v3/certs')
    fetches++
    const keys = fetches === 1 ? jwks : { keys: [{ ...jwk, kid: 'rotated' }] }
    return Response.json(keys, {
      headers: { 'Cache-Control': 'public, max-age=120' },
    })
  })
  const token = await idToken(clock, signedClaims)
  await verify(token)
  await verify(token)
  assert.equal(fetches, 1)
  const rotated = await idToken(clock, signedClaims, 'rotated')
  await verify(rotated)
  assert.equal(fetches, 2)
  await rejects(
    verify(await idToken(clock, signedClaims, 'absent')),
    'google_token_invalid',
  )
  assert.equal(fetches, 2)
  clock.advance(120_000)
  await verify(rotated)
  assert.equal(fetches, 3)
})

test('Google key retrieval errors are reported as unavailable', async () => {
  for (const fetchKeys of [
    async () => {
      throw new Error('remote failure')
    },
    async () => new Response(null, { status: 502 }),
    async () => Response.json({ keys: [] }),
  ]) {
    const { clock, verify } = setup(fetchKeys)
    await rejects(verify(await idToken(clock, signedClaims)), 'unavailable')
  }
})

test('a mixed key set keeps the keys usable for RS256 verification', async () => {
  const { clock, verify } = setup(async () =>
    Response.json({
      keys: [
        { kty: 'EC', kid: jwk.kid, crv: 'P-256', x: 'a', y: 'b' },
        { ...jwk, use: 'enc' },
        { ...jwk, key_ops: ['encrypt'] },
        { ...jwk, n: 'broken!' },
        jwk,
      ],
    }),
  )
  assert.equal(
    (await verify(await idToken(clock, signedClaims))).nonce,
    signedClaims.nonce,
  )
})

test('a failed unknown-key refresh does not suppress an immediate retry', async () => {
  let fetches = 0
  const { clock, verify } = setup(async () => {
    fetches++
    if (fetches === 2) return new Response(null, { status: 503 })
    return Response.json(
      fetches === 1 ? jwks : { keys: [{ ...jwk, kid: 'new-key' }] },
    )
  })
  await verify(await idToken(clock, signedClaims))
  const rotated = await idToken(clock, signedClaims, 'new-key')
  await rejects(verify(rotated), 'unavailable')
  await verify(rotated)
  assert.equal(fetches, 3)
})
