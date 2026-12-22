/**
 * Runs the Mac's command line tools for the iOS tools (install-ios.ts, shoot-ios.ts), and stops
 * them so that they clean up. Node ends at once on SIGINT and SIGTERM and skips `finally`, which
 * would leave a git worktree registered in the shared repository, the signing settings in the
 * temporary folder, or the simulators dark, at a large text size and booted. Once
 * `stopOnSignals()` listens, the first signal stops the command that runs and any wait, and
 * throws `Interrupted` from them, so that the `finally` blocks clean up on the way out; a second
 * signal ends at once. A command that has not ended STOP_GRACE after it was asked to stop, by a
 * signal or by a wait's limit, is killed. Commands run with `spawn`, not `spawnSync`, so that a
 * signal is taken while one runs. Node only.
 */
import { type ChildProcess, spawn } from 'node:child_process'
import { constants } from 'node:os'

/** The signals that stop a tool. */
const stopSignals = ['SIGINT', 'SIGTERM', 'SIGHUP'] as const

/** A signal that stops a tool. */
export type StopSignal = (typeof stopSignals)[number]

/** Thrown when the tool was asked to stop, so that the `finally` blocks run on the way out. */
export class Interrupted extends Error {
  /** The signal that asked. */
  readonly signal: StopSignal

  /**
   * Makes the error.
   * @param signal - The signal that asked.
   */
  constructor(signal: StopSignal) {
    super(`stopped by ${signal}`)
    this.name = 'Interrupted'
    this.signal = signal
  }
}

/**
 * How long a command asked to stop is given to end, in milliseconds, before it is killed
 * (SIGKILL): long enough for one that stops with care (xcodebuild cancels its build) to do so,
 * short enough that one that does not stop at all does not keep the tool from ending.
 */
export const STOP_GRACE = 5000

/** The signal that asked the tool to stop, once one has. */
let stopSignal: StopSignal | undefined
/** The commands that run, each with how to stop it (stopChild), to stop with the tool. */
const running = new Map<ChildProcess, (signal: StopSignal) => void>()
/** The waits that run, to end with the tool. */
const waking = new Set<() => void>()

/**
 * Listens for SIGINT, SIGTERM and SIGHUP. The first stops the command that runs (stopChild) and
 * the waits, which throw `Interrupted`; the cleaning up that follows still runs commands
 * (`cleanup`). A second signal ends the tool at once.
 */
export function stopOnSignals(): void {
  for (const signal of stopSignals) {
    process.on(signal, () => {
      if (stopSignal) process.exit(exitCodeOf(new Interrupted(signal)))
      stopSignal = signal
      console.error(`\n${signal}: stopping, and putting things back …`)
      for (const stop of running.values()) stop(signal)
      for (const wake of waking) wake()
    })
  }
}

/**
 * Makes the way to stop a command, for the tool being stopped and for its signal aborting alike.
 * It is sent the signal; when it has not ended after its grace, it is killed (SIGKILL). Once it
 * has ended, the tool lets go of its standard output and error, which a process it started may
 * still hold open: until then, the command does not count as ended ('close'), and the tool
 * cannot end either.
 * @param child - The command.
 * @param grace - How long it is given to end, in milliseconds.
 * @returns Stops it; asking again sends the signal again, and keeps the first grace.
 */
function stopChild(
  child: ChildProcess,
  grace: number,
): (signal: StopSignal) => void {
  let asked = false
  let killing: NodeJS.Timeout | undefined
  /** Lets go of its pipes. */
  const release = () => {
    child.stdin?.destroy()
    child.stdout?.destroy()
    child.stderr?.destroy()
  }
  child.on('exit', () => {
    clearTimeout(killing)
    if (asked) release()
  })
  return (signal) => {
    asked = true
    if (child.exitCode !== null || child.signalCode !== null) {
      release()
      return
    }
    child.kill(signal)
    killing ??= setTimeout(() => child.kill('SIGKILL'), grace)
  }
}

/**
 * Throws when the tool was asked to stop.
 * @throws {Interrupted} When it was.
 */
export function throwIfStopped(): void {
  if (stopSignal) throw new Interrupted(stopSignal)
}

/**
 * The exit code for an error that ended a tool: 128 and the signal's number when it was stopped
 * (130 for Ctrl-C), as a shell reports it, else 1.
 * @param error - The error.
 * @returns The exit code.
 */
export function exitCodeOf(error: unknown): number {
  return error instanceof Interrupted
    ? 128 + constants.signals[error.signal]
    : 1
}

/** How to run a command. */
export interface RunOptions {
  /** The folder to run it in. */
  readonly cwd?: string
  /** More environment values. */
  readonly env?: Readonly<Record<string, string>>
  /** Shows what it says as it runs (a build), instead of keeping it. */
  readonly show?: boolean
  /** Runs it even when the tool was asked to stop: to put things back. */
  readonly cleanup?: boolean
  /** What to give it on its standard input (nothing when not given). */
  readonly input?: string
  /**
   * Stops it (SIGTERM) when it aborts, and then fails with its reason: a wait's limit
   * (waitFor).
   */
  readonly signal?: AbortSignal
  /**
   * How long it is given to end once asked to stop (by the tool being stopped, or by its signal),
   * in milliseconds, before it is killed (SIGKILL). STOP_GRACE when not given.
   */
  readonly grace?: number
}

/** A command that ended with an exit code other than 0. */
export class CommandFailed extends Error {
  /** Its exit code, or undefined when a signal the tool did not send ended it. */
  readonly code: number | undefined

  /**
   * Makes the error.
   * @param command - The command and its arguments.
   * @param code - Its exit code.
   * @param said - The end of what it wrote.
   */
  constructor(command: string, code: number | undefined, said: string) {
    super(`${command} failed${code === undefined ? '' : ` (${code})`}\n${said}`)
    this.name = 'CommandFailed'
    this.code = code
  }
}

/**
 * Runs a command and returns what it writes to its standard output.
 * @param command - The command.
 * @param args - Its arguments.
 * @param options - How to run it.
 * @returns Its standard output (empty when it is shown).
 * @throws {Interrupted} When the tool was asked to stop, before or while it runs (unless it
 *   cleans up).
 * @throws {CommandFailed} When it ends with an exit code other than 0; the error has the last
 *   30 lines it wrote.
 * @throws {unknown} The reason of its signal, when the signal aborts before or while it runs.
 */
export function run(
  command: string,
  args: readonly string[],
  options: RunOptions = {},
): Promise<string> {
  if (!options.cleanup) throwIfStopped()
  const { signal } = options
  return new Promise((resolve, reject) => {
    // Thrown here, it fails the promise.
    signal?.throwIfAborted()
    // Standard input is a pipe only when there is something to give: a command that ends before
    // it reads its input closes the pipe, and writing to it then fails with EPIPE (at once on
    // Linux), which would end the tool as an uncaught error.
    const stdin = options.input === undefined ? 'ignore' : 'pipe'
    const child = spawn(command, args, {
      cwd: options.cwd,
      env: { ...process.env, ...options.env },
      stdio: options.show
        ? [stdin, 'inherit', 'inherit']
        : [stdin, 'pipe', 'pipe'],
    })
    const stop = stopChild(child, options.grace ?? STOP_GRACE)
    // The first interruption stops normal work, but must leave a cleanup command
    // (or a simulator creation that returns the UUID needed for cleanup) running.
    if (!options.cleanup) running.set(child, stop)
    // Stopped when the signal aborts; this fails once it has ended ('close'), as when the tool is
    // stopped, so that it is gone by then.
    const abort = () => stop('SIGTERM')
    signal?.addEventListener('abort', abort, { once: true })
    if (child.stdin) {
      // A command that does not read all it is given is not a failure of the tool: its exit code
      // tells whether it worked.
      child.stdin.on('error', (error: NodeJS.ErrnoException) => {
        if (error.code !== 'EPIPE') reject(error)
      })
      child.stdin.end(options.input)
    }
    const out: Buffer[] = []
    const err: Buffer[] = []
    child.stdout?.on('data', (chunk: Buffer) => out.push(chunk))
    child.stderr?.on('data', (chunk: Buffer) => err.push(chunk))
    child.on('error', (error) => {
      running.delete(child)
      signal?.removeEventListener('abort', abort)
      reject(error)
    })
    child.on('close', (code) => {
      running.delete(child)
      signal?.removeEventListener('abort', abort)
      if (stopSignal && !options.cleanup) {
        reject(new Interrupted(stopSignal))
        return
      }
      if (signal?.aborted) {
        reject(signal.reason)
        return
      }
      const stdout = Buffer.concat(out).toString('utf8')
      if (code === 0) {
        resolve(stdout)
        return
      }
      const said = `${stdout}${Buffer.concat(err).toString('utf8')}`
        .trim()
        .split('\n')
        .slice(-30)
        .join('\n')
      reject(
        new CommandFailed(
          [command, ...args].join(' '),
          code ?? undefined,
          said,
        ),
      )
    })
  })
}

/**
 * Runs a command to put things back, whether or not it succeeds, and even when the tool was
 * asked to stop.
 * @param command - The command.
 * @param args - Its arguments.
 * @param options - How to run it.
 * @returns Whether it succeeded.
 */
export async function runToCleanUp(
  command: string,
  args: readonly string[],
  options: Omit<RunOptions, 'cleanup'> = {},
): Promise<boolean> {
  try {
    await run(command, args, { ...options, cleanup: true })
    return true
  } catch {
    return false
  }
}

/**
 * Runs a command whose exit code is the answer (`git merge-base --is-ancestor`).
 * @param command - The command.
 * @param args - Its arguments.
 * @param options - How to run it.
 * @returns Its exit code.
 * @throws {Interrupted} When the tool was asked to stop.
 * @throws {CommandFailed} When a signal the tool did not send ended it.
 */
export async function exitCode(
  command: string,
  args: readonly string[],
  options: RunOptions = {},
): Promise<number> {
  try {
    await run(command, args, options)
    return 0
  } catch (error) {
    if (error instanceof CommandFailed && error.code !== undefined)
      return error.code
    throw error
  }
}

/**
 * Waits for a time; ends at once when the tool is asked to stop, or when a signal aborts.
 * @param ms - Milliseconds.
 * @param signal - Ends the wait when it aborts.
 * @throws {Interrupted} When the tool was asked to stop.
 * @throws {unknown} The signal's reason, when it aborts.
 */
export async function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  throwIfStopped()
  signal?.throwIfAborted()
  await new Promise<void>((resolve) => {
    const done = () => {
      clearTimeout(timer)
      waking.delete(done)
      signal?.removeEventListener('abort', done)
      resolve()
    }
    const timer = setTimeout(done, ms)
    waking.add(done)
    signal?.addEventListener('abort', done, { once: true })
  })
  throwIfStopped()
  signal?.throwIfAborted()
}

/** How often a wait asks, and for how long, in milliseconds. */
export interface WaitTiming {
  /** The time between an ask that gave no answer and the next. */
  readonly every: number
  /** The time from the start of the wait until the ask that runs then is told to stop. */
  readonly limit: number
}

/** Thrown when what a wait waits for does not come within its limit. */
export class TimedOut extends Error {
  /** What was waited for. */
  readonly what: string
  /** The limit, in milliseconds. */
  readonly limit: number

  /**
   * Makes the error.
   * @param what - What was waited for.
   * @param limit - The limit, in milliseconds.
   */
  constructor(what: string, limit: number) {
    super(`${what} did not come in ${limit / 1000} s`)
    this.name = 'TimedOut'
    this.what = what
    this.limit = limit
  }
}

/**
 * Asks again and again until there is an answer, for up to the limit. At the limit, the ask that
 * runs is told to stop (its signal aborts, which stops the commands it runs with the signal, run's
 * `signal`, within their grace), and the wait fails once the ask has ended: what the ask started
 * has stopped by then, so that the cleaning up that follows (letting go of a lock) does not run
 * beside it. An ask that does not listen for the signal (reading a file) ends at once anyway.
 * - The ask ends with an answer: it is given, even at the limit.
 * - The ask ends with an error: it is thrown as it is (Interrupted when the tool was asked to
 *   stop while the ask ran; the TimedOut of the limit when the ask was stopped by it, unless the
 *   tool was asked to stop too, which comes first).
 * - The ask ends with no answer at the limit: TimedOut.
 * @param what - What is waited for, for the error when it does not come.
 * @param ask - Gives the answer, or undefined while there is none yet. Its signal aborts at the
 *   limit, with the TimedOut the wait fails with as its reason.
 * @param timing - How often to ask and for how long, in milliseconds.
 * @returns The answer.
 * @throws {TimedOut} When no answer comes in time.
 * @throws {Interrupted} When the tool was asked to stop.
 * @throws {unknown} What an ask throws, as it throws it.
 */
export async function waitFor<T>(
  what: string,
  ask: (signal: AbortSignal) => Promise<T | undefined> | T | undefined,
  timing: WaitTiming,
): Promise<T> {
  const limit = new AbortController()
  const timer = setTimeout(
    () => limit.abort(new TimedOut(what, timing.limit)),
    timing.limit,
  )
  try {
    for (;;) {
      let answer: T | undefined
      try {
        answer = await ask(limit.signal)
      } catch (error) {
        // A stop the tool was asked for comes before the limit.
        if (error === limit.signal.reason) throwIfStopped()
        throw error
      }
      if (answer !== undefined) return answer
      // Throws Interrupted, or the TimedOut once the limit has come.
      await sleep(timing.every, limit.signal)
    }
  } finally {
    clearTimeout(timer)
  }
}

/**
 * Runs a tool's main function: listens for the signals, and sets the exit code from what it
 * returns or throws.
 * @param main - The tool.
 */
export function runTool(main: () => Promise<number>): void {
  stopOnSignals()
  main().then(
    (code) => {
      process.exitCode = code
    },
    (error: unknown) => {
      console.error(error instanceof Error ? error.message : error)
      process.exitCode = exitCodeOf(error)
    },
  )
}
