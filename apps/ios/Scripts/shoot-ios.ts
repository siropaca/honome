/**
 * Takes screenshots of a stage's patterns from the iOS app on the iOS simulators.
 * Needs a Mac with Xcode; runs on Node's own type stripping, with Node, xcodebuild and xcrun
 * only (no packages). Takes minutes: an agent runs it in the background.
 *
 *   node apps/ios/Scripts/shoot-ios.ts <stage number | stage folder> [id ...] [--to mock|impl] [--no-build]
 *
 * - Each shot of stage.json (mock.groups[].shots[], or only the ids given) is opened in the
 *   development build with the launch argument `-route <path>` (and `-route-stage` from stage 6 on), and saved as
 *   docs/stages/<stage>/shots/<to>/<id>.jpg. The default is impl. Use --to mock for
 *   design screenshots. The device, theme and text size come from shotSettings (build.mjs).
 * - The app is built from this checkout in the Release configuration of the development
 *   destination (only the development builds read `-route`), for the simulator, unsigned.
 *   --no-build takes this checkout's last build again.
 * - One run at a time: the simulators are shared by every checkout and session, so the tool
 *   takes a lock in the temporary folder (not in the checkout) and refuses to start while a
 *   running tool holds it.
 * - The simulators are named HONOME … and run the iOS of the chosen Xcode's simulator SDK; one
 *   is created for each device type and deleted afterwards. The theme and text size are set on the
 *   simulator itself (`simctl ui`), so that the OS's parts follow them too. The status bar shows
 *   9:41, a full battery not charging, and no carrier name.
 * - At the limit of a wait, the command it asks with (a still screen) is stopped
 *   (killed when it has not ended in STOP_GRACE), and the wait fails once it has ended, so that
 *   it is gone before the tool deletes the simulator and lets go of the lock.
 * - The iPhone Duo is folded by a UI test (ScreenshotTools.testSetPosture), as `simctl` has no
 *   command for it: closed for duo-outer (the outer screen), open on its side for duo-open,
 *   open as a book for duo-book (the inner screen).
 * - The app opened by `-route` does not move, and writes the mark of the pattern shown
 *   (PatternShown.txt) after its first frame. The tool removes the mark before it opens the
 *   app, waits for it, and then for three screenshots in a row to be the same: the launch
 *   screen shows the lockup of the logo on the paper, as `/launch` does, and cannot be told
 *   from the pattern by its pixels. Neither coming within 60 s fails the run, as does the app
 *   ending.
 * - The path /app-icon is the home screen, in light above and dark below: both builds are put on
 *   it, a UI test (ScreenshotTools.testShowHomeIcon) pages to their icons,
 *   and the UI tests' runner is taken off. The tinted and clear icons are seen on the device.
 * - The tool creates its own simulator, boots one at a time, and deletes it even if it is
 *   stopped (Ctrl-C). It does not change any existing simulator.
 */
import { createHash, randomUUID } from 'node:crypto'
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import {
  DEVICES,
  parseShootArgs,
  pickShots,
  readStage,
  SCALE,
  type ShotSettings,
  stageDir,
} from '../../../.claude/skills/stage-flow/scripts/build.mjs'
import {
  CommandFailed,
  run,
  runToCleanUp,
  runTool,
  sleep,
  waitFor,
} from './lib/run.ts'
import { infoValue, isAlive, sdkVersion, simctl } from './lib/xcrun.ts'

/** The root of this checkout. */
const repoRoot = resolve(import.meta.dirname, '../../..')
/** The folder of the iOS app. */
const iosDir = join(repoRoot, 'apps/ios')

/** A kind of simulator the shots are taken on. */
export type SimulatorKind = 'phone' | 'pro' | 'max' | 'se' | 'duo'

/**
 * The simulator of each kind: its name and its device type. The names carry HONOME so that the
 * tool never takes another simulator.
 */
export const SIMULATORS: Readonly<
  Record<SimulatorKind, { readonly name: string; readonly type: string }>
> = {
  phone: { name: 'HONOME iPhone 16', type: 'iPhone-16' },
  pro: { name: 'HONOME iPhone 16 Pro', type: 'iPhone-16-Pro' },
  max: { name: 'HONOME iPhone 16 Pro Max', type: 'iPhone-16-Pro-Max' },
  se: { name: 'HONOME iPhone SE', type: 'iPhone-SE-3rd-generation' },
  duo: { name: 'HONOME iPhone Duo', type: 'iPhone-Duo' },
}

/** A way the iPhone Duo is held, as ScreenshotTools.testSetPosture names it. */
export type Posture = 'closed' | 'open' | 'book'

/** How the iPhone Duo is held for a Duo device of a shot, and which screen is taken. */
export interface DuoForm {
  readonly posture: Posture
  /** The screen `simctl io screenshot --display` takes: the outer 1, the inner 3. */
  readonly display: number
}

/** The Duo's form for each Duo device of the shots. */
export const DUO_FORMS: Readonly<Record<string, DuoForm>> = {
  'duo-outer': { posture: 'closed', display: 1 },
  'duo-open': { posture: 'open', display: 3 },
  'duo-book': { posture: 'book', display: 3 },
}

/** The stage manifest's text sizes as `simctl ui content_size` names them. */
export const CONTENT_SIZES: Readonly<Record<string, string>> = {
  xs: 'extra-small',
  s: 'small',
  m: 'medium',
  l: 'large',
  xl: 'extra-large',
  xxl: 'extra-extra-large',
  xxxl: 'extra-extra-extra-large',
  ax1: 'accessibility-medium',
  ax2: 'accessibility-large',
  ax3: 'accessibility-extra-large',
  ax4: 'accessibility-extra-extra-large',
  ax5: 'accessibility-extra-extra-extra-large',
}

/** The status bar of every shot. */
const STATUS_BAR = [
  ['--time', '9:41'],
  ['--dataNetwork', 'wifi'],
  ['--wifiMode', 'active'],
  ['--wifiBars', '3'],
  ['--cellularMode', 'active'],
  ['--cellularBars', '4'],
  ['--operatorName', ''],
  ['--batteryState', 'discharging'],
  ['--batteryLevel', '100'],
].flat()

/** The route for the home screen screenshot. */
export const HOME_ROUTE = '/app-icon'

/** How often the screen is looked at for it to settle, for how long, and how many the same. */
export const SETTLE = { every: 300, limit: 60_000, same: 3 } as const

/** How often the mark of the pattern shown is looked for, and for how long. */
const MARK = { every: 100, limit: 60_000 } as const

/**
 * The mark of the pattern shown, in the app's data container (PatternMark in HONOMEInternal,
 * in the folder of AppFiles).
 */
const MARK_FILE = 'Library/Application Support/HONOME/PatternShown.txt'

/** The simulator lock is shared by every checkout. */
const toolFolder = join(tmpdir(), 'honome-shoot-ios')

/** A shot, with what it asks of the simulator. */
export interface PlannedShot {
  readonly shot: ShotSettings
  readonly kind: SimulatorKind
  readonly form: DuoForm | undefined
  /** The text size, as `simctl ui content_size` names it. */
  readonly contentSize: string
}

/**
 * Whether a text names a kind of simulator.
 * @param text - The text.
 * @returns Whether it does.
 */
function isSimulatorKind(text: string): text is SimulatorKind {
  return Object.hasOwn(SIMULATORS, text)
}

/**
 * The kind of simulator a device of a shot is taken on: the Duo for its three forms.
 * @param device - The device of the shot (a key of DEVICES).
 * @returns The kind of simulator.
 * @throws {Error} When no simulator takes the device.
 */
export function simulatorKind(device: string): SimulatorKind {
  if (Object.hasOwn(DUO_FORMS, device)) return 'duo'
  if (device !== 'duo' && isSimulatorKind(device)) return device
  throw new Error(`no simulator for the device "${device}"`)
}

/**
 * Plans the shots: what each asks of the simulator, and the order they are taken in. The shots
 * of one simulator are taken one after another, and on the Duo those of one form, so that the
 * Duo is folded as few times as it can be; otherwise the order of stage.json is kept.
 * @param shots - The shots, in the order of stage.json.
 * @returns The planned shots, in the order to take them.
 * @throws {Error} When a shot asks for what the simulators cannot give.
 */
export function planShots(shots: readonly ShotSettings[]): PlannedShot[] {
  const planned = shots.map((shot): PlannedShot => {
    const contentSize = CONTENT_SIZES[shot.text]
    if (!contentSize)
      throw new Error(`${shot.id}: no simulator text size for ${shot.text}`)
    const form = DUO_FORMS[shot.device]
    if (form && shot.route === HOME_ROUTE)
      throw new Error(`${shot.id}: the home screen is taken on the iPhone only`)
    return { shot, kind: simulatorKind(shot.device), form, contentSize }
  })
  const kinds = [...new Set(planned.map((p) => p.kind))]
  const postures = [...new Set(planned.map((p) => p.form?.posture ?? ''))]
  return planned.toSorted(
    (a, b) =>
      kinds.indexOf(a.kind) - kinds.indexOf(b.kind) ||
      postures.indexOf(a.form?.posture ?? '') -
        postures.indexOf(b.form?.posture ?? ''),
  )
}

/**
 * Whether the screen has stopped changing: its last screenshots are the same.
 * @param frames - The screenshots, oldest first.
 * @param same - How many of the last must be the same.
 * @returns Whether they are.
 */
export function hasSettled(
  frames: readonly Uint8Array[],
  same: number = SETTLE.same,
): boolean {
  const last = frames.slice(-same)
  const [first] = last
  if (!first || last.length < same) return false
  return last.every((frame) => Buffer.from(first).equals(frame))
}

/**
 * Takes the lock of the simulators, so that two runs (from any checkout or session) do not
 * drive them at once. The lock is a folder holding the pid of the run, moved into place in one
 * step; a lock whose run has ended (it was killed) is taken over.
 * @param folder - The lock's folder.
 * @param pid - This run's process.
 * @param alive - Whether a process runs.
 * @throws {Error} When a running tool holds the lock.
 */
export function takeLock(
  folder: string,
  pid: number = process.pid,
  alive: (pid: number) => boolean = isAlive,
): void {
  mkdirSync(dirname(folder), { recursive: true })
  const staging = `${folder}.${pid}`
  for (let attempt = 0; attempt < 3; attempt++) {
    rmSync(staging, { recursive: true, force: true })
    mkdirSync(staging)
    writeFileSync(join(staging, 'pid'), `${pid}\n`)
    try {
      // A folder that is there and not empty is not replaced: the step either takes the lock
      // or fails.
      renameSync(staging, folder)
      return
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code
      if (code !== 'ENOTEMPTY' && code !== 'EEXIST') throw error
    } finally {
      rmSync(staging, { recursive: true, force: true })
    }
    const holder = lockHolder(folder)
    if (holder !== undefined && alive(holder))
      throw new Error(
        `another run of the tool (pid ${holder}) is using the simulators; wait for it, or end it`,
      )
    // The run that held it ended without letting it go.
    if (lockHolder(folder) === holder)
      rmSync(folder, { recursive: true, force: true })
  }
  throw new Error(`could not take the lock ${folder}`)
}

/**
 * The run that holds a lock.
 * @param folder - The lock's folder.
 * @returns Its pid, or undefined when the lock holds none.
 */
function lockHolder(folder: string): number | undefined {
  try {
    const pid = Number.parseInt(readFileSync(join(folder, 'pid'), 'utf8'), 10)
    return Number.isNaN(pid) ? undefined : pid
  } catch {
    return undefined
  }
}

/**
 * Lets the lock go, if this run holds it.
 * @param folder - The lock's folder.
 * @param pid - This run's process.
 */
export function releaseLock(folder: string, pid: number = process.pid): void {
  if (lockHolder(folder) === pid)
    rmSync(folder, { recursive: true, force: true })
}

/** What the tool built, and what the build says of itself. */
interface Built {
  readonly development: string
  readonly developmentId: string
  readonly production: string | undefined
  readonly productionId: string | undefined
  readonly runner: string
  readonly runnerId: string
  readonly xctestrun: string
  readonly number: string
  readonly commit: string
}

/**
 * Runs git in this checkout.
 * @param args - Its arguments.
 * @returns Its standard output, trimmed.
 */
async function git(args: readonly string[]): Promise<string> {
  return (await run('git', args, { cwd: repoRoot })).trim()
}

/**
 * Builds the development build with the UI tests' runner and, for the home screen, the app of
 * every day, in the Release configuration for the simulator, unsigned.
 * @param options - Whether the app of every day is needed, and whether to build at all.
 * @returns The built products and the build's number and commit.
 * @throws {Error} When a product is missing.
 */
async function build(options: {
  readonly production: boolean
  readonly build: boolean
}): Promise<Built> {
  const derived = process.env.HONOME_SHOT_DERIVED_DATA
    ? resolve(process.env.HONOME_SHOT_DERIVED_DATA)
    : join(repoRoot, 'scratchpad', 'ios-derived-data')
  const products = join(derived, 'Build/Products')
  if (options.build) {
    const number = await git(['rev-list', '--count', 'HEAD'])
    let commit = await git(['rev-parse', 'HEAD'])
    if (await git(['status', '--porcelain', '--', 'apps/ios', 'packages'])) {
      commit = `${commit}-dirty`
      console.warn(
        'apps/ios or packages has changes that are not committed; the shots show them',
      )
    }
    const settings = [
      '-destination',
      'generic/platform=iOS Simulator',
      '-derivedDataPath',
      derived,
      'CODE_SIGNING_ALLOWED=NO',
      `CURRENT_PROJECT_VERSION=${number}`,
      `HONOME_COMMIT=${commit}`,
    ]
    console.log(`building ${number} (${commit}) …`)
    const project = ['-quiet', '-project', 'HONOME.xcodeproj']
    await run(
      'xcodebuild',
      [
        'build-for-testing',
        ...project,
        '-scheme',
        'HONOME Dev',
        '-configuration',
        'Release-Development',
        ...settings,
      ],
      { cwd: iosDir },
    )
    if (options.production)
      await run(
        'xcodebuild',
        [
          'build',
          ...project,
          '-scheme',
          'HONOME',
          '-configuration',
          'Release-Production',
          ...settings,
        ],
        { cwd: iosDir },
      )
  }
  const development = join(
    products,
    'Release-Development-iphonesimulator/HONOME.app',
  )
  const production = join(
    products,
    'Release-Production-iphonesimulator/HONOME.app',
  )
  const runner = join(
    products,
    'Release-Development-iphonesimulator/HONOMEUITests-Runner.app',
  )
  const xctestrun = existsSync(products)
    ? readdirSync(products)
        .filter((f) => f.endsWith('.xctestrun'))
        .map((f) => join(products, f))
        .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0]
    : undefined
  const needed: [string, string | undefined][] = [
    ['the development build', development],
    ['the UI tests', runner],
    ['the UI tests (xctestrun)', xctestrun],
  ]
  if (options.production) needed.push(['the app of every day', production])
  for (const [what, file] of needed) {
    if (!file || !existsSync(file))
      throw new Error(`no build of ${what}; run without --no-build`)
  }
  return {
    development,
    developmentId: await infoValue(development, 'CFBundleIdentifier'),
    production: options.production ? production : undefined,
    productionId: options.production
      ? await infoValue(production, 'CFBundleIdentifier')
      : undefined,
    runner,
    runnerId: await infoValue(runner, 'CFBundleIdentifier'),
    xctestrun: xctestrun ?? '',
    // What the build says of itself, also when an earlier build is taken again.
    number: await infoValue(development, 'CFBundleVersion'),
    commit: await infoValue(development, 'HONOMECommit'),
  }
}

/**
 * Compiles the image tool (shoot-ios-image.swift) into the work folder, when its source changed.
 * @param work - This checkout's work folder.
 * @returns The tool.
 */
async function imageTool(work: string): Promise<string> {
  const source = join(import.meta.dirname, 'shoot-ios-image.swift')
  const key = createHash('sha1')
    .update(readFileSync(source))
    .digest('hex')
    .slice(0, 10)
  const tool = join(work, `shoot-ios-image-${key}`)
  if (!existsSync(tool))
    await run('xcrun', ['swiftc', '-O', '-o', tool, source])
  return tool
}

/** A runtime as `simctl list runtimes -j` writes it. */
interface Runtime {
  readonly identifier: string
  readonly version: string
  readonly platform?: string
  readonly isAvailable: boolean
  readonly supportedDeviceTypes?: readonly { readonly identifier: string }[]
}

/** An isolated simulator owned by this run. */
interface Simulator {
  readonly kind: SimulatorKind
  readonly udid: string
  readonly name: string
  posture?: Posture
}

/**
 * Creates a simulator on the chosen Xcode's iOS runtime.
 * @param kind - The device kind.
 * @param ios - The simulator SDK version.
 * @returns The newly created simulator.
 */
async function createSimulator(
  kind: SimulatorKind,
  ios: string,
): Promise<Simulator> {
  const wanted = SIMULATORS[kind]
  const type = `com.apple.CoreSimulator.SimDeviceType.${wanted.type}`
  const { runtimes } = JSON.parse(await simctl(['list', 'runtimes', '-j'])) as {
    runtimes: Runtime[]
  }
  const runtime = runtimes.find(
    (r) =>
      r.platform === 'iOS' &&
      r.version === ios &&
      r.isAvailable &&
      (r.supportedDeviceTypes?.some((t) => t.identifier === type) ?? true),
  )
  if (!runtime)
    throw new Error(
      `no iOS ${ios} simulator runtime for ${wanted.type} (Xcode → Settings → Components)`,
    )
  const name =
    process.env.HONOME_SHOT_SIMULATOR_NAME ??
    `${wanted.name} Shot ${randomUUID().slice(0, 8)}`
  console.log(`making the simulator ${name} (iOS ${ios})`)
  // Keep the UUID even if the run is stopped while simctl is completing creation.
  const udid = (
    await run('xcrun', ['simctl', 'create', name, type, runtime.identifier], {
      cleanup: true,
    })
  ).trim()
  return { kind, udid, name }
}

/** What a run holds. */
interface Run {
  readonly work: string
  readonly built: Built
  readonly imageTool: string
  readonly ios: string
  readonly borrowedDevice?: string
  readonly simulators: Map<SimulatorKind, Simulator>
}

/**
 * Checks that a caller-owned simulator matches every requested shot before touching it.
 */
async function borrowedDevice(
  plan: readonly PlannedShot[],
): Promise<string | undefined> {
  const udid = process.env.HONOME_SHOT_SIMULATOR
  if (!udid) return undefined
  const { devices } = JSON.parse(await simctl(['list', 'devices', '-j'])) as {
    devices: Record<
      string,
      { udid: string; state: string; deviceTypeIdentifier: string }[]
    >
  }
  const device = Object.values(devices)
    .flat()
    .find((entry) => entry.udid === udid)
  if (
    device?.state !== 'Booted' ||
    plan.some(
      ({ kind }) =>
        device.deviceTypeIdentifier !==
        `com.apple.CoreSimulator.SimDeviceType.${SIMULATORS[kind].type}`,
    )
  ) {
    throw new Error(
      'HONOME_SHOT_SIMULATOR must be booted and match every requested device',
    )
  }
  return udid
}

/**
 * Boots one new simulator and installs the development build on it.
 * @param state - The run.
 * @param kind - The kind of simulator.
 * @returns The simulator.
 */
async function prepare(state: Run, kind: SimulatorKind): Promise<Simulator> {
  const known = state.simulators.get(kind)
  if (known) return known
  for (const previous of state.simulators.values()) {
    await deleteSimulator(previous)
    state.simulators.delete(previous.kind)
  }
  const sim = state.borrowedDevice
    ? { kind, udid: state.borrowedDevice, name: SIMULATORS[kind].name }
    : await createSimulator(kind, state.ios)
  state.simulators.set(kind, sim)
  if (!state.borrowedDevice) {
    console.log(`booting ${sim.name}`)
    await simctl(['boot', sim.udid])
    await simctl(['bootstatus', sim.udid, '-b'])
  }
  await simctl(['status_bar', sim.udid, 'override', ...STATUS_BAR])
  await simctl(['install', sim.udid, state.built.development])
  return sim
}

/**
 * Runs one of the UI tests of ScreenshotTools on a simulator.
 * @param state - The run.
 * @param sim - The simulator.
 * @param test - The test's name.
 * @param values - The environment values it reads (without TEST_RUNNER_).
 * @param screenshot - Optional destination for the screenshot attached by the test.
 */
async function runUiTool(
  state: Run,
  sim: Simulator,
  test: string,
  values: Readonly<Record<string, string>>,
  screenshot?: string,
): Promise<void> {
  const result = join(state.work, `${test}.xcresult`)
  const exported = join(state.work, `${test}-attachments`)
  rmSync(result, { recursive: true, force: true })
  rmSync(exported, { recursive: true, force: true })
  try {
    await run(
      'xcodebuild',
      [
        'test-without-building',
        '-xctestrun',
        state.built.xctestrun,
        '-destination',
        `id=${sim.udid}`,
        `-only-testing:HONOMEUITests/ScreenshotTools/${test}`,
        '-parallel-testing-enabled',
        'NO',
        '-resultBundlePath',
        result,
      ],
      {
        cwd: repoRoot,
        env: Object.fromEntries(
          Object.entries(values).map(([k, v]) => [`TEST_RUNNER_${k}`, v]),
        ),
      },
    )
    if (screenshot) {
      await run('xcrun', [
        'xcresulttool',
        'export',
        'attachments',
        '--path',
        result,
        '--output-path',
        exported,
      ])
      const manifest = JSON.parse(
        readFileSync(join(exported, 'manifest.json'), 'utf8'),
      ) as {
        attachments: {
          suggestedHumanReadableName: string
          exportedFileName: string
        }[]
      }[]
      const capture = manifest
        .flatMap(({ attachments }) => attachments)
        .find(({ suggestedHumanReadableName }) =>
          suggestedHumanReadableName.startsWith('PatternMenu'),
        )
      if (!capture) throw new Error('The native menu screenshot is missing')
      renameSync(join(exported, capture.exportedFileName), screenshot)
    }
  } finally {
    rmSync(result, { recursive: true, force: true })
    rmSync(exported, { recursive: true, force: true })
  }
}

/**
 * Takes a screenshot of a simulator's screen.
 * @param udid - The simulator.
 * @param display - The screen (the Duo's outer 1, inner 3), or the only one.
 * @param file - Where to save it (PNG).
 * @param signal - Stops taking it when it aborts (a wait's limit).
 * @returns The PNG.
 */
async function capture(
  udid: string,
  display: number | undefined,
  file: string,
  signal?: AbortSignal,
): Promise<Buffer> {
  await simctl(
    [
      'io',
      udid,
      'screenshot',
      '--type=png',
      '--mask=ignored',
      ...(display ? [`--display=${display}`] : []),
      file,
    ],
    { signal },
  )
  return readFileSync(file)
}

/**
 * Waits until the screen stops changing, and keeps its screenshot (hasSettled).
 * @param udid - The simulator.
 * @param display - The screen.
 * @param file - Where to save it (PNG).
 * @param wide - The shape expected on the Duo, after the system moves to the named display.
 * @returns The file.
 * @throws {Error} When the screen does not stop changing in time.
 */
async function settledCapture(
  udid: string,
  display: number | undefined,
  file: string,
  wide?: boolean,
): Promise<string> {
  const frames: Buffer[] = []
  return waitFor(
    `a still screen for ${file}`,
    async (signal) => {
      let frame: Buffer
      try {
        frame = await capture(udid, display, file, signal)
      } catch (error) {
        if (
          display === undefined ||
          !(error instanceof CommandFailed) ||
          !/inactive display|display .* not active|failed to create screenshot/i.test(
            error.message,
          )
        )
          throw error
        frames.length = 0
        return undefined
      }
      // PNG stores its pixel width and height in the IHDR chunk after the signature.
      if (
        wide !== undefined &&
        frame.readUInt32BE(16) > frame.readUInt32BE(20) !== wide
      ) {
        frames.length = 0
        return undefined
      }
      frames.push(frame)
      frames.splice(0, frames.length - SETTLE.same)
      return hasSettled(frames) ? file : undefined
    },
    SETTLE,
  )
}

/**
 * Takes the home screen with the app's icons, in light above and dark below.
 * @param state - The run.
 * @param sim - The simulator.
 * @param file - A file of the work folder for a name.
 * @returns The screenshots, light then dark.
 */
async function homeScreens(
  state: Run,
  sim: Simulator,
  file: (name: string) => string,
): Promise<string[]> {
  const { built } = state
  if (!built.production || !built.productionId)
    throw new Error('the app of every day is not built')
  await simctl(['install', sim.udid, built.production])
  // Opening each app once takes the mark of a new app off its icon.
  for (const id of [built.productionId, built.developmentId]) {
    await simctl(['launch', sim.udid, id])
    await sleep(1500)
    await simctl(['terminate', sim.udid, id])
  }
  await runUiTool(state, sim, 'testShowHomeIcon', {
    HONOME_HOME_ICON: await infoValue(built.production, 'CFBundleDisplayName'),
  })
  // The runner of the UI tests puts its own icon on the home screen.
  await simctl(['uninstall', sim.udid, built.runnerId])
  const screens: string[] = []
  for (const theme of ['light', 'dark']) {
    await simctl(['ui', sim.udid, 'appearance', theme])
    screens.push(
      await settledCapture(sim.udid, undefined, file(`home-${theme}.png`)),
    )
  }
  return screens
}

/**
 * Keeps the path used by the pattern marker while selecting the fixture's stage separately.
 */
export function patternLaunchArguments(stage: number, path: string): string[] {
  const args = ['-route', path, '-static-shot']
  if (stage >= 6) args.push('-route-stage', String(stage))
  return args
}

/**
 * Opens a pattern with `-route` and takes its screen, once the app has marked it shown and the
 * screen has stopped changing.
 * @param state - The run.
 * @param sim - The simulator.
 * @param planned - The shot.
 * @param file - A file of the work folder for a name.
 * @returns The screenshot.
 * @throws {Error} When the app ends, the mark does not come, or the screen does not settle.
 */
async function patternScreen(
  state: Run,
  sim: Simulator,
  planned: PlannedShot,
  file: (name: string) => string,
  stage: number,
): Promise<string> {
  const { shot } = planned
  const bundle = state.built.developmentId
  const container = (
    await simctl(['get_app_container', sim.udid, bundle, 'data'])
  ).trim()
  const mark = join(container, MARK_FILE)
  rmSync(mark, { force: true })
  const said = await simctl([
    'launch',
    '--terminate-running-process',
    sim.udid,
    bundle,
    ...patternLaunchArguments(stage, shot.path),
  ])
  const pid = Number(said.trim().split(':').pop())
  const ended = () =>
    new Error(
      `${shot.id}: the app ended on -route ${shot.path} (a path it cannot open?)`,
    )
  const shown = await waitFor(
    `the mark of the pattern shown (${shot.path})`,
    () => {
      if (!isAlive(pid)) throw ended()
      return existsSync(mark) ? readFileSync(mark, 'utf8').trim() : undefined
    },
    MARK,
  )
  if (shown !== shot.path)
    throw new Error(`${shot.id}: the app marked ${shown}, not ${shot.path}`)
  if (shot.wait) await sleep(shot.wait)
  const screen = await settledCapture(
    sim.udid,
    planned.form?.display,
    file('screen.png'),
    planned.form && planned.form.posture === 'book',
  )
  if (!isAlive(pid)) throw ended()
  // The next appearance or text size can lay out the old route again and mark it.
  await simctl(['terminate', sim.udid, bundle])
  return screen
}

/** The OS menu must be opened with a real press before it can be photographed. */
export function stageMenuControls(stage: number, route: string) {
  if (stage === 8) {
    switch (route) {
      case '/days/pick-menu':
      case '/days/pick-evening-menu':
      case '/days/pick-now-menu':
        return { entry: 'record.add', row: 'record.pick' }
      case '/days/pick-evening-add':
        return {
          entry: 'days.review.mealMore',
          submenu: 'record.meal.add',
          row: 'record.pick',
        }
      case '/days/pick-lunch-add':
        return { entry: 'record.meal.add', row: 'record.pick' }
      case '/days/pick-card-menu':
        return { entry: 'days.review.patternDishMore', row: 'record.dish.edit' }
      case '/pick/left-out-menu':
        return { entry: 'pick.more', row: 'pick.leaveOut' }
      case '/pick/similar-menu':
        return { entry: 'pick.more', row: 'record.arrange.apart' }
      default:
        return undefined
    }
  }
  if (stage === 7) {
    switch (route) {
      case '/days/write-from-menu':
        return { entry: 'record.add', row: 'record.write' }
      case '/days/write-sheet-menu':
        return { entry: 'record.meal.add', row: 'record.write' }
      case '/days/write-detail-menu':
        return { entry: 'days.review.mealMore', row: 'record.meal.changePlace' }
      case '/days/write-detail-add':
      case '/days/write-now-add':
        return {
          entry: 'days.review.mealMore',
          submenu: 'record.meal.add',
          row: 'record.write',
        }
      default:
        return undefined
    }
  }
  if (stage !== 6) return undefined
  switch (route) {
    case '/days/detail-menu':
    case '/days/detail-menu-one':
    case '/days/detail-pair-menu':
    case '/days/detail-split-new-menu':
      return { entry: 'days.review.mealMore', row: 'record.meal.changePlace' }
    case '/days/dish-menu':
      return {
        entry: 'days.review.patternDishMore',
        row: 'record.arrange.withOthers',
      }
    case '/days/detail-photos-menu':
      return {
        entry: 'days.review.patternDishMore',
        row: 'record.arrange.apart',
      }
    default:
      return undefined
  }
}

/**
 * Takes one shot.
 * @param state - The run.
 * @param planned - The shot.
 * @param out - The JPEG to write.
 */
async function shootOne(
  state: Run,
  planned: PlannedShot,
  out: string,
  stage: number,
): Promise<void> {
  const sim = await prepare(state, planned.kind)
  const file = (name: string) => join(state.work, `${sim.udid}-${name}`)
  if (planned.form && sim.posture !== planned.form.posture) {
    await runUiTool(state, sim, 'testSetPosture', {
      HONOME_POSTURE: planned.form.posture,
    })
    sim.posture = planned.form.posture
  }
  await simctl(['ui', sim.udid, 'appearance', planned.shot.theme])
  await simctl(['ui', sim.udid, 'content_size', planned.contentSize])
  const menu = stageMenuControls(stage, planned.shot.route)
  let screens: string[]
  if (menu) {
    const capture = file('screen.png')
    await runUiTool(
      state,
      sim,
      'testShowPatternMenu',
      {
        HONOME_MENU_ROUTE: planned.shot.path,
        HONOME_MENU_STAGE: String(stage),
        ...(menu.submenu ? { HONOME_MENU_SUBMENU: menu.submenu } : {}),
        HONOME_MENU_ENTRY: menu.entry,
        HONOME_MENU_ROW: menu.row,
      },
      capture,
    )
    screens = [capture]
  } else {
    screens =
      planned.shot.route === HOME_ROUTE
        ? await homeScreens(state, sim, file)
        : [await patternScreen(state, sim, planned, file, stage)]
  }
  const size = DEVICES[planned.shot.device]
  if (!size) throw new Error(`${planned.shot.id}: no size for its device`)
  await run(state.imageTool, [
    out,
    String(size.width * SCALE),
    String(size.height * SCALE),
    ...screens,
  ])
}

/**
 * Removes the simulator owned by this run, even after cancellation or a failed boot.
 * @param sim - The simulator created for this run.
 */
async function deleteSimulator(sim: Simulator): Promise<void> {
  await runToCleanUp('xcrun', ['simctl', 'shutdown', sim.udid])
  if (!(await runToCleanUp('xcrun', ['simctl', 'delete', sim.udid])))
    throw new Error(`${sim.name}: could not delete the temporary simulator`)
}

/**
 * Runs the tool.
 * @param argv - The command line arguments.
 * @returns The exit code.
 */
async function main(argv: readonly string[]): Promise<number> {
  const args = parseShootArgs(argv, {
    values: ['--to'],
    flags: ['--no-build'],
  })
  const destination = args.values['--to'] ?? 'impl'
  if (destination !== 'mock' && destination !== 'impl')
    throw new Error('--to must be mock or impl')
  const dir = stageDir(args.stage)
  const stage = readStage(dir)
  const excluded =
    destination === 'impl' ? Object.keys(stage.impl?.skip ?? {}) : []
  const requestedSkip = args.ids.find((id) => excluded.includes(id))
  if (requestedSkip)
    throw new Error(`iOS screenshot excluded for "${requestedSkip}"`)
  const plan = planShots(
    pickShots(stage, args.ids).filter((shot) => !excluded.includes(shot.id)),
  )
  const device = await borrowedDevice(plan)
  const lock = join(toolFolder, 'lock')
  takeLock(lock)
  try {
    const key = createHash('sha1').update(repoRoot).digest('hex').slice(0, 10)
    const work = join(repoRoot, 'scratchpad', 'shoot-ios', key)
    mkdirSync(work, { recursive: true })
    const built = await build({
      production: plan.some((p) => p.shot.route === HOME_ROUTE),
      build: !args.flags.includes('--no-build'),
    })
    const state: Run = {
      work,
      built,
      imageTool: await imageTool(work),
      ios: await sdkVersion('iphonesimulator'),
      borrowedDevice: device,
      simulators: new Map(),
    }
    const outDir =
      process.env.HONOME_SHOT_OUTPUT ?? join(dir, 'shots', destination)
    mkdirSync(outDir, { recursive: true })
    try {
      for (const planned of plan) {
        await shootOne(
          state,
          planned,
          join(outDir, `${planned.shot.id}.jpg`),
          stage.stage,
        )
        console.log(`shots/${destination}/${planned.shot.id}.jpg`)
      }
    } finally {
      if (!device) {
        for (const sim of state.simulators.values()) await deleteSimulator(sim)
      }
    }
    const commit = built.commit.replace(/^(\w{7})\w*/, '$1')
    console.log(
      destination === 'mock'
        ? `mock.commit ${commit}`
        : `impl.commit ${commit}, impl.build ${built.number}`,
    )
    return 0
  } finally {
    releaseLock(lock)
  }
}

if (
  process.argv[1] &&
  resolve(process.argv[1]) === resolve(import.meta.filename)
)
  runTool(() => main(process.argv.slice(2)))
