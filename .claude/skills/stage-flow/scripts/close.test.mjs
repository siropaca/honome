import assert from 'node:assert/strict'
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { test } from 'node:test'
import { digest, keepDocuments } from './close.mjs'

const stage = {
  stage: 9,
  title: '種類',
  goal: '種類が分かる。',
  artifact: 'https://claude.ai/artifact/x',
  scope: {
    ok: '2027-01-01',
    do: [{ text: '種類を出す' }],
    dont: [{ text: '地図', stage: '段 11' }],
  },
  tech: {
    ok: '2027-01-02',
    asks: [
      {
        q: 'どこで判定しますか？',
        options: [{ key: 'a', text: 'iPhone の中' }],
        answer: 'a',
      },
    ],
  },
  device: { issues: [{ text: '遅い', next: 'issue にした' }] },
}

test('the digest keeps what was decided, answered and found', () => {
  const text = digest(stage)
  for (const part of [
    '種類を出す',
    '地図 (段 11)',
    'どこで判定しますか？',
    '答え: a',
    '遅い → issue にした',
    '| 技術 | 2027-01-02 |',
  ])
    assert.ok(text.includes(part), part)
})

test('closing keeps the documents and drops the materials', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'honome-close-'))
  try {
    writeFileSync(path.join(dir, 'stage.json'), JSON.stringify(stage))
    for (const f of ['spec.md', 'tech.md', 'tech.html', 'index.html'])
      writeFileSync(path.join(dir, f), '')
    mkdirSync(path.join(dir, 'shots/mock'), { recursive: true })
    writeFileSync(path.join(dir, 'shots/mock/a.jpg'), '')
    keepDocuments(dir)
    assert.deepEqual(readdirSync(dir).sort(), [
      'README.md',
      'spec.md',
      'stage.json',
      'tech.md',
    ])
    assert.ok(!existsSync(path.join(dir, 'shots')))
  } finally {
    rmSync(dir, { recursive: true })
  }
})
