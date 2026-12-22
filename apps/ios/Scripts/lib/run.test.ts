import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import {
  CommandFailed,
  exitCode,
  exitCodeOf,
  Interrupted,
  run,
  TimedOut,
  waitFor,
} from './run.ts'
import { HOLDS_ON_TERM, killLeft, readPid } from './test-processes.ts'
import { isAlive } from './xcrun.ts'

test('a command gives what it writes, or fails with the end of it', async () => {
  assert.equal(await run('sh', ['-c', 'echo out']), 'out\n')
  assert.equal(await run('cat', [], { input: 'in' }), 'in')
  await assert.rejects(
    run('sh', ['-c', 'echo said; echo wrong >&2; exit 3']),
    (error: unknown) =>
      error instanceof CommandFailed &&
      error.code === 3 &&
      /said\nwrong/.test(error.message),
  )
  assert.equal(await exitCode('sh', ['-c', 'exit 1']), 1)
  assert.equal(await exitCode('true', []), 0)
})

test('a wait ends with the answer, or fails in time', async () => {
  let asked = 0
  assert.equal(
    await waitFor('three', () => (++asked === 3 ? 'yes' : undefined), {
      every: 1,
      limit: 1000,
    }),
    'yes',
  )
  await assert.rejects(
    waitFor('nothing', () => undefined, { every: 1, limit: 20 }),
    (error: unknown) =>
      error instanceof TimedOut &&
      error.what === 'nothing' &&
      error.limit === 20 &&
      error.message === 'nothing did not come in 0.02 s',
  )
})

test('an error of the ask comes through as it is, not as the wait not coming', async () => {
  const failed = new CommandFailed('xcrun simctl listapps x', 1, 'no device')
  await assert.rejects(
    waitFor(
      'the list',
      () => {
        throw failed
      },
      { every: 1, limit: 20 },
    ),
    (error: unknown) => error === failed,
  )
  await assert.rejects(
    waitFor('the list', () => Promise.reject(failed), { every: 1, limit: 20 }),
    (error: unknown) => error === failed,
  )
})

/**
 * Waits until a process of this Mac has ended, for up to 2 s.
 * @param pid - The process.
 * @returns Whether it ended.
 */
async function ended(pid: number): Promise<boolean> {
  for (let i = 0; i < 40 && isAlive(pid); i++)
    await new Promise((resolve) => setTimeout(resolve, 50))
  return !isAlive(pid)
}

test('the limit stops the command of the ask, and the wait fails once it has ended', {
  timeout: 10_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  const start = Date.now()
  await assert.rejects(
    waitFor(
      'an answer of a command that holds',
      (signal) =>
        run('sh', ['-c', 'echo $$ > "$1"; exec sleep 30', 'sh', pidFile], {
          signal,
        }),
      // Long enough for the shell to start and write its pid on a slow machine.
      { every: 10, limit: 1000 },
    ),
    TimedOut,
  )
  const ms = Date.now() - start
  assert.ok(ms < 3000, `took ${ms} ms`)
  assert.ok(!isAlive(readPid(pidFile)), 'the command still runs')
})

test('an ask that does not listen for the limit is let end: its answer is taken, and none fails the wait', {
  timeout: 10_000,
}, async () => {
  /**
   * An ask that gives its answer after a time, and does not listen for the limit.
   * @param answer - The answer.
   * @returns The ask.
   */
  const late =
    <T>(answer: T) =>
    () =>
      new Promise<T>((resolve) => setTimeout(() => resolve(answer), 300))
  const start = Date.now()
  await assert.rejects(
    waitFor('a late nothing', late(undefined), { every: 10, limit: 100 }),
    TimedOut,
  )
  const ms = Date.now() - start
  assert.ok(ms >= 290, `took ${ms} ms`)
  assert.equal(
    await waitFor('a late answer', late('yes'), { every: 10, limit: 100 }),
    'yes',
  )
})

test('the limit ends the time between two asks', {
  timeout: 20_000,
}, async () => {
  const start = Date.now()
  await assert.rejects(
    waitFor('a slow answer', () => undefined, { every: 10_000, limit: 100 }),
    TimedOut,
  )
  const ms = Date.now() - start
  assert.ok(ms < 2000, `took ${ms} ms`)
})

test('a command stops when its signal aborts, and fails with the reason', {
  timeout: 10_000,
}, async () => {
  const reason = new Error('enough')
  const controller = new AbortController()
  // A signal that does not abort changes nothing.
  assert.equal(
    await run('sh', ['-c', 'echo out'], { signal: controller.signal }),
    'out\n',
  )
  const running = run('sleep', ['30'], { signal: controller.signal })
  setTimeout(() => controller.abort(reason), 100)
  const start = Date.now()
  await assert.rejects(running, (error: unknown) => error === reason)
  const ms = Date.now() - start
  assert.ok(ms < 2000, `took ${ms} ms`)
  // A signal that has aborted already does not let it start.
  await assert.rejects(
    run('sleep', ['30'], { signal: AbortSignal.abort(reason) }),
    (error: unknown) => error === reason,
  )
})

test('a command that does not stop on SIGTERM is killed after its grace when its signal aborts', {
  timeout: 15_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  const reason = new Error('enough')
  const controller = new AbortController()
  const running = run('sh', ['-c', HOLDS_ON_TERM, 'sh', pidFile], {
    signal: controller.signal,
    grace: 200,
  })
  await new Promise((resolve) => setTimeout(resolve, 300))
  const start = Date.now()
  controller.abort(reason)
  await assert.rejects(running, (error: unknown) => error === reason)
  const ms = Date.now() - start
  assert.ok(ms < 3000, `took ${ms} ms`)
  assert.ok(await ended(readPid(pidFile)))
})

test('a command killed after its grace is let go, though a process it started holds its output', {
  timeout: 15_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  const controller = new AbortController()
  // The shell does not stop on SIGTERM, and the sleep it starts keeps its standard output open.
  const running = run(
    'sh',
    ['-c', `trap '' TERM; sleep 30 & echo $! > "$1"; wait`, 'sh', pidFile],
    { signal: controller.signal, grace: 200 },
  )
  await new Promise((resolve) => setTimeout(resolve, 300))
  const start = Date.now()
  controller.abort(new Error('enough'))
  await assert.rejects(running, /enough/)
  const ms = Date.now() - start
  assert.ok(ms < 3000, `took ${ms} ms`)
})

test('a tool whose wait ran out on a command that does not stop on SIGTERM ends', {
  timeout: 15_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  const tool = join(folder, 'tool.ts')
  writeFileSync(
    tool,
    [
      `import { run, runTool, waitFor } from ${JSON.stringify(join(import.meta.dirname, 'run.ts'))}`,
      'runTool(async () => {',
      '  await waitFor(',
      "    'an answer',",
      `    (signal) => run('sh', ['-c', ${JSON.stringify(HOLDS_ON_TERM)}, 'sh', ${JSON.stringify(pidFile)}], { signal, grace: 200 }),`,
      '    { every: 10, limit: 250 },',
      '  )',
      '  return 0',
      '})',
    ].join('\n'),
  )
  const start = Date.now()
  const child = spawn(process.execPath, [tool], { stdio: 'ignore' })
  const code = await new Promise<number | null>((resolve) =>
    child.on('exit', resolve),
  )
  const ms = Date.now() - start
  assert.equal(code, 1)
  assert.ok(ms < 5000, `took ${ms} ms`)
})

test('a stopped tool exits as a shell reports a signal', () => {
  assert.equal(exitCodeOf(new Interrupted('SIGINT')), 130)
  assert.equal(exitCodeOf(new Interrupted('SIGTERM')), 143)
  assert.equal(exitCodeOf(new Error('x')), 1)
})

/**
 * Runs a tool that holds on a command or a wait, stops it with SIGTERM once it holds, and tells
 * how it ended.
 * @param folder - A folder for the tool and what its cleaning up writes.
 * @param holding - The code that holds (run with `run`, `sleep` and `waitFor` in scope).
 * @param explicitReady - Whether the code writes the holding marker after the command starts.
 * @returns Its exit code, what its cleaning up wrote, and how long it took to end.
 */
async function stopped(
  folder: string,
  holding: string,
  explicitReady = false,
): Promise<{ code: number | null; cleaned: string; ms: number }> {
  const tool = join(folder, 'tool.ts')
  const cleaned = join(folder, 'cleaned')
  writeFileSync(
    tool,
    [
      `import { run, runTool, runToCleanUp, sleep, waitFor } from ${JSON.stringify(join(import.meta.dirname, 'run.ts'))}`,
      "import { existsSync } from 'node:fs'",
      'runTool(async () => {',
      '  try {',
      explicitReady ? '' : "    process.stdout.write('holding\\n')",
      `    ${holding}`,
      '    return 0',
      '  } finally {',
      `    await runToCleanUp('sh', ['-c', ${JSON.stringify(`echo cleaned > '${cleaned}'`)}])`,
      '  }',
      '})',
    ].join('\n'),
  )
  const child = spawn(process.execPath, [tool], {
    stdio: ['ignore', 'pipe', 'ignore'],
  })
  await new Promise<void>((resolve) =>
    child.stdout.on('data', (chunk: Buffer) => {
      if (chunk.toString().includes('holding')) resolve()
    }),
  )
  if (!explicitReady) await new Promise((resolve) => setTimeout(resolve, 300))
  const start = Date.now()
  child.kill('SIGTERM')
  const code = await new Promise<number | null>((resolve) =>
    child.on('exit', resolve),
  )
  let wrote = ''
  try {
    wrote = readFileSync(cleaned, 'utf8')
  } catch {
    // Nothing was written.
  }
  return { code, cleaned: wrote, ms: Date.now() - start }
}

test('a signal stops the command that runs, and the cleaning up still runs', async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  const result = await stopped(folder, "await run('sleep', ['30'])")
  assert.equal(result.code, 143)
  assert.equal(result.cleaned, 'cleaned\n')
  assert.ok(result.ms < 5000, `took ${result.ms} ms`)
})

test('a signal kills a command that does not stop on it after its grace, and the cleaning up still runs', {
  timeout: 15_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  const result = await stopped(
    folder,
    `
    const pid = ${JSON.stringify(pidFile)}
    const command = run('sh', ['-c', ${JSON.stringify(HOLDS_ON_TERM)}, 'sh', pid], { grace: 200 })
    void command.catch(() => {})
    await waitFor('the command to start', () => existsSync(pid) || undefined, { every: 10, limit: 5000 })
    process.stdout.write('holding\\n')
    await command`,
    true,
  )
  assert.equal(result.code, 143)
  assert.equal(result.cleaned, 'cleaned\n')
  assert.ok(result.ms < 5000, `took ${result.ms} ms`)
  assert.ok(await ended(readPid(pidFile)))
})

test('a stop asked for before the limit ends the tool as stopped, though the limit comes while its command is being stopped', {
  timeout: 15_000,
}, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  const pidFile = join(folder, 'pid')
  t.after(() => {
    killLeft(pidFile)
    rmSync(folder, { recursive: true, force: true })
  })
  // Signal the tool once its child is ready, before the timer of the wait expires. The child
  // ignores SIGTERM for longer than the limit.
  const result = await stopped(
    folder,
    `
    const pid = ${JSON.stringify(pidFile)}
    const stop = new AbortController()
    const command = run('sh', ['-c', ${JSON.stringify(HOLDS_ON_TERM)}, 'sh', pid], { signal: stop.signal, grace: 2500 })
    void command.catch(() => {})
    await waitFor('the command to start', () => existsSync(pid) || undefined, { every: 10, limit: 5000 })
    await waitFor('an answer', (signal) => {
      signal.addEventListener('abort', () => stop.abort(signal.reason), { once: true })
      process.stdout.write('holding\\n')
      return command
    }, { every: 10, limit: 2000 })`,
    true,
  )
  assert.equal(result.code, 143)
  assert.equal(result.cleaned, 'cleaned\n')
  assert.ok(!isAlive(readPid(pidFile)), 'the command still runs')
})

test('a signal ends a wait, and the cleaning up still runs', async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'run-test-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  const result = await stopped(folder, 'await sleep(30_000)')
  assert.equal(result.code, 143)
  assert.equal(result.cleaned, 'cleaned\n')
  assert.ok(result.ms < 5000, `took ${result.ms} ms`)
})
