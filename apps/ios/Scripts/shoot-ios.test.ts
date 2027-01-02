import assert from 'node:assert/strict'
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import {
  DEVICES,
  pickShots,
  readStage,
  type ShotSettings,
  shotSettings,
  stageDir,
  TEXT_SIZES,
} from '../../../.claude/skills/stage-flow/scripts/build.mjs'
import { run, TimedOut, waitFor } from './lib/run.ts'
import { HOLDS_ON_TERM, killLeft, readPid } from './lib/test-processes.ts'
import { isAlive } from './lib/xcrun.ts'
import {
  CONTENT_SIZES,
  DUO_FORMS,
  hasSettled,
  patternLaunchArguments,
  planShots,
  releaseLock,
  simulatorKind,
  stageMenuControls,
  takeLock,
} from './shoot-ios.ts'

test('stage 7 captures the menus with native taps, including the one-row submenu', () => {
  assert.deepEqual(stageMenuControls(7, '/days/write-from-menu'), {
    entry: 'record.add',
    row: 'record.write',
  })
  assert.deepEqual(stageMenuControls(7, '/days/write-detail-add'), {
    entry: 'days.review.mealMore',
    submenu: 'record.meal.add',
    row: 'record.write',
  })
  assert.deepEqual(stageMenuControls(7, '/days/write-sheet-menu'), {
    entry: 'record.meal.add',
    row: 'record.write',
  })
  assert.equal(stageMenuControls(7, '/days/write-sheet-added'), undefined)
})

test('staged fixtures pass an explicit stage and preserve the marker path', () => {
  const path = '/days/detail-menu?theme=dark&text=xxxl'
  for (let stage = 0; stage <= 5; stage += 1) {
    assert.deepEqual(patternLaunchArguments(stage, path), [
      '-route',
      path,
      '-static-shot',
    ])
  }
  for (const stage of [6, 7, 8]) {
    assert.deepEqual(patternLaunchArguments(stage, path), [
      '-route',
      path,
      '-static-shot',
      '-route-stage',
      String(stage),
    ])
  }
  const writePath = '/write/name?device=duo-outer&text=xxxl'
  assert.deepEqual(patternLaunchArguments(7, writePath), [
    '-route',
    writePath,
    '-static-shot',
    '-route-stage',
    '7',
  ])
})

/**
 * A shot's settings, read as the tools read them.
 * @param id - The shot's id.
 * @param path - Its path.
 * @param device - Its device, if it sets one.
 * @returns The settings.
 */
function shot(id: string, path: string, device?: string): ShotSettings {
  return shotSettings({ id, path, ...(device ? { device } : {}) })
}

test('every device of the mock has a simulator, and every text size its name', () => {
  for (const device of Object.keys(DEVICES)) simulatorKind(device)
  assert.equal(simulatorKind('duo-open'), 'duo')
  assert.equal(simulatorKind('se'), 'se')
  assert.throws(() => simulatorKind('duo'))
  assert.throws(() => simulatorKind('ipad'))
  for (const size of TEXT_SIZES) assert.ok(CONTENT_SIZES[size], size)
})

test('the shots are taken simulator by simulator, and on the Duo form by form', () => {
  const plan = planShots([
    shot('library-default', '/library'),
    shot('library-duo-outer', '/library?device=duo-outer'),
    shot('library-se', '/library?device=se'),
    shot('library-duo-open', '/library?device=duo-open'),
    shot('days-duo-outer', '/?device=duo-outer'),
    shot('library-ax-text', '/library?text=ax3'),
  ])
  assert.deepEqual(
    plan.map((p) => p.shot.id),
    [
      'library-default',
      'library-ax-text',
      'library-duo-outer',
      'days-duo-outer',
      'library-duo-open',
      'library-se',
    ],
  )
  assert.deepEqual(plan[2]?.form, DUO_FORMS['duo-outer'])
  assert.equal(plan[1]?.contentSize, 'accessibility-extra-large')
  assert.equal(plan[0]?.contentSize, 'large')
})

test('the home screen is not taken on the Duo', () => {
  assert.throws(
    () => planShots([shot('icon', '/app-icon?device=duo-outer')]),
    /iPhone only/,
  )
})

test('the screen has settled when its last screenshots are the same', () => {
  const a = Buffer.from([1, 2, 3])
  const b = Buffer.from([1, 2, 4])
  assert.equal(hasSettled([]), false)
  assert.equal(hasSettled([a, a]), false)
  assert.equal(hasSettled([a, a, a]), true)
  assert.equal(hasSettled([b, a, a, a]), true)
  assert.equal(hasSettled([a, a, b]), false)
  assert.equal(hasSettled([a, b, a]), false)
  assert.equal(hasSettled([a, a], 2), true)
})

test('one run at a time holds the lock of the simulators', (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'shoot-ios-test-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  const lock = join(folder, 'lock')
  const running = new Set([100])
  const alive = (pid: number) => running.has(pid)
  takeLock(lock, 100, alive)
  assert.equal(readFileSync(join(lock, 'pid'), 'utf8'), '100\n')
  assert.throws(() => takeLock(lock, 200, alive), /pid 100/)
  // Another run does not let go of a lock it does not hold.
  releaseLock(lock, 200)
  assert.ok(existsSync(lock))
  // A lock whose run ended without letting it go is taken over.
  running.delete(100)
  takeLock(lock, 200, alive)
  assert.equal(readFileSync(join(lock, 'pid'), 'utf8'), '200\n')
  releaseLock(lock, 200)
  assert.ok(!existsSync(lock))
  assert.ok(!existsSync(`${lock}.200`))
})

test('the lock is let go only once the command a wait stopped at its limit has ended', {
  timeout: 10_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'shoot-ios-test-'))
  const lock = join(folder, 'lock')
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  // As the run does (main): a wait whose command does not stop on SIGTERM runs out while the
  // lock is held, and the lock is let go on the way out.
  let runningAtRelease: boolean | undefined
  takeLock(lock)
  try {
    const stop = new AbortController()
    const command = run('sh', ['-c', HOLDS_ON_TERM, 'sh', pidFile], {
      signal: stop.signal,
      grace: 300,
    })
    void command.catch(() => {})
    await waitFor(
      'the command to start',
      () => existsSync(pidFile) || undefined,
      {
        every: 10,
        limit: 5000,
      },
    )
    await waitFor(
      'a still screen',
      (signal) => {
        signal.addEventListener('abort', () => stop.abort(signal.reason), {
          once: true,
        })
        return command
      },
      { every: 10, limit: 200 },
    )
  } catch (error) {
    assert.ok(error instanceof TimedOut, String(error))
    assert.equal(error.what, 'a still screen')
  } finally {
    runningAtRelease = isAlive(readPid(pidFile))
    releaseLock(lock)
  }
  assert.equal(runningAtRelease, false)
})

test('all stage 3 shots point to a native dish pattern with fixture values', () => {
  const plans = planShots(pickShots(readStage(stageDir('3')), []))
  assert.equal(plans.length, 38)
  const values: Record<string, unknown> = JSON.parse(
    readFileSync(
      new URL('../HONOME/Internal/RecordPatterns.json', import.meta.url),
      'utf8',
    ),
  )
  const swift = readFileSync(
    new URL(
      '../Packages/HONOMEKit/Sources/HONOMEInternal/RecordPattern.swift',
      import.meta.url,
    ),
    'utf8',
  )
  for (const { shot } of plans) {
    const path = new URL(shot.route, 'http://localhost').pathname
    assert.ok(Object.hasOwn(values, path), path)
    assert.ok(swift.includes(`"${path}"`), path)
  }
})
