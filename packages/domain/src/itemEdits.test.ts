import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  feelingForAnswer,
  feelingOrder,
  type ItemEdit,
  nextItemEditChangedAt,
  normalizeItemMemo,
  normalizeItemName,
  resolveItemEdits,
} from './index.ts'

test('only the existing four ratings become ranking inputs', () => {
  assert.deepEqual(feelingOrder.map(feelingForAnswer), feelingOrder)
  assert.equal(feelingForAnswer('declined'), null)
  assert.equal(feelingForAnswer(null), null)
})

const firstOp = '00000000-0000-7000-8000-00000000000a'
const secondOp = '00000000-0000-7000-8000-00000000000b'
const thirdOp = '00000000-0000-7000-8000-00000000000c'

test('a name saved after a memo arrives keeps both changes, and discarding keeps only the memo change', () => {
  const original: ItemEdit = {
    op: firstOp,
    changedAt: 100,
    name: { value: '卵焼き' },
    memo: { value: '焼きたて' },
  }
  const opened = resolveItemEdits([original])
  const received: ItemEdit = {
    op: secondOp,
    changedAt: 300,
    memo: { value: 'だしが香る' },
  }
  const saved: ItemEdit = {
    op: thirdOp,
    changedAt: nextItemEditChangedAt(200, [opened.name.changedAt]),
    name: { value: 'だし巻き' },
  }
  const afterDiscard = resolveItemEdits([original, received])
  assert.deepEqual(afterDiscard.name, opened.name)
  assert.deepEqual(afterDiscard.memo, { value: 'だしが香る', changedAt: 300 })
  const afterSave = resolveItemEdits([original, received, saved])
  assert.deepEqual(afterSave.name, { value: 'だし巻き', changedAt: 200 })
  assert.deepEqual(afterSave.memo, afterDiscard.memo)
})

test('a newer name survives a late older edit with a larger operation ID', () => {
  const older = { op: secondOp, changedAt: 100, name: { value: '卵焼き' } }
  const newer = { op: firstOp, changedAt: 200, name: { value: 'だし巻き' } }
  assert.deepEqual(resolveItemEdits([newer, older]).name, {
    value: 'だし巻き',
    changedAt: 200,
  })
})

test('a late offline answer from noon leaves the evening answer current', () => {
  const noon: ItemEdit = {
    op: firstOp,
    changedAt: 43_200_000,
    feeling: { value: 'like', answeredAt: 43_200_000, surface: 'underPhoto' },
  }
  const evening: ItemEdit = {
    op: secondOp,
    changedAt: 68_400_000,
    feeling: { value: 'love', answeredAt: 68_400_000, surface: 'card' },
  }
  assert.deepEqual(resolveItemEdits([evening, noon]).feeling, {
    value: 'love',
    changedAt: 68_400_000,
    answeredAt: 68_400_000,
  })
})

test('all six receipt orders agree, using the larger operation ID at the same time', () => {
  const first: ItemEdit = {
    op: firstOp,
    changedAt: 200,
    name: { value: '卵焼き' },
    memo: { value: null },
  }
  const second: ItemEdit = {
    op: secondOp,
    changedAt: 200,
    name: { value: 'だし巻き' },
  }
  const third: ItemEdit = {
    op: thirdOp,
    changedAt: 100,
    memo: { value: '焼きたて' },
    feeling: { value: 'like', answeredAt: 100, surface: 'card' },
  }
  const expected = {
    name: { value: 'だし巻き', changedAt: 200 },
    memo: { value: null, changedAt: 200 },
    feeling: { value: 'like', changedAt: 100, answeredAt: 100 },
  }
  for (const order of [
    [first, second, third],
    [first, third, second],
    [second, first, third],
    [second, third, first],
    [third, first, second],
    [third, second, first],
  ]) {
    assert.deepEqual(resolveItemEdits(order), expected)
    assert.deepEqual(
      resolveItemEdits([...order, { ...first }, { ...second }]),
      expected,
    )
  }
})

test('an unedited item has empty values and no observed edit times', () => {
  assert.deepEqual(resolveItemEdits([]), {
    name: { value: null, changedAt: null },
    memo: { value: null, changedAt: null },
    feeling: { value: null, changedAt: null, answeredAt: null },
  })
  assert.equal(nextItemEditChangedAt(100, [null, null]), 100)
  assert.equal(nextItemEditChangedAt(100, [90]), 100)
  assert.equal(nextItemEditChangedAt(100, [100]), 101)
})

test('a slow clock advances past the latest observed time among the fields it writes', () => {
  const name: ItemEdit = {
    op: secondOp,
    changedAt: 300,
    name: { value: '卵焼き' },
  }
  const clearedMemo: ItemEdit = {
    op: thirdOp,
    changedAt: 500,
    memo: { value: null },
  }
  const opened = resolveItemEdits([name, clearedMemo])
  assert.equal(nextItemEditChangedAt(100, [opened.name.changedAt]), 301)
  const changedAt = nextItemEditChangedAt(100, [
    opened.memo.changedAt,
    opened.name.changedAt,
  ])
  const saved: ItemEdit = {
    op: firstOp,
    changedAt,
    name: { value: 'だし巻き' },
    memo: { value: 'だしが香る' },
  }
  const current = resolveItemEdits([saved, name, clearedMemo])
  assert.deepEqual(current.name, { value: 'だし巻き', changedAt: 501 })
  assert.deepEqual(current.memo, { value: 'だしが香る', changedAt: 501 })
})

test('a feeling can be set, cleared, and set again using the edit clock', () => {
  const set: ItemEdit = {
    op: firstOp,
    changedAt: 200,
    feeling: { value: 'like', answeredAt: 200, surface: 'underPhoto' },
  }
  const clear: ItemEdit = {
    op: secondOp,
    changedAt: 201,
    feeling: { value: null, answeredAt: 150, surface: 'card' },
  }
  const cleared = resolveItemEdits([clear, set]).feeling
  assert.deepEqual(cleared, { value: null, changedAt: 201, answeredAt: 150 })
  const setAgain: ItemEdit = {
    op: thirdOp,
    changedAt: nextItemEditChangedAt(151, [cleared.changedAt]),
    feeling: { value: 'love', answeredAt: 151, surface: 'dailyQuestion' },
  }
  assert.deepEqual(resolveItemEdits([setAgain, set, clear]).feeling, {
    value: 'love',
    changedAt: 202,
    answeredAt: 151,
  })
})

test('name trimming keeps internal spaces and combining dakuten', () => {
  const unnamedLabel = '(untitled)'
  assert.equal(
    normalizeItemName(' \u3000か\u3099 ゆ\t', unnamedLabel),
    'か\u3099 ゆ',
  )
  assert.equal(normalizeItemName(' \t　', unnamedLabel), null)
  assert.equal(normalizeItemName(' (untitled) ', unnamedLabel), null)
  assert.equal(normalizeItemName(' (untitled) ', '(unnamed)'), '(untitled)')
})

test('memo normalization only folds line endings and maps zero length to null', () => {
  assert.equal(normalizeItemMemo(''), null)
  assert.equal(normalizeItemMemo(' \t　'), ' \t　')
  assert.equal(
    normalizeItemMemo(' か\u3099🍵\r\n\r二行目\u2028三行目\u2029\n '),
    ' か\u3099🍵\n\n二行目\n三行目\n\n ',
  )
})

test('text normalization rejects NUL and unpaired surrogates', () => {
  for (const invalid of ['\0', '\ud800', '\udfff']) {
    assert.throws(
      () => normalizeItemName(` ${invalid} `, '(untitled)'),
      TypeError,
    )
    assert.throws(() => normalizeItemMemo(` ${invalid} `), TypeError)
  }
})
