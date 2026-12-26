import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import {
  copy,
  legalDocuments,
  publishedLegalDocuments,
  publishedWelcomeBundles,
  welcomeConsentBundle,
} from './index.ts'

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

for (const [doc, { version, ordinal, body }] of publishedLegalDocuments) {
  test(`${doc} ${version}: text and order match the locked version`, () => {
    assert.deepEqual(
      lock.documents[doc]?.[version],
      { ordinal, sha256: sha256(body) },
      `${doc}: register changed text under a new version and ordinal in legal.lock.json`,
    )
  })
}

test('current documents have the newest ordinal, with no gaps in the archive', () => {
  for (const [doc, current] of Object.entries(legalDocuments)) {
    const versions = lock.documents[doc]
    assert.ok(versions)
    const published = publishedLegalDocuments
      .filter(([name]) => name === doc)
      .map(([, document]) => document.version)
    assert.deepEqual(published.sort(), Object.keys(versions).sort())
    const ordinals = Object.values(versions).map((value) => value.ordinal)
    assert.equal(new Set(ordinals).size, ordinals.length)
    assert.equal(current.ordinal, Math.max(...ordinals))
  }
})

test('welcome: both versions and purposes match the locked bundles', () => {
  assert.deepEqual(
    publishedWelcomeBundles.map(({ id }) => id).sort(),
    Object.keys(lock.bundles).sort(),
  )
  for (const bundle of publishedWelcomeBundles) {
    assert.equal(
      lock.bundles[bundle.id],
      sha256(bundle),
      'register changed consent under a new bundle ID in legal.lock.json',
    )
    assert.deepEqual(bundle.purposes, [
      'terms',
      'privacy',
      'photo_ai',
      'improve',
    ])
  }
})

test('draft-2 keeps the welcome wording and presents the new privacy sections in order', () => {
  assert.equal(welcomeConsentBundle.id, 'welcome-draft-2')
  assert.equal(legalDocuments.terms.ordinal, 2)
  assert.equal(legalDocuments.privacy.ordinal, 2)
  assert.equal(legalDocuments.welcome_consent.version, 'draft-1')
  const headings = Object.values(copy.legal.privacy.sections).map((section) =>
    'part' in section ? section.part : section.heading,
  )
  assert.deepEqual(headings, [
    'いま預かるもの',
    'アカウント',
    'ログインの記録',
    '同意の記録',
    '記録したもの',
    '記録から外したもの',
    '使い方の記録',
    'アプリが落ちたときの記録',
    'サーバーの記録',
    'これから預かるもの',
    '品の名前と好み',
    '預ける会社と、写し',
    'データを預ける会社',
    '写しの期間',
    '預かったものの使い道',
    '外部の AI に送るとき',
    '判定を良くするのに使うとき',
    'ほかへ渡すとき',
    '消すとき',
  ])
})
