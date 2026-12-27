import assert from 'node:assert/strict'
import { test } from 'node:test'
import { copy, copyTable, developmentCopyTable } from './index.ts'

test('the flat table holds every word under its path', () => {
  assert.equal(copyTable['tabs.days'], copy.tabs.days)
  assert.equal(copyTable['strip.empty'], copy.strip.empty)
  assert.equal(copyTable.tagline, copy.tagline)
})

test('ids are dotted lower camel case, so each turns into one Swift name', () => {
  for (const id of [
    ...Object.keys(copyTable),
    ...Object.keys(developmentCopyTable),
  ]) {
    assert.match(id, /^[a-z][A-Za-z0-9]*(\.[a-z][A-Za-z0-9]*)*$/, id)
  }
})

test('no word is empty', () => {
  for (const [id, word] of [
    ...Object.entries(copyTable),
    ...Object.entries(developmentCopyTable),
  ]) {
    assert.ok(word.trim().length > 0, id)
  }
})

test('the app of every day carries no word of the development build', () => {
  const words = new Set(Object.values(copyTable))
  for (const [id, word] of Object.entries(developmentCopyTable)) {
    assert.ok(!words.has(word), `${id}: ${word}`)
  }
  assert.ok(!Object.keys(copyTable).some((id) => id.startsWith('development')))
})
