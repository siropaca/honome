import assert from 'node:assert/strict'
import test from 'node:test'
import { normalizeMealMemo } from './mealMemos.ts'

test('meal memos reject NUL and unpaired surrogates', () => {
  assert.throws(() => normalizeMealMemo('memo\0'), TypeError)
  assert.throws(() => normalizeMealMemo('\ud800'), TypeError)
})
