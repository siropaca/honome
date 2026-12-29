// Tests of the check of a stage's look back (retro.mjs).

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { checkRetro } from './retro.mjs'

const template = readFileSync(
  new URL('../templates/retro.md', import.meta.url),
  'utf8',
)

test('a stage without a look back cannot be closed', () => {
  assert.equal(checkRetro(null).length, 1)
})

test('the untouched template is refused, and a filled one passes', () => {
  assert.deepEqual(checkRetro(template), ['retro.md still has TODO'])
  assert.deepEqual(checkRetro(template.replaceAll('TODO', 'x')), [])
})

test('a missing section is named', () => {
  const text = template.replaceAll('TODO', 'x').replace('## 続けること', '')
  assert.deepEqual(checkRetro(text), ['retro.md has no section "続けること"'])
})
