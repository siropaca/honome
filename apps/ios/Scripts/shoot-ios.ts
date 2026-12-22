/**
 * Takes the screenshots of a stage's patterns from the iOS app on the iOS simulators, as
 * shoot.mjs takes them from the spec mock (docs/tech/ios.md "パターンを id で開く方法").
 * Needs a Mac with Xcode; runs on Node's own type stripping, with Node, xcodebuild and xcrun
 * only (no packages). Takes minutes: an agent runs it in the background.
 *
 *   node apps/ios/Scripts/shoot-ios.ts <stage number | stage folder> [id ...] [--no-build]
 *
 * - Each shot of stage.json (mock.groups[].shots[], or only the ids given) is opened in the
 *   development build with the launch argument `-route <path>`, and saved as
 *   docs/stages/<stage>/shots/impl/<id>.jpg at the size of the mock's shot. What a shot asks of
 *   the screen (device, theme, text size) is read by the stage tools' shotSettings (build.mjs),
 *   as the mock's shooter reads it.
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
 * - Before it reads which builds are on a simulator, the tool waits until `simctl listapps`
 *   matches the apps installed on it (APPS_IN_STEP). Right after a boot, simctl answers for some
 *   20 to 45 s from the list as it was before the last installs and removals made just before
 *   the simulator was shut down, as this tool's putting back does: the build to keep would be
 *   looked for in a folder that is gone, or not seen and written over. Getting and reading the
 *   list (`listapps`, `plutil`) that has not ended by the limit is stopped. The folder of the
 *   installed apps is read as it is: one that is there but cannot be read stops the run, as it
 *   does not tell that none is installed.
 * - At the limit of a wait, the command it asks with (the list of apps, a still screen) is stopped
 *   (killed when it has not ended in STOP_GRACE), and the wait fails once it has ended, so that
 *   it is gone before the tool puts things back and lets go of the lock.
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
 *   it (other builds of the app, under other bundle IDs, are taken off first, so that there is
 *   one icon of each name), a UI test (ScreenshotTools.testShowHomeIcon) pages to their icons,
 *   and the UI tests' runner is taken off. The tinted and clear icons are seen on the device.
 * - Afterwards, also when it is stopped (Ctrl-C), the tool puts the simulators back as it found
 *   them: the theme and the text size, the status bar, the home screen's first page, the Duo
 *   closed, the app it opened closed, the UI tests' runner and the builds it installed taken
 *   off, the builds it wrote over or took off put back (from copies in the work folder, with
 *   their data). It boots only one of its temporary simulators at a time.
 */
import { createHash, randomUUID } from 'node:crypto'
import {
  cpSync,
  type Dirent,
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
import { basename, dirname, join, resolve } from 'node:path'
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
  TimedOut,
  type WaitTiming,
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

/** The text sizes of the spec mock (TEXT_SIZES) as `simctl ui content_size` names them. */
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

/** The path of the spec mock's shot of the home screen. */
export const HOME_ROUTE = '/app-icon'

/** How often the screen is looked at for it to settle, for how long, and how many the same. */
export const SETTLE = { every: 300, limit: 60_000, same: 3 } as const

/** How often the mark of the pattern shown is looked for, and for how long. */
const MARK = { every: 100, limit: 60_000 } as const

/**
 * How often a simulator's list of apps is compared with the apps installed on it, and for how
 * long, before its builds are read (appsOutOfStep). The list was seen to lag for up to 45 s
 * after a boot.
 */
const APPS_IN_STEP = { every: 1000, limit: 120_000 } as const

/**
 * The mark of the pattern shown, in the app's data container (PatternMark in HONOMEInternal,
 * in the folder of AppFiles).
 */
const MARK_FILE = 'Library/Application Support/HONOME/PatternShown.txt'

/** The folder of the tool's lock and work folders, shared by every checkout. */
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
 * @param work - This checkout's work folder.
 * @param options - Whether the app of every day is needed, and whether to build at all.
 * @returns The built products and the build's number and commit.
 * @throws {Error} When a product is missing.
 */
async function build(
  work: string,
  options: { readonly production: boolean; readonly build: boolean },
): Promise<Built> {
  const derived = join(work, 'DerivedData')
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

/** A simulator as `simctl list devices -j` writes it. */
interface Device {
  readonly udid: string
  readonly name: string
  readonly state: string
  readonly isAvailable: boolean
  readonly deviceTypeIdentifier?: string
  readonly temporary?: boolean
  /** Its data folder, which holds the installed apps' bundles (Containers/Bundle/Application). */
  readonly dataPath: string
}

/**
 * Creates an isolated simulator on the chosen Xcode's iOS simulator runtime.
 * @param kind - The kind of simulator.
 * @param ios - The version of the simulator SDK.
 * @returns The simulator.
 * @throws {Error} When the Xcode has no runtime of that iOS for the device type.
 */
async function findSimulator(
  kind: SimulatorKind,
  ios: string,
): Promise<Device> {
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
  const name = `${wanted.name} Shot ${randomUUID().slice(0, 8)}`
  console.log(`making the simulator ${name} (iOS ${ios})`)
  const udid = (await simctl(['create', name, type, runtime.identifier])).trim()
  const made = (await listedDevices(runtime.identifier)).find(
    (d) => d.udid === udid,
  )
  if (!made) throw new Error(`the simulator ${wanted.name} made is not listed`)
  return { ...made, temporary: true }
}

/**
 * The simulators of a runtime.
 * @param runtime - The runtime's identifier.
 * @returns Its simulators, as `simctl list devices -j` writes them.
 */
async function listedDevices(runtime: string): Promise<Device[]> {
  const { devices } = JSON.parse(await simctl(['list', 'devices', '-j'])) as {
    devices: Record<string, Device[]>
  }
  return devices[runtime] ?? []
}

/** A build of the app that was on a simulator before the run wrote over it or took it off. */
interface KeptApp {
  /** Its bundle ID. */
  readonly id: string
  /** A copy of its .app, to install again. */
  readonly app: string
  /**
   * A copy of its data, when the run took it off: taking an app off removes its data, writing
   * another build over it keeps them.
   */
  readonly data: string | undefined
}

/** A simulator the run uses, and what to put back on it afterwards. */
interface Simulator {
  readonly kind: SimulatorKind
  readonly udid: string
  readonly name: string
  /** Its data folder (Device.dataPath). */
  readonly dataPath: string
  /** Whether the run booted it. */
  readonly booted: boolean
  readonly temporary: boolean
  /** The theme and the text size it had, as `simctl ui` reads them. */
  appearance?: string
  contentSize?: string
  /** The builds of the app the run wrote over or took off, kept to put back. */
  readonly kept: KeptApp[]
  /** The builds of the app the run installed. */
  readonly installed: Set<string>
  statusBarSet: boolean
  /** The Duo's form the run left it in. */
  posture?: Posture
  /** Whether the run paged the home screen. */
  homePaged: boolean
  /** Whether the UI tests' runner was put on it. */
  ranTests: boolean
}

/** What a run holds. */
interface Run {
  readonly work: string
  readonly built: Built
  readonly imageTool: string
  readonly ios: string
  readonly simulators: Map<SimulatorKind, Simulator>
}

/** An app on a simulator, as `simctl listapps` writes it. */
export interface ListedApp {
  readonly CFBundleName?: string
  readonly CFBundleDisplayName?: string
  /** `User` for an installed app; the OS's own are `System`. */
  readonly ApplicationType?: string
  /** Its .app. */
  readonly Path?: string
}

/**
 * The apps on a simulator.
 * @param udid - The simulator.
 * @param signal - Stops the commands that read them when it aborts (a wait's limit).
 * @returns The apps by bundle ID.
 */
async function installedApps(
  udid: string,
  signal?: AbortSignal,
): Promise<Record<string, ListedApp>> {
  const listed = await simctl(['listapps', udid], { signal })
  return JSON.parse(
    await run('plutil', ['-convert', 'json', '-o', '-', '-'], {
      input: listed,
      signal,
    }),
  ) as Record<string, ListedApp>
}

/**
 * Tells how a simulator's list of apps differs from the apps installed on it. Right after a
 * boot, `simctl listapps` and `simctl get_app_container` answer from the list as it was before
 * the last installs and removals made just before the simulator was shut down, until the
 * simulator has looked at its apps again (some 20 to 45 s): a build written over is listed in
 * its old folder, which is gone; a build taken off is still listed; a build put on is not listed
 * yet.
 * @param listed - The apps, as `simctl listapps` writes them.
 * @param installed - The .app of each installed app, in the simulator's
 *   Containers/Bundle/Application (installedBundles).
 * @returns What differs, or undefined when the list matches.
 */
export function appsOutOfStep(
  listed: Readonly<Record<string, ListedApp>>,
  installed: readonly string[],
): string | undefined {
  const there = new Set(installed.map((app) => resolve(app)))
  const listedPaths = new Set<string>()
  for (const [id, app] of Object.entries(listed)) {
    if (app.ApplicationType !== 'User' || !app.Path) continue
    const path = resolve(app.Path)
    listedPaths.add(path)
    if (!there.has(path))
      return `${id} is listed at ${path}, which is not there`
  }
  const unlisted = [...there].find((app) => !listedPaths.has(app))
  return unlisted === undefined ? undefined : `${unlisted} is not listed`
}

/**
 * The entries of a folder, or none when it is not there (ENOENT). Any other failure to read it
 * (no right to look into it) is thrown, as it does not tell that the folder is empty.
 * `existsSync` cannot tell the two apart: it says false for both.
 * @param folder - The folder.
 * @returns Its entries.
 * @throws {Error} When it is there but cannot be read.
 */
function entriesOf(folder: string): Dirent[] {
  try {
    return readdirSync(folder, { withFileTypes: true })
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return []
    throw error
  }
}

/**
 * The .app of each app installed on a simulator, from its folder of the installed apps' bundles.
 * A folder that is not there has none: a simulator that never had an app installed has not made
 * it, and an app's folder taken off while it is read is no longer installed.
 * @param dataPath - The simulator's data folder.
 * @returns The .app paths.
 * @throws {Error} When a folder that is there cannot be read: counting it as empty would let a
 *   stale list match and a build be written over unkept.
 */
export function installedBundles(dataPath: string): string[] {
  const folder = join(dataPath, 'Containers/Bundle/Application')
  return entriesOf(folder)
    .filter((entry) => entry.isDirectory())
    .flatMap((entry) =>
      entriesOf(join(folder, entry.name))
        .filter((app) => app.name.endsWith('.app'))
        .map((app) => join(folder, entry.name, app.name)),
    )
}

/**
 * Waits until a simulator lists its apps as they are installed (appsOutOfStep), so that what the
 * run reads of its builds is so.
 * @param sim - The simulator: its name, and its data folder (Device.dataPath).
 * @param listApps - Lists its apps, as `simctl listapps` writes them (installedApps); what it
 *   runs is to stop when the signal aborts, at the limit.
 * @param timing - How often to compare, and for how long.
 * @throws {Error} When the list still differs at the limit, or getting and reading it does not
 *   end by then.
 * @throws {Interrupted} When the tool was asked to stop.
 * @throws {unknown} What listing the apps or reading their folder throws, as it throws it.
 */
export async function waitForAppsInStep(
  sim: { readonly name: string; readonly dataPath: string },
  listApps: (
    signal: AbortSignal,
  ) => Promise<Readonly<Record<string, ListedApp>>>,
  timing: WaitTiming = APPS_IN_STEP,
): Promise<void> {
  /** What differed when the list was last compared; undefined while none was. */
  let differs: string | undefined
  /**
   * Whether the list is being got and read (simctl listapps, plutil): the limit that comes then
   * tells that it did not come by then, not that an earlier list differed.
   */
  let listing = false
  let told = false
  try {
    await waitFor(
      `${sim.name} listing its apps as they are`,
      async (signal) => {
        listing = true
        const listed = await listApps(signal)
        listing = false
        differs = appsOutOfStep(listed, installedBundles(sim.dataPath))
        if (differs === undefined) return true
        if (!told)
          console.log(
            `waiting for ${sim.name} to list its apps as they are (${differs})`,
          )
        told = true
        return undefined
      },
      timing,
    )
  } catch (error) {
    if (!(error instanceof TimedOut)) throw error
    const seconds = timing.limit / 1000
    throw new Error(
      `${
        listing
          ? `${sim.name}: getting and reading its list of apps did not end in ${seconds} s${differs === undefined ? '' : ` (the list before differed: ${differs})`}`
          : `${sim.name} still lists its apps otherwise than they are installed after ${seconds} s (${differs})`
      }, so the builds on it cannot be kept and put back. Open it in Simulator, wait until its home screen shows, and run again`,
      { cause: error },
    )
  }
}

/**
 * Boots a simulator when it is not running, reads what to put back on it, and sets its status
 * bar and the development build on it.
 * @param state - The run.
 * @param kind - The kind of simulator.
 * @returns The simulator.
 */
async function prepare(state: Run, kind: SimulatorKind): Promise<Simulator> {
  const known = state.simulators.get(kind)
  if (known) return known
  for (const previous of state.simulators.values()) {
    await putBack(state, previous)
    state.simulators.delete(previous.kind)
  }
  const found = await findSimulator(kind, state.ios)
  const booted = found.state !== 'Booted'
  const sim: Simulator = {
    kind,
    udid: found.udid,
    name: found.name,
    dataPath: found.dataPath,
    booted,
    temporary: found.temporary ?? false,
    kept: [],
    installed: new Set(),
    statusBarSet: false,
    homePaged: false,
    ranTests: false,
  }
  // Held before anything is changed, so that it is put back whatever happens next.
  state.simulators.set(kind, sim)
  if (booted) {
    console.log(`booting ${sim.name}`)
    await simctl(['boot', sim.udid])
  }
  await simctl(['bootstatus', sim.udid, '-b'])
  await waitForAppsInStep(sim, (signal) => installedApps(sim.udid, signal))
  sim.appearance = (await simctl(['ui', sim.udid, 'appearance'])).trim()
  sim.contentSize = (await simctl(['ui', sim.udid, 'content_size'])).trim()
  sim.statusBarSet = true
  await simctl(['status_bar', sim.udid, 'override', ...STATUS_BAR])
  await installOurs(
    state,
    sim,
    state.built.developmentId,
    state.built.development,
  )
  return sim
}

/**
 * Installs a build of this run, after keeping the build it writes over, if there is one.
 * @param state - The run.
 * @param sim - The simulator.
 * @param id - The build's bundle ID.
 * @param app - The build's .app.
 */
async function installOurs(
  state: Run,
  sim: Simulator,
  id: string,
  app: string,
): Promise<void> {
  if (
    !sim.installed.has(id) &&
    Object.hasOwn(await installedApps(sim.udid), id)
  )
    await keepApp(state, sim, id, false)
  sim.installed.add(id)
  await simctl(['install', sim.udid, app])
}

/**
 * Copies a build of the app on a simulator into the work folder, to put it back after the run.
 * @param state - The run.
 * @param sim - The simulator.
 * @param id - The build's bundle ID.
 * @param withData - Whether to copy its data too (when the run takes it off).
 */
async function keepApp(
  state: Run,
  sim: Simulator,
  id: string,
  withData: boolean,
): Promise<void> {
  const folder = join(keptFolder(state, sim), id)
  rmSync(folder, { recursive: true, force: true })
  mkdirSync(folder, { recursive: true })
  const source = (
    await simctl(['get_app_container', sim.udid, id, 'app'])
  ).trim()
  const app = join(folder, basename(source))
  cpSync(source, app, { recursive: true, verbatimSymlinks: true })
  let data: string | undefined
  if (withData) {
    data = join(folder, 'data')
    const container = (
      await simctl(['get_app_container', sim.udid, id, 'data'])
    ).trim()
    cpSync(container, data, { recursive: true, verbatimSymlinks: true })
  }
  sim.kept.push({ id, app, data })
}

/**
 * The folder of the builds kept from a simulator.
 * @param state - The run.
 * @param sim - The simulator.
 * @returns Its path, in the work folder.
 */
function keptFolder(state: Run, sim: Simulator): string {
  return join(state.work, 'kept', sim.udid)
}

/**
 * Installs a kept build again, and puts its data back when the run took it off.
 * @param sim - The simulator.
 * @param kept - The build.
 * @returns Whether it is back.
 */
async function putAppBack(sim: Simulator, kept: KeptApp): Promise<boolean> {
  if (!(await runToCleanUp('xcrun', ['simctl', 'install', sim.udid, kept.app])))
    return false
  if (!kept.data) return true
  const container = (
    await run(
      'xcrun',
      ['simctl', 'get_app_container', sim.udid, kept.id, 'data'],
      {
        cleanup: true,
      },
    )
  ).trim()
  for (const entry of readdirSync(container))
    rmSync(join(container, entry), { recursive: true, force: true })
  cpSync(kept.data, container, { recursive: true, verbatimSymlinks: true })
  return true
}

/**
 * Runs one of the UI tests of ScreenshotTools on a simulator.
 * @param state - The run.
 * @param sim - The simulator.
 * @param test - The test's name.
 * @param values - The environment values it reads (without TEST_RUNNER_).
 * @param cleanup - Whether it puts things back (runs even when the tool was asked to stop).
 */
async function runUiTool(
  state: Run,
  sim: Simulator,
  test: string,
  values: Readonly<Record<string, string>>,
  cleanup = false,
): Promise<void> {
  const result = join(state.work, `${test}.xcresult`)
  rmSync(result, { recursive: true, force: true })
  sim.ranTests = true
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
      cleanup,
      env: Object.fromEntries(
        Object.entries(values).map(([k, v]) => [`TEST_RUNNER_${k}`, v]),
      ),
    },
  )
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
 * Takes off the simulator the other builds of the app: those under other bundle IDs (made from
 * another checkout, signed or not) whose name is that of a build of this run. Otherwise the home
 * screen has two icons of a name, and the UI test finds two.
 * @param state - The run.
 * @param sim - The simulator.
 */
async function takeOffOtherBuilds(state: Run, sim: Simulator): Promise<void> {
  const { built } = state
  const builds = [built.development, built.production, built.runner].filter(
    (app) => app !== undefined,
  )
  const ours = await Promise.all(
    builds.map((app) => infoValue(app, 'CFBundleIdentifier')),
  )
  const names = new Set(
    await Promise.all(builds.map((app) => infoValue(app, 'CFBundleName'))),
  )
  const apps = await installedApps(sim.udid)
  for (const [id, app] of Object.entries(apps)) {
    if (ours.includes(id) || !app.CFBundleName || !names.has(app.CFBundleName))
      continue
    console.log(
      `taking ${id} (${app.CFBundleDisplayName}) off ${sim.name} until the run ends`,
    )
    await keepApp(state, sim, id, true)
    await simctl(['uninstall', sim.udid, id])
  }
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
  await takeOffOtherBuilds(state, sim)
  await installOurs(state, sim, built.productionId, built.production)
  // Opening each app once takes the mark of a new app off its icon.
  for (const id of [built.productionId, built.developmentId]) {
    await simctl(['launch', sim.udid, id])
    await sleep(1500)
    await simctl(['terminate', sim.udid, id])
  }
  sim.homePaged = true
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
    '-route',
    shot.path,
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
  const screens =
    planned.shot.route === HOME_ROUTE
      ? await homeScreens(state, sim, file)
      : [await patternScreen(state, sim, planned, file)]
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
 * Puts a simulator back as the run found it. Each step is tried apart, so that one that fails
 * does not keep the others from running; what failed is told.
 * @param state - The run.
 * @param sim - The simulator.
 */
async function putBack(state: Run, sim: Simulator): Promise<void> {
  const failed: string[] = []
  /**
   * Tries one step.
   * @param what - The step, for the warning.
   * @param step - The step.
   */
  const attempt = async (what: string, step: () => Promise<unknown>) => {
    try {
      if ((await step()) === false) failed.push(what)
    } catch {
      failed.push(what)
    }
  }
  const { udid } = sim
  if (sim.homePaged)
    await attempt('go back to the first page of the home screen', () =>
      runUiTool(
        state,
        sim,
        'testShowFirstHomePage',
        { HONOME_FIRST_HOME_PAGE: '1' },
        true,
      ),
    )
  if (sim.posture !== undefined && sim.posture !== 'closed')
    await attempt('close the Duo', () =>
      runUiTool(
        state,
        sim,
        'testSetPosture',
        { HONOME_POSTURE: 'closed' },
        true,
      ),
    )
  if (sim.ranTests)
    await runToCleanUp('xcrun', [
      'simctl',
      'uninstall',
      udid,
      state.built.runnerId,
    ])
  // The app the run opened last is still open; it may not be running, so failing is no matter.
  for (const id of sim.installed)
    await runToCleanUp('xcrun', ['simctl', 'terminate', udid, id])
  for (const id of sim.installed)
    if (!sim.kept.some((k) => k.id === id))
      await attempt(`take ${id} off`, () =>
        runToCleanUp('xcrun', ['simctl', 'uninstall', udid, id]),
      )
  let keptBack = true
  for (const kept of sim.kept) {
    if (await putAppBack(sim, kept).catch(() => false)) continue
    keptBack = false
    failed.push(`put ${kept.id} back`)
  }
  if (keptBack) rmSync(keptFolder(state, sim), { recursive: true, force: true })
  if (sim.appearance === 'light' || sim.appearance === 'dark') {
    const appearance = sim.appearance
    await attempt(`set the theme back to ${appearance}`, () =>
      runToCleanUp('xcrun', ['simctl', 'ui', udid, 'appearance', appearance]),
    )
  }
  const contentSize = sim.contentSize
  if (contentSize && Object.values(CONTENT_SIZES).includes(contentSize))
    await attempt(`set the text size back to ${contentSize}`, () =>
      runToCleanUp('xcrun', [
        'simctl',
        'ui',
        udid,
        'content_size',
        contentSize,
      ]),
    )
  if (sim.statusBarSet)
    await attempt('clear the status bar', () =>
      runToCleanUp('xcrun', ['simctl', 'status_bar', udid, 'clear']),
    )
  if (sim.booted)
    await attempt('shut it down', () =>
      runToCleanUp('xcrun', ['simctl', 'shutdown', udid]),
    )
  if (sim.temporary && !failed.length)
    await attempt('delete the temporary simulator', () =>
      runToCleanUp('xcrun', ['simctl', 'delete', udid]),
    )
  if (failed.length)
    console.warn(
      `${sim.name}: could not ${failed.join(', ')}${keptBack ? '' : ` (the builds taken off are kept in ${keptFolder(state, sim)})`}`,
    )
}

/**
 * Runs the tool.
 * @param argv - The command line arguments.
 * @returns The exit code.
 */
async function main(argv: readonly string[]): Promise<number> {
  const args = parseShootArgs(argv, { flags: ['--no-build'] })
  const dir = stageDir(args.stage)
  const stage = readStage(dir)
  const excluded = Object.keys(stage.impl?.skip ?? {})
  const requestedSkip = args.ids.find((id) => excluded.includes(id))
  if (requestedSkip)
    throw new Error(`iOS screenshot excluded for "${requestedSkip}"`)
  const plan = planShots(
    pickShots(stage, args.ids).filter((shot) => !excluded.includes(shot.id)),
  )
  const lock = join(toolFolder, 'lock')
  takeLock(lock)
  try {
    const key = createHash('sha1').update(repoRoot).digest('hex').slice(0, 10)
    const work = join(toolFolder, key)
    mkdirSync(work, { recursive: true })
    const built = await build(work, {
      production: plan.some((p) => p.shot.route === HOME_ROUTE),
      build: !args.flags.includes('--no-build'),
    })
    const state: Run = {
      work,
      built,
      imageTool: await imageTool(work),
      ios: await sdkVersion('iphonesimulator'),
      simulators: new Map(),
    }
    const outDir = join(dir, 'shots', 'impl')
    mkdirSync(outDir, { recursive: true })
    try {
      for (const planned of plan) {
        await shootOne(state, planned, join(outDir, `${planned.shot.id}.jpg`))
        console.log(`shots/impl/${planned.shot.id}.jpg`)
      }
    } finally {
      for (const sim of state.simulators.values()) await putBack(state, sim)
    }
    console.log(
      `impl.commit ${built.commit.replace(/^(\w{7})\w*/, '$1')}, impl.build ${built.number}`,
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
