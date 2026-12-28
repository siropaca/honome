import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { copy } from '@honome/copy'
import {
  daysSceneFile,
  daysScenesJSON,
  daysScenesSwift,
} from './days-scenes.ts'
import { tokensSwift } from './tokens.ts'

test('the native days screens use the shared text, layout and thumb tokens', () => {
  const swift = tokensSwift()
  assert.match(swift, /public enum DaysText/)
  assert.match(swift, /public enum DaysLayout/)
  assert.match(swift, /public enum MonthThumb/)
})

test('the hand-drawn note matches the copy', () => {
  const vector = readFileSync(
    new URL(
      '../../HONOME/Assets.xcassets/DaysStartHere.imageset/Note.svg',
      import.meta.url,
    ),
    'utf8',
  )
  assert.ok(vector.includes(`<desc>${copy.days.startHere}</desc>`))
  assert.match(vector, /<path d="/)
})

test('the native development scenes match the days mock with meal notes', () => {
  assert.equal(readFileSync(daysSceneFile, 'utf8'), daysScenesSwift())
  const fixture: { scenes: Record<string, unknown> } = JSON.parse(
    daysScenesJSON(),
  )
  const swift = readFileSync(
    new URL(
      '../../Packages/HONOMEKit/Sources/HONOMEInternal/RecordPattern.swift',
      import.meta.url,
    ),
    'utf8',
  )
  for (const state of Object.keys(fixture.scenes)) {
    assert.ok(swift.includes(`"/days/${state}"`), state)
  }
  for (const state of ['start', 'writing', 'discarding']) {
    assert.ok(Object.hasOwn(fixture.scenes, `memo-${state}`))
  }
})
