import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { legalDocuments, welcomeConsentBundle } from './index.ts'

interface LegalLock {
  readonly documents: Readonly<
    Record<
      string,
      Readonly<Record<string, { ordinal: number; sha256: string }>>
    >
  >
  readonly bundles: Readonly<Record<string, string>>
}

const lock = JSON.parse(
  readFileSync(new URL('../legal.lock.json', import.meta.url), 'utf8'),
) as LegalLock

/** Hashes the UTF-8 JSON of a document or bundle in its published order. */
function sha256(value: unknown): string {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex')
}

for (const [doc, { version, ordinal, body }] of Object.entries(
  legalDocuments,
)) {
  test(`${doc}: text and order match the locked version`, () => {
    const versions = lock.documents[doc]
    assert.ok(versions, `no locked versions for ${doc}`)
    assert.deepEqual(
      versions[version],
      { ordinal, sha256: sha256(body) },
      `${doc}: register changed text under a new version and ordinal in legal.lock.json`,
    )
    const ordinals = Object.values(versions).map((value) => value.ordinal)
    assert.equal(new Set(ordinals).size, ordinals.length)
    assert.equal(ordinal, Math.max(...ordinals))
  })
}

test('welcome: the document versions and purposes match the locked bundle', () => {
  assert.equal(
    lock.bundles[welcomeConsentBundle.id],
    sha256(welcomeConsentBundle),
    'register changed consent under a new bundle ID in legal.lock.json',
  )
  assert.deepEqual(welcomeConsentBundle.purposes, [
    'terms',
    'privacy',
    'photo_ai',
    'improve',
  ])
})
