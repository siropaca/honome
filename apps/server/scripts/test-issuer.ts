import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { exportJWK, generateKeyPair, importJWK, type JWK, SignJWT } from 'jose'
import { testIssuer } from '../src/auth/google.ts'

const keyDirectory = new URL('../.wrangler/', import.meta.url)
const privateFile = new URL('local-test-issuer.json', keyDirectory)
export const localAudience = 'honome-local'

/** Reuses the ignored local key so another process can mint a test token. */
export async function localKey() {
  try {
    return await readLocalKey()
  } catch (error) {
    if (
      typeof error !== 'object' ||
      error === null ||
      !('code' in error) ||
      error.code !== 'ENOENT'
    )
      throw error
  }
  const pair = await generateKeyPair('RS256', { extractable: true })
  const kid = crypto.randomUUID()
  const verification = {
    ...(await exportJWK(pair.publicKey)),
    kid,
    alg: 'RS256',
  }
  const signing = { ...(await exportJWK(pair.privateKey)), kid, alg: 'RS256' }
  await mkdir(keyDirectory, { recursive: true, mode: 0o700 })
  try {
    await writeFile(privateFile, JSON.stringify({ signing, verification }), {
      mode: 0o600,
      flag: 'wx',
    })
  } catch (error) {
    if (
      typeof error !== 'object' ||
      error === null ||
      !('code' in error) ||
      error.code !== 'EEXIST'
    )
      throw error
  }
  return readLocalKey()
}

/** Loads the local development key without displaying it. */
async function readLocalKey(): Promise<{ signing: JWK; verification: JWK }> {
  return JSON.parse(await readFile(privateFile, 'utf8'))
}

/** Signs a fresh token for a single local attempt. */
export async function mintLocalToken(
  nonce: string,
  subject: string,
  email: string,
): Promise<string> {
  const { signing } = await localKey()
  const key = await importJWK(signing, 'RS256')
  return new SignJWT({ nonce, email, email_verified: true })
    .setProtectedHeader({ alg: 'RS256', kid: signing.kid })
    .setIssuer(testIssuer)
    .setAudience(localAudience)
    .setSubject(subject)
    .setIssuedAt()
    .setExpirationTime('15m')
    .sign(key)
}
