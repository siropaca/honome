// Tests of what both shooters read from stage.json and their command lines (build.mjs).
// Run with `node --test .claude/skills/stage-flow/scripts/*.test.mjs` (task test).

import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  checkChecklist,
  checkDeviceChecks,
  checkPhases,
  parseShootArgs,
  pickShots,
  shotSettings,
} from './build.mjs'

test('device checks can be unanswered, ok or ng', () => {
  assert.deepEqual(checkDeviceChecks(), [])
  assert.deepEqual(
    checkDeviceChecks([
      { text: 'Open the app', result: '' },
      { text: 'Switch tabs', result: 'ok' },
      { text: 'Return to the app', result: 'ng' },
    ]),
    [],
  )
})

test('device checks warn about missing text and invalid results by number', () => {
  assert.deepEqual(
    checkDeviceChecks([
      { result: '' },
      { text: '  ', result: 'ng' },
      { text: 'Switch tabs', result: 'done' },
      { text: 'Return to the app' },
    ]),
    [
      'device check 1 has no text',
      'device check 2 has no text',
      'device check 3 result must be "", "ok" or "ng": "done"',
      'device check 4 result must be "", "ok" or "ng": undefined',
    ],
  )
})

test('a shot asks for its device, theme and text size by its fields or its query', () => {
  assert.deepEqual(shotSettings({ id: 'days', path: '/' }), {
    id: 'days',
    path: '/',
    route: '/',
    device: 'phone',
    theme: 'light',
    text: 'l',
    wait: undefined,
    taps: [],
  })
  assert.deepEqual(
    shotSettings({
      id: 'x',
      path: '/library?device=se&theme=dark&text=xxxl&grain=0',
      wait: 500,
      taps: [],
    }),
    {
      id: 'x',
      path: '/library?device=se&theme=dark&text=xxxl&grain=0',
      route: '/library',
      device: 'se',
      theme: 'dark',
      text: 'xxxl',
      wait: 500,
      taps: [],
    },
  )
  // The field alone, as the mock's shooter read it before.
  const fields = shotSettings({
    id: 'x',
    path: '/library',
    device: 'duo-open',
    theme: 'dark',
  })
  assert.equal(fields.device, 'duo-open')
  assert.equal(fields.theme, 'dark')
})

test('a shot whose field and query disagree, or with an unknown value, is refused', () => {
  assert.throws(
    () => shotSettings({ id: 'x', path: '/?device=se', device: 'pro' }),
    /device is "pro" but the path says device=se/,
  )
  assert.throws(
    () => shotSettings({ id: 'x', path: '/?theme=dark', theme: 'light' }),
    /theme/,
  )
  assert.throws(() => shotSettings({ id: 'x', path: '/?device=ipad' }), /ipad/)
  assert.throws(() => shotSettings({ id: 'x', path: '/?theme=sepia' }), /sepia/)
  assert.throws(() => shotSettings({ id: 'x', path: '/?text=huge' }), /huge/)
})

test('the shots to take are those with a path, all or the ids given, in order', () => {
  const stage = {
    mock: {
      groups: [
        { shots: [{ id: 'a', path: '/' }, { id: 'note' }] },
        { shots: [{ id: 'b', path: '/library' }] },
      ],
    },
  }
  assert.deepEqual(
    pickShots(stage, []).map((s) => s.id),
    ['a', 'b'],
  )
  assert.deepEqual(
    pickShots(stage, ['b', 'a']).map((s) => s.id),
    ['a', 'b'],
  )
  assert.throws(
    () => pickShots(stage, ['note']),
    /no shot with a path named note/,
  )
  assert.throws(() => pickShots({}, []), /no shots/)
})

test('a shot that stands in several flows is taken once, with all that is pressed on it', () => {
  const shot = (/** @type {string[]} */ ...tap) => ({
    id: 'a',
    path: '/a',
    tap,
  })
  const stage = {
    mock: { groups: [{ shots: [shot('x')] }, { shots: [shot('y', 'x')] }] },
  }
  const picked = pickShots(stage, [])
  assert.equal(picked.length, 1)
  assert.deepEqual(picked[0]?.taps, ['x', 'y'])
})

test('both shooters read their command line the same way', () => {
  assert.deepEqual(parseShootArgs(['0', 'library-dark', 'launch']), {
    stage: '0',
    ids: ['library-dark', 'launch'],
    values: {},
    flags: [],
  })
  assert.deepEqual(
    parseShootArgs(['0', '--base', 'http://localhost:8082', 'a'], {
      values: ['--base'],
    }),
    {
      stage: '0',
      ids: ['a'],
      values: { '--base': 'http://localhost:8082' },
      flags: [],
    },
  )
  assert.deepEqual(
    parseShootArgs(['--no-build', '0'], { flags: ['--no-build'] }).flags,
    ['--no-build'],
  )
  assert.throws(
    () => parseShootArgs(['0', '--only', 'a,b']),
    /unknown option --only/,
  )
  assert.throws(
    () => parseShootArgs(['0', '--base'], { values: ['--base'] }),
    /needs a value/,
  )
  assert.throws(() => parseShootArgs([]), /usage/)
})

test('the phases after the current one are todo, unless the stage went back with a reason', () => {
  const ahead = {
    phase: 'mock',
    note: '',
    scope: { status: 'ok' },
    mock: { status: 'review' },
    tech: { status: 'ok' },
    impl: { status: 'doing' },
    device: { status: 'todo' },
  }
  assert.deepEqual(
    checkPhases(ahead).map((w) => w.split(' ')[0]),
    ['tech', 'impl'],
  )
  assert.deepEqual(checkPhases({ ...ahead, note: 'went back' }), [])
  assert.deepEqual(
    checkPhases({ ...ahead, scope: { status: 'review' }, note: 'went back' }),
    ['scope comes before phase mock but is not ok'],
  )
})

test('screens are not shown before they went through the checklist of past remarks', () => {
  assert.deepEqual(
    checkChecklist({
      mock: { status: 'review' },
      tech: { status: 'review' },
      impl: { status: 'review', checked: '2026-12-31' },
      device: { status: 'todo' },
    }),
    ['mock is shown but has no checked date (go through checklist.md first)'],
  )
})

test('screens that were changed go through the checklist again', () => {
  const mock = { status: 'review', checked: '2027-01-01', commit: 'b' }
  assert.deepEqual(checkChecklist({ mock: { ...mock, checkedCommit: 'a' } }), [
    'mock was changed after it was checked (go through checklist.md again, then set checkedCommit)',
  ])
  assert.deepEqual(
    checkChecklist({ mock: { ...mock, checkedCommit: 'b' } }),
    [],
  )
})
