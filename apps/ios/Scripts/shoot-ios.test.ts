import assert from 'node:assert/strict'
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import {
  DEVICES,
  type ShotSettings,
  shotSettings,
  TEXT_SIZES,
} from '../../../.claude/skills/stage-flow/scripts/build.mjs'
import { CommandFailed, run, TimedOut, waitFor } from './lib/run.ts'
import { HOLDS_ON_TERM, killLeft, readPid } from './lib/test-processes.ts'
import { isAlive } from './lib/xcrun.ts'
import {
  appsOutOfStep,
  CONTENT_SIZES,
  DUO_FORMS,
  hasSettled,
  installedBundles,
  type ListedApp,
  planShots,
  releaseLock,
  simulatorKind,
  takeLock,
  waitForAppsInStep,
} from './shoot-ios.ts'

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

test('a simulator lists its apps as they are only when every listed build is there and every build there is listed', () => {
  const folder = '/sim/data/Containers/Bundle/Application'
  const before = `${folder}/AAAA/HONOME.app`
  const after = `${folder}/BBBB/HONOME.app`
  /**
   * The list of apps of a simulator with the OS's own apps and, if given, the build.
   * @param path - The build's .app, if it is listed.
   * @returns The list, as `simctl listapps` writes it.
   */
  const listing = (path?: string): Record<string, ListedApp> => ({
    'com.apple.mobilesafari': {
      ApplicationType: 'System',
      Path: '/runtime/Applications/MobileSafari.app',
    },
    ...(path
      ? { 'dev.honome.unsigned.dev': { ApplicationType: 'User', Path: path } }
      : {}),
  })
  assert.equal(appsOutOfStep(listing(after), [after]), undefined)
  assert.equal(appsOutOfStep(listing(), []), undefined)
  // Written over just before the shutdown: listed in the folder of the build before, now gone.
  assert.match(
    appsOutOfStep(listing(before), [after]) ?? '',
    /dev\.honome\.unsigned\.dev is listed at .*AAAA.*not there/,
  )
  // Taken off just before the shutdown: still listed.
  assert.match(appsOutOfStep(listing(before), []) ?? '', /AAAA.*not there/)
  // Put on just before the shutdown: not listed yet, so it would be written over unkept.
  assert.match(appsOutOfStep(listing(), [after]) ?? '', /BBBB.*not listed/)
})

/**
 * Makes a simulator's data folder with apps installed in it.
 * @param t - The test, to remove the folder after it.
 * @param apps - The installed apps: the folder of each and its .app.
 * @returns The data folder, and its folder of the installed apps' bundles.
 */
function simulatorData(
  t: { after: (fn: () => void) => void },
  apps: readonly (readonly [string, string])[],
): { dataPath: string; bundles: string } {
  const dataPath = mkdtempSync(join(tmpdir(), 'shoot-ios-test-'))
  t.after(() => {
    chmodSync(join(dataPath, 'Containers'), 0o755)
    rmSync(dataPath, { recursive: true, force: true })
  })
  const bundles = join(dataPath, 'Containers/Bundle/Application')
  mkdirSync(bundles, { recursive: true })
  for (const [folder, app] of apps) {
    mkdirSync(join(bundles, folder, app), { recursive: true })
    writeFileSync(join(bundles, folder, 'iTunesMetadata.plist'), '')
  }
  return { dataPath, bundles }
}

/** Whether this process reads every folder, whatever its permissions (root). */
const readsAll = process.getuid?.() === 0

test('the installed builds are read from the folder of their bundles, and a folder not made yet has none', (t) => {
  const { dataPath, bundles } = simulatorData(t, [
    ['AAAA', 'HONOME.app'],
    ['BBBB', 'Other.app'],
  ])
  assert.deepEqual(installedBundles(dataPath).toSorted(), [
    join(bundles, 'AAAA/HONOME.app'),
    join(bundles, 'BBBB/Other.app'),
  ])
  assert.deepEqual(installedBundles(join(dataPath, 'not-made')), [])
})

test('a folder of the installed builds that cannot be read stops the run, not counted as none', {
  skip: readsAll && 'root reads every folder',
}, (t) => {
  const { dataPath } = simulatorData(t, [['AAAA', 'HONOME.app']])
  // Without the right to look into it, the folder cannot be told from one not made yet by
  // whether it exists: it must be read.
  chmodSync(join(dataPath, 'Containers'), 0o000)
  assert.throws(() => installedBundles(dataPath), { code: 'EACCES' })
})

test('a failure to list the apps comes through as it is, not as the list not matching in time', async (t) => {
  const { dataPath } = simulatorData(t, [])
  const failed = new CommandFailed('xcrun simctl listapps x', 1, 'no device')
  await assert.rejects(
    waitForAppsInStep(
      { name: 'HONOME iPhone 16', dataPath },
      () => Promise.reject(failed),
      { every: 1, limit: 50 },
    ),
    (error: unknown) => error === failed,
  )
})

test('a folder of the installed builds that cannot be read comes through as it is', {
  skip: readsAll && 'root reads every folder',
}, async (t) => {
  const { dataPath } = simulatorData(t, [['AAAA', 'HONOME.app']])
  chmodSync(join(dataPath, 'Containers'), 0o000)
  await assert.rejects(
    waitForAppsInStep(
      { name: 'HONOME iPhone 16', dataPath },
      async () => ({}),
      { every: 1, limit: 50 },
    ),
    { code: 'EACCES' },
  )
})

test('a list of apps that does not match in time tells what differs', async (t) => {
  const { dataPath } = simulatorData(t, [['AAAA', 'HONOME.app']])
  await assert.rejects(
    waitForAppsInStep(
      { name: 'HONOME iPhone 16', dataPath },
      async () => ({}),
      { every: 1, limit: 50 },
    ),
    /HONOME iPhone 16 still lists its apps otherwise .* after 0\.05 s \(.*AAAA\/HONOME\.app is not listed\)/,
  )
})

test('a list of apps that does not come in time is stopped, and told as not coming', {
  timeout: 10_000,
}, async (t) => {
  const { dataPath } = simulatorData(t, [])
  let stopped = false
  const start = Date.now()
  await assert.rejects(
    waitForAppsInStep(
      { name: 'HONOME iPhone 16', dataPath },
      (signal) =>
        new Promise<Record<string, ListedApp>>((_, reject) =>
          signal.addEventListener('abort', () => {
            stopped = true
            reject(signal.reason)
          }),
        ),
      { every: 1, limit: 100 },
    ),
    /HONOME iPhone 16: getting and reading its list of apps did not end in 0\.1 s, so/,
  )
  const ms = Date.now() - start
  assert.ok(ms < 2000, `took ${ms} ms`)
  assert.ok(stopped, 'the listing was not stopped')
})

test('a list of apps that stops coming after one that did not match is told as not coming', {
  timeout: 10_000,
}, async (t) => {
  const { dataPath } = simulatorData(t, [['AAAA', 'HONOME.app']])
  let asked = 0
  await assert.rejects(
    waitForAppsInStep(
      { name: 'HONOME iPhone 16', dataPath },
      (signal) => {
        asked++
        // The first list does not match; the next does not come.
        if (asked === 1) return Promise.resolve({})
        return new Promise<Record<string, ListedApp>>((_, reject) =>
          signal.addEventListener('abort', () => reject(signal.reason)),
        )
      },
      { every: 1, limit: 100 },
    ),
    (error: unknown) =>
      error instanceof Error &&
      /HONOME iPhone 16: getting and reading its list of apps did not end in 0\.1 s \(the list before differed: .*AAAA\/HONOME\.app is not listed\)/.test(
        error.message,
      ) &&
      !/still lists/.test(error.message),
  )
  assert.equal(asked, 2)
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
