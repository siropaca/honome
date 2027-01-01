import assert from 'node:assert/strict'
import { test } from 'node:test'
import { anchor, brokenLinks } from './check-docs.mjs'

const docs = {
  'docs/a.md': '# A\n\n## 段 5: 外す、戻す\n\n- **元を残す**: …\n',
  'docs/adr/1.md': '[`a.md`](../a.md) の「前の節」',
}
/**
 * Reads the documents above, and the one under test.
 * @param {string} body - The text of docs/b.md.
 * @returns {(path: string) => string | null} The reader.
 */
function reader(body) {
  return (path) => ({ ...docs, 'docs/b.md': body })[path] ?? null
}

test('an anchor is the one GitHub makes', () => {
  assert.equal(anchor('段 5: 外す、戻す'), '段-5-外す戻す')
})

test('links to files, headings and bold terms are found', () => {
  const body =
    '[a](a.md) [a](a.md#段-5-外す戻す) [`a.md`](a.md) の「段 5」、[`a.md`](a.md) の「元を残す」 [web](https://example.com)'
  assert.deepEqual(brokenLinks('docs/b.md', reader(body)), [])
})

test('a missing file, anchor and section are each reported', () => {
  const body = '[x](x.md) [a](a.md#ない) [`a.md`](a.md) の「ない節」'
  assert.equal(brokenLinks('docs/b.md', reader(body)).length, 3)
})

test('an ADR may name a section that was renamed since', () => {
  assert.deepEqual(brokenLinks('docs/adr/1.md', reader('')), [])
})

test('code blocks are not read', () => {
  assert.deepEqual(brokenLinks('docs/b.md', reader('```\n[x](x.md)\n```')), [])
})
