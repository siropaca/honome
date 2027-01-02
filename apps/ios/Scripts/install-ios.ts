/**
 * Makes a build of the iOS app from a commit and installs it on the maker's iPhones
 * (docs/tech/ios.md "版を作って入れる道具"). Runs on Node's own type stripping, with no
 * dependencies; needs a Mac with Xcode.
 *
 *   node apps/ios/Scripts/install-ios.ts <daily | dev> <device> [<device> ...] [--commit <ref>]
 *   node apps/ios/Scripts/install-ios.ts <daily | dev> --simulator <name | udid> [...] [--commit <ref>]
 *
 * - daily is the app of every day (Release × Production), dev the development build
 *   (Release × Development). Both sit side by side on one iPhone.
 * - The commit is main's tip unless --commit names another, which must be on main (an ancestor
 *   of main's tip). The build number (CFBundleVersion) is the count of commits up to it, and its
 *   SHA goes into the Info.plist (HONOMECommit). The number only goes up: the tool stops, before
 *   it builds, when the number is lower than that of a build of the kind already kept, and when
 *   the number is kept for another commit (whose crash reports that build's dSYM reads).
 * - A build is made once and installed on every device given. It is archived (`xcodebuild
 *   archive`: the app stripped, with its dSYM, ready for an ipa) from the commit, checked out
 *   with `git worktree` into a folder of its own outside the repository, so that changes in the
 *   working tree, which other sessions share, never get into a build. The folder is removed
 *   afterwards, also when the tool is stopped (Ctrl-C); folders a killed run left are removed
 *   when the tool starts.
 * - Builds are kept in ~/Library/Developer/HONOME/builds/<number>/<kind>/ (<kind>-simulator for
 *   the simulator): each archive in a folder named by the UUID of its binary, which MetricKit's
 *   reports carry (binaryUUID), with its build.json; the kind's own build.json is that of the
 *   archive installed last. A build kept for the same number, kind and commit, made with the
 *   same signing settings, is installed again while its profile is valid and covers every
 *   requested iPhone. When building, Xcode prepares provisioning for iPhones without a
 *   matching local profile. If the archive still omits a device, it is made again once after
 *   provisioning that device. Earlier archives keep the dSYMs of already installed builds.
 * - The device is the iPhone's name, UDID or another identifier `xcrun devicectl` takes
 *   (`xcrun devicectl list devices` lists them). The build is signed with the team of
 *   apps/ios/Config/Local.xcconfig, which git does not hold: it is copied from this checkout or
 *   the main one.
 * - --simulator builds for the simulator, unsigned, installs it there, opens it, and waits until
 *   the app has written this build as the last of its build history: a check of the tool
 *   without an iPhone.
 */
import { createHash, X509Certificate } from 'node:crypto'
import {
  copyFileSync,
  cpSync,
  createReadStream,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { basename, dirname, join, resolve } from 'node:path'
import {
  CommandFailed,
  exitCode,
  Interrupted,
  run,
  runToCleanUp,
  runTool,
  waitFor,
} from './lib/run.ts'
import { binaryUuids, infoValue, isAlive, simctl } from './lib/xcrun.ts'

/** The root of this checkout. */
const repoRoot = resolve(import.meta.dirname, '../../..')

const regionResource = 'Regions/regions.hnr'
const regionPath = `apps/ios/${regionResource}`
const regionPin = 'apps/ios/Scripts/regions/dictionary.sha256'
const filmPath = 'apps/ios/Film'
const filmFiles = [
  'welcome-cards.mp4',
  'welcome-start.heic',
  'welcome-morning.heic',
  'welcome-noon.heic',
  'welcome-night.heic',
  'welcome-table.heic',
]

const daysPhotoFiles = [
  'days-latte.jpg',
  'days-ramen.jpg',
  'days-tea.jpg',
  'days-toast.jpg',
  'days-fruit.jpg',
  'days-yogurt.jpg',
]

/** Where the builds are kept, one folder for each build number. */
export const buildsFolder = join(homedir(), 'Library/Developer/HONOME/builds')

/** The kinds of build: their scheme and configuration. */
export const kinds = {
  daily: {
    scheme: 'HONOME',
    configuration: 'Release-Production',
    bundleIdSuffix: '',
    accountDestination: 'PRODUCTION',
  },
  dev: {
    scheme: 'HONOME Dev',
    configuration: 'Release-Development',
    bundleIdSuffix: '.dev',
    accountDestination: 'DEVELOPMENT',
  },
} as const

/** A kind of build. */
export type Kind = keyof typeof kinds

/** Where a build runs: the iPhone, or the simulator. */
export type Platform = 'iphoneos' | 'iphonesimulator'

/** How long a kept build's signing must still last for it to be installed again. */
export const signingMargin = 24 * 60 * 60 * 1000

/**
 * How long a local profile must still last for a new build to be signed with it. A free team's
 * profile lasts seven days, and the app stops opening when it ends.
 */
export const renewalMargin = 3 * signingMargin

/** What the command line asks for. */
export interface Request {
  readonly kind: Kind
  readonly platform: Platform
  /** The iPhones, or the simulators, to install on. */
  readonly targets: readonly string[]
  readonly commit: string
}

/** The settings of Local.xcconfig that a build is signed and named with. */
export interface Signing {
  readonly team?: string
  readonly bundleIdPrefix?: string
}

/** Account configuration that can change even when the archived commit is the same. */
export interface AccountBuildSettings {
  readonly apiBaseURL: string
  readonly googleClientId: string
  readonly googleRedirectScheme: string
  readonly distribution: string
  readonly devAdminTokenDigest?: string
}

/**
 * Reads the account settings of the selected destination in Local.xcconfig.
 * @param text - The local settings and any overrides.
 * @param kind - The build being installed.
 * @returns The settings used to decide whether to reuse the archive.
 */
export function accountSettingsOf(
  text: string | undefined,
  kind: Kind,
): AccountBuildSettings {
  const destination = kinds[kind].accountDestination
  const settings = xcconfigSettings(text ?? '')
  const token =
    kind === 'dev' ? settings.get('HONOME_DEV_ADMIN_TOKEN') : undefined
  return {
    apiBaseURL: settings.get(`HONOME_API_BASE_URL_${destination}`) ?? '',
    googleClientId:
      settings.get(`HONOME_GOOGLE_CLIENT_ID_${destination}`) ?? '',
    googleRedirectScheme:
      settings.get(`HONOME_GOOGLE_REDIRECT_SCHEME_${destination}`) ?? '',
    distribution: settings.get('HONOME_DISTRIBUTION') || 'direct',
    ...(token
      ? {
          devAdminTokenDigest: createHash('sha256').update(token).digest('hex'),
        }
      : {}),
  }
}

/** Treats every nonempty value other than an explicit false as a testing build. */
export function isUITesting(value: string | undefined): boolean {
  const normalized = value?.trim().toUpperCase() ?? ''
  return !['', 'NO', 'FALSE', '0'].includes(normalized)
}

/** Finds an enabled UI testing setting, including an SDK-specific assignment. */
export function hasUITestingSetting(text: string | undefined): boolean {
  return (text ?? '').split('\n').some((line) => {
    const match = /^\s*HONOME_UI_TESTING(?:\[[^\]]+\])*\s*=(.*)$/.exec(
      line.replace(/\/\/.*$/, ''),
    )
    return isUITesting(match?.[1])
  })
}

/** What is written beside each kept build, to match it with its crash reports. */
export interface BuildRecord {
  readonly number: string
  readonly commit: string
  readonly kind: Kind
  readonly configuration: string
  readonly platform: Platform
  readonly bundleId: string
  /** When it was made. */
  readonly built: string
  /** The UUIDs of the app's binary by architecture, as its dSYM has them (binaryUUID). */
  readonly uuids?: Readonly<Record<string, string>>
  /** The archive, from the folder of the build's kind (`<UUID>/HONOME.xcarchive`). */
  readonly archive?: string
  /** Until when its signing lasts (the provisioning profile's ExpirationDate), on the iPhone. */
  readonly signedUntil?: string
  /** The settings of Local.xcconfig it was made with. Kept on this Mac only, never in git. */
  readonly signing?: Signing
  readonly accountSettings?: AccountBuildSettings
  readonly filmDigest?: string
}

/** A build that is asked for. */
export interface Wanted {
  readonly number: string
  readonly commit: string
  readonly kind: Kind
  readonly platform: Platform
  readonly signing: Signing
  readonly accountSettings?: AccountBuildSettings
  readonly filmDigest?: string
}

/**
 * Reads the command line.
 * @param args - The arguments.
 * @returns What it asks for.
 * @throws {Error} When it cannot be read.
 */
export function parseArgs(args: readonly string[]): Request {
  const usage =
    'usage: install-ios.ts <daily | dev> (<device> ... | --simulator <name | udid> ...) [--commit <ref>]'
  const rest = [...args]
  let commit = 'main'
  let simulator = false
  const words: string[] = []
  while (rest.length > 0) {
    const arg = rest.shift() ?? ''
    if (arg === '--commit') {
      const value = rest.shift()
      if (!value || value.startsWith('-'))
        throw new Error(`--commit needs a value\n${usage}`)
      commit = value
    } else if (arg === '--simulator') {
      simulator = true
    } else if (arg.startsWith('-')) {
      throw new Error(`unknown option ${arg}\n${usage}`)
    } else {
      words.push(arg)
    }
  }
  const [kind, ...targets] = words
  if ((kind !== 'daily' && kind !== 'dev') || targets.length === 0)
    throw new Error(usage)
  return {
    kind,
    platform: simulator ? 'iphonesimulator' : 'iphoneos',
    targets: [...new Set(targets)],
    commit,
  }
}

/**
 * The folder a build is kept in.
 * @param number - The build number.
 * @param kind - The kind of build.
 * @param platform - Where it runs.
 * @param root - The folder of the kept builds.
 * @returns The folder.
 */
export function keptFolder(
  number: string,
  kind: Kind,
  platform: Platform,
  root: string = buildsFolder,
): string {
  const name = platform === 'iphoneos' ? kind : `${kind}-simulator`
  return join(root, number, name)
}

/**
 * Reads the settings of an xcconfig file as Xcode does: `//` starts a comment to the end of the
 * line, and a later setting of a key wins. Settings with a condition (`KEY[sdk=…]`) and
 * includes are left out.
 * @param text - The file's text.
 * @returns The settings.
 */
export function xcconfigSettings(text: string): Map<string, string> {
  const settings = new Map<string, string>()
  for (const line of text.split('\n')) {
    const match = /^\s*([A-Za-z_]\w*)\s*=(.*)$/.exec(
      line.replace(/\/\/.*$/, ''),
    )
    if (match?.[1]) settings.set(match[1], (match[2] ?? '').trim())
  }
  return settings
}

/**
 * Whether the signing settings are filled in, not left as in Local.example.xcconfig.
 * @param text - The text of Local.xcconfig.
 * @returns What is wrong, or undefined.
 */
export function signingProblem(text: string): string | undefined {
  const settings = xcconfigSettings(text)
  const team = settings.get('DEVELOPMENT_TEAM')
  if (!team) return 'DEVELOPMENT_TEAM is not set'
  if (team === 'ABCDE12345')
    return 'DEVELOPMENT_TEAM is still the example of Local.example.xcconfig'
  if (!settings.get('HONOME_BUNDLE_ID_PREFIX'))
    return 'HONOME_BUNDLE_ID_PREFIX is not set'
  return undefined
}

/**
 * The signing settings of Local.xcconfig.
 * @param text - Its text, or undefined when there is none.
 * @returns The settings.
 */
export function signingOf(text: string | undefined): Signing {
  const settings = xcconfigSettings(text ?? '')
  const signing: { team?: string; bundleIdPrefix?: string } = {}
  const team = settings.get('DEVELOPMENT_TEAM')
  const bundleIdPrefix = settings.get('HONOME_BUNDLE_ID_PREFIX')
  if (team) signing.team = team
  if (bundleIdPrefix) signing.bundleIdPrefix = bundleIdPrefix
  return signing
}

/**
 * What stops a build from being made, read from the builds kept: its number kept for another
 * commit, whose crash reports that build's dSYM reads; or a number lower than that of a build of
 * the same kind already kept, as the number only goes up.
 * @param kept - The records of the kept builds.
 * @param wanted - The build asked for.
 * @returns What stops it, or undefined.
 */
export function keptProblem(
  kept: readonly BuildRecord[],
  wanted: Wanted,
): string | undefined {
  const other = kept.find(
    (r) => r.number === wanted.number && r.commit !== wanted.commit,
  )
  if (other)
    return (
      `build ${wanted.number} is kept for ${other.commit} (${other.kind}, ${other.platform}), not for ${wanted.commit}. ` +
      'Its dSYM reads that commit’s crash reports: move it away by hand if it is not needed'
    )
  const highest = Math.max(
    0,
    ...kept
      .filter((r) => r.kind === wanted.kind && r.platform === wanted.platform)
      .map((r) => Number(r.number)),
  )
  if (highest > Number(wanted.number))
    return (
      `build ${highest} of ${wanted.kind} is kept, and ${wanted.number} (${wanted.commit}) would take the number back. ` +
      'Install main’s tip, or a commit after that build'
    )
  return undefined
}

/**
 * Why a kept build cannot be installed again as it is, and must be made again.
 * @param record - The kept build of the number and kind, if any.
 * @param wanted - The build asked for.
 * @param now - The time.
 * @returns Why not, or undefined when it can be installed again.
 */
export function whyNotReuse(
  record: BuildRecord | undefined,
  wanted: Wanted,
  now: Date,
): string | undefined {
  if (!record) return 'none is kept'
  if (
    record.commit !== wanted.commit ||
    record.kind !== wanted.kind ||
    record.platform !== wanted.platform
  )
    return 'the kept build is of another commit, kind or platform'
  if (!record.archive || !record.uuids)
    return 'the kept build was made before builds were archived'
  if (
    record.signing?.team !== wanted.signing.team ||
    record.signing?.bundleIdPrefix !== wanted.signing.bundleIdPrefix
  )
    return 'Local.xcconfig has changed since it was made'
  const settings = wanted.accountSettings
  if (
    settings &&
    (record.accountSettings === undefined ||
      settings.devAdminTokenDigest !==
        record.accountSettings.devAdminTokenDigest ||
      (Object.keys(settings) as (keyof AccountBuildSettings)[]).some(
        (key) => settings[key] !== record.accountSettings?.[key],
      ))
  )
    return 'the account build settings have changed since it was made'
  if (record.filmDigest !== wanted.filmDigest)
    return 'the welcome film has changed since it was made'
  if (wanted.platform === 'iphoneos') {
    const until = Date.parse(record.signedUntil ?? '')
    if (Number.isNaN(until)) return 'when its signing ends is not known'
    if (until - now.getTime() < signingMargin)
      return `its signing ends ${record.signedUntil}`
  }
  return undefined
}

/**
 * The UUID a kept archive's folder is named by: that of the arm64 binary, which the iPhones run.
 * @param uuids - The UUIDs by architecture.
 * @returns The UUID.
 * @throws {Error} When there is none.
 */
export function archiveUuid(uuids: Readonly<Record<string, string>>): string {
  const uuid = uuids.arm64 ?? Object.values(uuids)[0]
  if (!uuid) throw new Error('the build has no UUID')
  return uuid
}

/**
 * Writes a record as JSON.
 * @param file - The file.
 * @param record - The record.
 */
function writeRecord(file: string, record: BuildRecord): void {
  writeFileSync(file, `${JSON.stringify(record, null, 2)}\n`)
}

/**
 * Reads a record.
 * @param file - The file.
 * @returns The record, or undefined when there is none or it cannot be read.
 */
export function readRecord(file: string): BuildRecord | undefined {
  try {
    return JSON.parse(readFileSync(file, 'utf8')) as BuildRecord
  } catch {
    return undefined
  }
}

/**
 * Reads the records of every kept build: each kind's, and each archive's.
 * @param root - The folder of the kept builds.
 * @returns The records.
 */
export function keptRecords(root: string = buildsFolder): BuildRecord[] {
  /**
   * The folders in a folder.
   * @param folder - The folder.
   * @returns Their paths.
   */
  const folders = (folder: string) =>
    existsSync(folder)
      ? readdirSync(folder, { withFileTypes: true })
          .filter((e) => e.isDirectory())
          .map((e) => join(folder, e.name))
      : []
  return folders(root)
    .flatMap(folders)
    .flatMap((kind) => [
      join(kind, 'build.json'),
      ...folders(kind).map((archive) => join(archive, 'build.json')),
    ])
    .map(readRecord)
    .filter((r) => r !== undefined)
}

/**
 * Moves a folder; copies it and removes the original when it is on another volume.
 * @param from - The folder.
 * @param to - Where to.
 */
function moveFolder(from: string, to: string): void {
  try {
    renameSync(from, to)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'EXDEV') throw error
    cpSync(from, to, { recursive: true, verbatimSymlinks: true })
    rmSync(from, { recursive: true, force: true })
  }
}

/**
 * Keeps an archive in its build's folder, in a folder named by the UUID of its binary, with its
 * record, and makes its record the build's own (the build installed last). The earlier archives
 * stay: their dSYMs read the reports of the builds made from them. An archive of the same UUID
 * is the same binary, and is replaced.
 * @param archive - The archive made; it is moved.
 * @param folder - The build's folder (keptFolder).
 * @param record - The build's record, with its UUIDs.
 * @returns The kept record, which names the archive.
 */
export function keepArchive(
  archive: string,
  folder: string,
  record: BuildRecord & { readonly uuids: Readonly<Record<string, string>> },
): BuildRecord {
  const uuid = archiveUuid(record.uuids)
  const home = join(folder, uuid)
  rmSync(home, { recursive: true, force: true })
  mkdirSync(home, { recursive: true })
  moveFolder(archive, join(home, 'HONOME.xcarchive'))
  const kept: BuildRecord = { ...record, archive: `${uuid}/HONOME.xcarchive` }
  writeRecord(join(home, 'build.json'), kept)
  writeRecord(join(folder, 'build.json'), kept)
  return kept
}

/**
 * The checkouts this tool made with `git worktree`, from `git worktree list --porcelain`.
 * @param porcelain - What git wrote.
 * @returns Their paths.
 */
export function installCheckouts(porcelain: string): string[] {
  return porcelain
    .split('\n')
    .filter((line) => line.startsWith('worktree '))
    .map((line) => line.slice('worktree '.length))
    .filter(
      (path) =>
        basename(path) === 'checkout' &&
        basename(dirname(path)).startsWith('honome-install-'),
    )
}

/**
 * Whether a work folder of the tool was left by a run that has ended: the run it names no longer
 * runs. A folder without a run's name is taken as left once it is an hour old.
 * @param work - The work folder.
 * @param alive - Whether a process runs.
 * @param now - The time, in milliseconds.
 * @returns Whether it was left.
 */
export function leftBehind(
  work: string,
  alive: (pid: number) => boolean = isAlive,
  now: number = Date.now(),
): boolean {
  try {
    const pid = Number.parseInt(readFileSync(join(work, 'pid'), 'utf8'), 10)
    if (!Number.isNaN(pid)) return !alive(pid)
  } catch {
    // No run's name: an older tool's folder, or one not written yet.
  }
  try {
    return now - statSync(work).mtimeMs > 60 * 60 * 1000
  } catch {
    return true
  }
}

/**
 * Removes the checkouts and the work folders a run of the tool left when it was killed. They
 * hold a git worktree registered in the shared repository, and the signing settings.
 */
async function removeLeftovers(): Promise<void> {
  const listed = await run('git', ['worktree', 'list', '--porcelain'], {
    cwd: repoRoot,
  })
  for (const checkout of installCheckouts(listed)) {
    const work = dirname(checkout)
    if (!leftBehind(work)) continue
    console.log(`removing ${work}, left by a run that ended`)
    await runToCleanUp('git', ['worktree', 'remove', '--force', checkout], {
      cwd: repoRoot,
    })
    rmSync(work, { recursive: true, force: true })
  }
  for (const name of readdirSync(tmpdir())) {
    const work = join(tmpdir(), name)
    if (name.startsWith('honome-install-') && leftBehind(work)) {
      console.log(`removing ${work}, left by a run that ended`)
      rmSync(work, { recursive: true, force: true })
    }
    const owner = lockOwner(name)
    if (owner && !existsSync(join(tmpdir(), owner)))
      rmSync(work, { force: true })
  }
  await runToCleanUp('git', ['worktree', 'prune'], { cwd: repoRoot })
}

/**
 * The work folder a lock file in the temporary folder belongs to. The Swift Package Manager in
 * xcodebuild leaves one there for each derived data folder, named after its path; the builds
 * now give xcodebuild a temporary folder of their own, but runs of earlier versions left these.
 * @param name - A file's name in the temporary folder.
 * @returns The name of the work folder (`honome-install-<number>-<suffix>`), or undefined when
 *   the file is not such a lock.
 */
export function lockOwner(name: string): string | undefined {
  return /_(honome-install-\d+-[A-Za-z0-9]+)_DerivedData_.*\.lock$/.exec(
    name,
  )?.[1]
}

/**
 * Checks the five welcome resources and fingerprints them for archive reuse.
 * @param folder - Where the baked film and stills are kept.
 * @returns A digest of the resource bytes.
 * @throws {Error} When any resource is missing or empty.
 */
function filmDigest(folder: string): string {
  const hash = createHash('sha256')
  for (const name of filmFiles) {
    const path = join(folder, name)
    if (
      !existsSync(path) ||
      !statSync(path).isFile() ||
      statSync(path).size === 0
    )
      throw new Error(
        `Missing welcome film resource Film/${name}. Run task film:ios in the source checkout.`,
      )
    hash.update(createHash('sha256').update(readFileSync(path)).digest())
  }
  for (const name of daysPhotoFiles) {
    const path = join(folder, name)
    if (
      existsSync(path) &&
      statSync(path).isFile() &&
      statSync(path).size > 0
    ) {
      hash.update(name)
      hash.update(createHash('sha256').update(readFileSync(path)).digest())
    }
  }
  return hash.digest('hex')
}

/**
 * Copies only the baked assets into the worktree being built.
 * @param checkout - The detached build worktree.
 * @param digest - The digest of the resources requested for this build.
 * @throws {Error} When the source assets changed during copying.
 */
function copyFilm(checkout: string, digest: string | undefined): void {
  const target = join(checkout, filmPath)
  mkdirSync(target, { recursive: true })
  for (const name of filmFiles)
    copyFileSync(join(repoRoot, filmPath, name), join(target, name))
  for (const name of daysPhotoFiles) {
    const source = join(repoRoot, filmPath, name)
    if (
      existsSync(source) &&
      statSync(source).isFile() &&
      statSync(source).size > 0
    )
      copyFileSync(source, join(target, name))
  }
  if (filmDigest(target) !== digest)
    throw new Error(
      'Welcome film changed while being copied. Run the install again.',
    )
}

/**
 * Checks the dictionary against the pin of the commit being installed.
 * @param path - The dictionary in the source checkout or app.
 * @param expected - The SHA-256 from the selected commit.
 */
async function checkRegionDictionary(
  path: string,
  expected: string,
): Promise<void> {
  if (existsSync(path) && statSync(path).isFile()) {
    const hash = createHash('sha256')
    for await (const chunk of createReadStream(path)) hash.update(chunk)
    if (hash.digest('hex') === expected) return
  }
  throw new Error(
    'Regions/regions.hnr is missing or its SHA-256 differs. Run task regions:ios for the commit being installed.',
  )
}

/**
 * Finds Local.xcconfig in this checkout, or in the main checkout when this is a worktree.
 * @returns Its path, or undefined.
 */
async function findLocalConfig(): Promise<string | undefined> {
  const relativePath = 'apps/ios/Config/Local.xcconfig'
  const common = resolve(
    repoRoot,
    (
      await run('git', ['rev-parse', '--git-common-dir'], { cwd: repoRoot })
    ).trim(),
  )
  return [
    join(repoRoot, relativePath),
    join(dirname(common), relativePath),
  ].find((p) => existsSync(p))
}

/**
 * Resolves devicectl names and identifiers to the hardware UDIDs used for signing.
 * @param targets - The device names or identifiers passed on the command line.
 * @returns A map from hardware UDID to the first target that names it.
 * @throws {Error} When a target cannot be resolved to a physical iOS device.
 */
async function resolveDevices(
  targets: readonly string[],
): Promise<Map<string, string>> {
  const devices = new Map<string, string>()
  for (const target of targets) {
    const details = await run('xcrun', [
      'devicectl',
      'device',
      'info',
      'details',
      '--device',
      target,
      '--quiet',
      '--json-output',
      '-',
    ])
    type Hardware = { udid?: string; platform?: string; reality?: string }
    const { result } = JSON.parse(details) as {
      result?: {
        properties?: { hardware?: Hardware }
        hardwareProperties?: Hardware
      }
    }
    const hardware = result?.properties?.hardware ?? result?.hardwareProperties
    if (
      !hardware?.udid ||
      hardware.platform !== 'iOS' ||
      hardware.reality !== 'physical'
    )
      throw new Error(
        `Could not read the hardware UDID for ${target}. Connect and unlock the iPhone, then tap “Trust This Computer” if prompted.`,
      )
    const udid = hardware.udid.toUpperCase()
    if (!devices.has(udid)) devices.set(udid, target)
  }
  return devices
}

/**
 * Checks for the WWDR intermediate used by Apple Development certificates.
 * @returns Once a certificate with the matching common name and organizational unit is found.
 * @throws {Error} When G3 is missing or the keychains cannot be read.
 */
async function checkWWDRIntermediate(): Promise<void> {
  const commonName =
    'Apple Worldwide Developer Relations Certification Authority'
  const keychains = ['/Library/Keychains/System.keychain']
  const login = (await run('security', ['login-keychain']))
    .trim()
    .match(/^"(.+)"$/)?.[1]
  if (login) keychains.push(login)
  const certificates = await run('security', [
    'find-certificate',
    '-a',
    '-c',
    commonName,
    '-p',
    ...keychains,
  ])
  for (const [pem] of certificates.matchAll(
    /-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g,
  )) {
    const { subject } = new X509Certificate(pem).toLegacyObject()
    if (subject.CN === commonName && subject.OU === 'G3') return
  }
  throw new Error(
    `The Apple WWDR G3 intermediate certificate (${commonName}) is missing.\n` +
      'Download AppleWWDRCAG3.cer from Apple, add it to the login keychain in Keychain Access, and run this tool again.\n' +
      'https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer',
  )
}

/**
 * Decodes the CMS envelope to the provisioning profile's property list.
 * @param file - The provisioning profile file.
 * @returns The decoded property list.
 * @throws {CommandFailed} When security cannot decode the profile.
 */
function readProfile(file: string): Promise<string> {
  return run('security', ['cms', '-D', '-i', file])
}

/**
 * Reads a key in the decoded provisioning profile.
 * @param profile - The decoded property list.
 * @param key - The plist key path.
 * @param format - The plutil output format.
 * @returns The value as written by plutil.
 * @throws {CommandFailed} When plutil cannot extract the value.
 */
async function profileValue(
  profile: string,
  key: string,
  format = 'raw',
): Promise<string> {
  return (
    await run('plutil', ['-extract', key, format, '-o', '-', '-'], {
      input: profile,
    })
  ).trim()
}

/** Rejects a built app flagged for UI testing, including flags from included xcconfigs. */
async function rejectTestingApp(app: string): Promise<void> {
  const value = await infoValue(app, 'HONOMEUITesting').catch(
    (error: unknown) => {
      if (error instanceof CommandFailed) return undefined
      throw error
    },
  )
  if (isUITesting(value))
    throw new Error('Cannot install a build with HONOME_UI_TESTING enabled')
}

/**
 * Checks the requested UDIDs against one provisioning profile.
 * @param profile - The decoded property list.
 * @param udids - The requested hardware UDIDs.
 * @returns The UDIDs absent from the profile.
 * @throws {Error} When the device list cannot be read.
 */
async function missingProfileDevices(
  profile: string,
  udids: readonly string[],
): Promise<string[]> {
  const provisioned = JSON.parse(
    await profileValue(profile, 'ProvisionedDevices', 'json'),
  ) as string[]
  const covered = new Set(provisioned.map((udid) => udid.toUpperCase()))
  return udids.filter((udid) => !covered.has(udid))
}

/**
 * Looks for a local development profile to avoid unnecessary provisioning builds.
 * @param wanted - The build asked for, including its signing settings.
 * @param udids - The requested hardware UDIDs.
 * @returns The UDIDs without coverage in the best matching local profile, and the profiles of this
 *   app that end soon.
 * @throws {Error} When the profile directory cannot be read or the tool is interrupted.
 */
async function devicesToProvision(
  wanted: Wanted,
  udids: readonly string[],
): Promise<{ missing: readonly string[]; ending: readonly string[] }> {
  const profiles = join(
    homedir(),
    'Library/Developer/Xcode/UserData/Provisioning Profiles',
  )
  const ending: string[] = []
  if (!existsSync(profiles)) return { missing: udids, ending }
  const bundleId = `${wanted.signing.bundleIdPrefix}${kinds[wanted.kind].bundleIdSuffix}`
  const appId = `${wanted.signing.team}.${bundleId}`
  let missing = udids
  for (const file of readdirSync(profiles).filter((name) =>
    name.endsWith('.mobileprovision'),
  )) {
    const path = join(profiles, file)
    try {
      const profile = await readProfile(path)
      if (
        (await profileValue(profile, 'TeamIdentifier.0')) !==
        wanted.signing.team
      )
        continue
      if (
        (await profileValue(profile, 'Entitlements.application-identifier')) !==
        appId
      )
        continue
      if (
        (await profileValue(profile, 'Entitlements.get-task-allow')) !== 'true'
      )
        continue
      const ends = await profileValue(profile, 'ExpirationDate')
      if (!(Date.parse(ends) - Date.now() > renewalMargin)) {
        ending.push(path)
        continue
      }
      // Look for one profile that covers all devices; separate profiles cannot sign one app.
      const uncovered = await missingProfileDevices(profile, udids)
      if (uncovered.length === 0) return { missing: uncovered, ending: [] }
      if (uncovered.length < missing.length) missing = uncovered
    } catch (error) {
      if (!(error instanceof CommandFailed)) throw error
    }
  }
  return { missing, ending }
}

/**
 * Makes a build: archives the commit in a git worktree of its own, checks what the build says
 * of itself, and keeps the archive.
 * @param wanted - The build asked for.
 * @param folder - The build's folder.
 * @param localConfig - Local.xcconfig, if there is one.
 * @param udids - The hardware UDIDs the archive must cover.
 * @param regionSHA - The pinned digest of the dictionary to bundle.
 * @returns The kept record.
 * @throws {Error} When signing, archiving, or validation fails.
 */
async function makeBuild(
  wanted: Wanted,
  folder: string,
  localConfig: string | undefined,
  udids: readonly string[],
  regionSHA: string,
): Promise<BuildRecord> {
  const { scheme, configuration } = kinds[wanted.kind]
  const onDevice = wanted.platform === 'iphoneos'
  if (onDevice) await checkWWDRIntermediate()
  const work = mkdtempSync(join(tmpdir(), `honome-install-${wanted.number}-`))
  writeFileSync(join(work, 'pid'), `${process.pid}\n`)
  const checkout = join(work, 'checkout')
  console.log(
    `building ${wanted.number} (${wanted.commit}) of ${wanted.kind}, in ${checkout}`,
  )
  try {
    await run('git', ['worktree', 'add', '--detach', checkout, wanted.commit], {
      cwd: repoRoot,
    })
    if (localConfig)
      copyFileSync(
        localConfig,
        join(checkout, 'apps/ios/Config/Local.xcconfig'),
      )
    copyFilm(checkout, wanted.filmDigest)
    const regionTarget = join(checkout, regionPath)
    mkdirSync(dirname(regionTarget), { recursive: true })
    copyFileSync(join(repoRoot, regionPath), regionTarget)
    await checkRegionDictionary(regionTarget, regionSHA)
    const archive = join(work, 'HONOME.xcarchive')
    // xcodebuild's own temporary files go into the work folder, which is removed afterwards.
    const temporary = join(work, 'tmp')
    mkdirSync(temporary)
    const xcodebuild = (
      action: 'build' | 'archive',
      destination: string,
      options: readonly string[],
    ) =>
      run(
        'xcodebuild',
        [
          action,
          '-quiet',
          '-project',
          'HONOME.xcodeproj',
          '-scheme',
          scheme,
          '-configuration',
          configuration,
          '-destination',
          destination,
          '-derivedDataPath',
          join(work, 'DerivedData'),
          ...(onDevice
            ? ['-allowProvisioningUpdates']
            : ['CODE_SIGNING_ALLOWED=NO']),
          ...options,
          `CURRENT_PROJECT_VERSION=${wanted.number}`,
          `HONOME_COMMIT=${wanted.commit}`,
          'HONOME_DISTRIBUTION=direct',
        ],
        {
          cwd: join(checkout, 'apps/ios'),
          show: true,
          env: { TMPDIR: `${temporary}/` },
        },
      )
    /**
     * Lets Xcode register each device if needed and update its development profile.
     * @param deviceIds - The hardware UDIDs that need provisioning.
     * @returns Once Xcode has prepared signing for every device.
     * @throws {CommandFailed} When a provisioning build fails.
     */
    const provisionDevices = async (
      deviceIds: readonly string[],
    ): Promise<void> => {
      for (const udid of deviceIds) {
        console.log(`preparing provisioning for ${udid} with Xcode`)
        await xcodebuild('build', `id=${udid}`, [
          '-allowProvisioningDeviceRegistration',
        ])
      }
    }
    /**
     * Has Xcode make a new profile in place of those that end soon, which it would go on signing
     * with until they end. They are put back when it cannot, such as without a connection.
     * @param ending - The local profiles that end soon.
     */
    const renewProfile = async (ending: readonly string[]): Promise<void> => {
      console.log('making a new provisioning profile: the local one ends soon')
      const aside = join(work, 'profiles')
      mkdirSync(aside)
      for (const path of ending) {
        copyFileSync(path, join(aside, basename(path)))
        rmSync(path)
      }
      try {
        await provisionDevices(udids)
      } catch (error) {
        if (!(error instanceof CommandFailed)) throw error
        for (const path of ending)
          copyFileSync(join(aside, basename(path)), path)
        console.warn(
          'Could not make a new provisioning profile. Signing with the one that ends soon.',
        )
      }
    }
    if (onDevice) {
      const { missing, ending } = await devicesToProvision(wanted, udids)
      if (ending.length) await renewProfile(ending)
      else await provisionDevices(missing)
    }
    const archiveArgs = [
      'archive',
      onDevice ? 'generic/platform=iOS' : 'generic/platform=iOS Simulator',
      ['-archivePath', archive],
    ] as const
    await xcodebuild(...archiveArgs)
    const app = join(archive, 'Products/Applications/HONOME.app')
    let signedUntil: string | undefined
    if (onDevice) {
      const embeddedProfile = join(app, 'embedded.mobileprovision')
      let profile = await readProfile(embeddedProfile)
      let missing = await missingProfileDevices(profile, udids)
      if (missing.length) {
        console.log(
          `the archived profile is missing ${missing.join(', ')}; preparing those devices and archiving again`,
        )
        await provisionDevices(missing)
        rmSync(archive, { recursive: true, force: true })
        await xcodebuild(...archiveArgs)
        profile = await readProfile(embeddedProfile)
        missing = await missingProfileDevices(profile, udids)
        if (missing.length)
          throw new Error(
            `The provisioning profile still does not include these devices: ${missing.join(', ')}.\n` +
              'Connect and unlock those iPhones, open HONOME.xcodeproj in Xcode, and select each iPhone as the run destination. In Signing & Capabilities, check automatic signing and register the device if prompted. Then run this tool again.',
          )
      }
      const expiration = new Date(await profileValue(profile, 'ExpirationDate'))
      signedUntil = expiration.toISOString()
      const remaining = expiration.getTime() - Date.now()
      if (remaining <= 0)
        throw new Error(
          `The archived provisioning profile expired at ${signedUntil}. Check automatic signing in Xcode to refresh the profile, then run this tool again.`,
        )
      if (remaining < signingMargin)
        console.warn(
          `The archived provisioning profile expires in less than 24 hours (${signedUntil}). Installing this build now; the next run will make it again.`,
        )
    }
    if (
      (await infoValue(app, 'CFBundleVersion')) !== wanted.number ||
      (await infoValue(app, 'HONOMECommit')) !== wanted.commit
    )
      throw new Error('the build does not carry its number and commit')
    await rejectTestingApp(app)
    await checkRegionDictionary(join(app, regionResource), regionSHA)
    const uuids = await binaryUuids(
      join(app, await infoValue(app, 'CFBundleExecutable')),
    )
    const dsymUuids = await binaryUuids(join(archive, 'dSYMs/HONOME.app.dSYM'))
    if (JSON.stringify(uuids) !== JSON.stringify(dsymUuids))
      throw new Error(
        `the dSYM (${JSON.stringify(dsymUuids)}) is not of the app's binary (${JSON.stringify(uuids)})`,
      )
    const record: BuildRecord & { uuids: Record<string, string> } = {
      number: wanted.number,
      commit: wanted.commit,
      kind: wanted.kind,
      configuration,
      platform: wanted.platform,
      bundleId: await infoValue(app, 'CFBundleIdentifier'),
      built: new Date().toISOString(),
      uuids,
      ...(signedUntil ? { signedUntil } : {}),
      signing: wanted.signing,
      ...(wanted.filmDigest ? { filmDigest: wanted.filmDigest } : {}),
      ...(wanted.accountSettings
        ? { accountSettings: wanted.accountSettings }
        : {}),
    }
    return keepArchive(archive, folder, record)
  } finally {
    await runToCleanUp('git', ['worktree', 'remove', '--force', checkout], {
      cwd: repoRoot,
    })
    await runToCleanUp('git', ['worktree', 'prune'], { cwd: repoRoot })
    rmSync(work, { recursive: true, force: true })
  }
}

/**
 * Whether the last build of a build history is the one given.
 * @param text - The history's JSON (BuildHistory.json).
 * @param number - The build number.
 * @param commit - The commit.
 * @returns Whether it is; false also when the file cannot be read (half written).
 */
export function lastBuildIs(
  text: string,
  number: string,
  commit: string,
): boolean {
  try {
    const history = JSON.parse(text) as {
      entries?: { build?: { number?: string; commit?: string } }[]
    }
    const last = history.entries?.at(-1)?.build
    return last?.number === number && last.commit === commit
  } catch {
    return false
  }
}

/**
 * Installs a build on a simulator, opens it, and waits until the app has written the build as
 * the last of its build history. The history of a build installed over another is there from the
 * start, so only a file written since the app was opened is read.
 * @param app - The .app.
 * @param simulator - The simulator's name or UDID.
 * @param record - The build.
 * @returns The build history.
 */
async function installOnSimulator(
  app: string,
  simulator: string,
  record: BuildRecord,
): Promise<string> {
  // Booting one that runs already fails, and is no matter.
  await exitCode('xcrun', ['simctl', 'boot', simulator])
  await simctl(['bootstatus', simulator, '-b'])
  await simctl(['install', simulator, app])
  const data = (
    await simctl(['get_app_container', simulator, record.bundleId, 'data'])
  ).trim()
  const history = join(
    data,
    'Library/Application Support/HONOME/BuildHistory.json',
  )
  const opened = Date.now()
  await simctl([
    'launch',
    '--terminate-running-process',
    simulator,
    record.bundleId,
  ])
  return waitFor(
    `build ${record.number} as the last of the build history`,
    () => {
      if (!existsSync(history) || statSync(history).mtimeMs < opened)
        return undefined
      const text = readFileSync(history, 'utf8')
      return lastBuildIs(text, record.number, record.commit) ? text : undefined
    },
    { every: 200, limit: 20_000 },
  )
}

/**
 * Runs the tool.
 * @param args - The command line arguments.
 * @returns The exit code.
 */
async function main(args: readonly string[]): Promise<number> {
  const request = parseArgs(args)
  const onDevice = request.platform === 'iphoneos'
  const prepare = join(repoRoot, 'apps/ios/Scripts/days/prepare.sh')
  if (existsSync(prepare)) {
    await exitCode('sh', [prepare], { cwd: repoRoot })
  }
  const digest = filmDigest(join(repoRoot, filmPath))
  const git = async (...gitArgs: string[]) =>
    (await run('git', gitArgs, { cwd: repoRoot })).trim()
  const commit = await git(
    'rev-parse',
    '--verify',
    `${request.commit}^{commit}`,
  )
  if (
    (await exitCode('git', ['merge-base', '--is-ancestor', commit, 'main'], {
      cwd: repoRoot,
    })) !== 0
  )
    throw new Error(
      `${request.commit} (${commit}) is not on main. Builds are made from main’s commits, so that their numbers (the count of commits) only go up`,
    )
  const regionSHA = await git('show', `${commit}:${regionPin}`)
  await checkRegionDictionary(join(repoRoot, regionPath), regionSHA)
  await removeLeftovers()
  const number = await git('rev-list', '--count', commit)

  const localConfig = await findLocalConfig()
  const localText = localConfig ? readFileSync(localConfig, 'utf8') : undefined
  const overridePath = process.env.XCODE_XCCONFIG_FILE
  const overrideText = overridePath
    ? readFileSync(overridePath, 'utf8')
    : undefined
  if (
    hasUITestingSetting(localText) ||
    hasUITestingSetting(overrideText) ||
    isUITesting(process.env.HONOME_UI_TESTING)
  )
    throw new Error('Cannot install a build with HONOME_UI_TESTING enabled')
  if (onDevice) {
    const problem = localText
      ? signingProblem(localText)
      : 'apps/ios/Config/Local.xcconfig is missing'
    if (problem) {
      console.error(
        `${problem}. Copy apps/ios/Config/Local.example.xcconfig to Local.xcconfig and write the team and the head of the bundle IDs:\n\n${readFileSync(join(repoRoot, 'apps/ios/Config/Local.example.xcconfig'), 'utf8')}`,
      )
      return 1
    }
  }
  const wanted: Wanted = {
    number,
    commit,
    kind: request.kind,
    platform: request.platform,
    signing: signingOf(localText),
    filmDigest: digest,
    accountSettings: accountSettingsOf(
      [localText, overrideText].filter(Boolean).join('\n'),
      request.kind,
    ),
  }
  const problem = keptProblem(keptRecords(), wanted)
  if (problem) throw new Error(problem)

  const devices = onDevice
    ? await resolveDevices(request.targets)
    : new Map<string, string>()
  const udids = [...devices.keys()]
  const folder = keptFolder(number, request.kind, request.platform)
  const kept = readRecord(join(folder, 'build.json'))
  /**
   * The app of a kept build.
   * @param build - The build.
   * @returns The .app in its archive.
   */
  const appOf = (build: BuildRecord) =>
    join(folder, build.archive ?? '', 'Products/Applications/HONOME.app')
  let why = whyNotReuse(kept, wanted, new Date())
  if (kept && !why) {
    const app = appOf(kept)
    if (!existsSync(app)) why = 'its archive is missing'
    else {
      await rejectTestingApp(app)
      await checkRegionDictionary(join(app, regionResource), regionSHA)
    }
    if (!why && onDevice) {
      try {
        const profile = await readProfile(join(app, 'embedded.mobileprovision'))
        const missing = await missingProfileDevices(profile, udids)
        if (missing.length)
          why = `its provisioning profile does not include ${missing.join(', ')}`
      } catch (error) {
        if (!(error instanceof CommandFailed)) throw error
        why = 'its provisioning profile could not be read'
      }
    }
  }
  let record: BuildRecord
  if (kept && !why) {
    record = kept
    console.log(
      `installing build ${number} (${commit}) of ${request.kind} made ${kept.built}, kept in ${folder}`,
    )
  } else {
    if (kept) console.log(`making build ${number} again: ${why}`)
    record = await makeBuild(wanted, folder, localConfig, udids, regionSHA)
    console.log(
      `kept ${join(folder, record.archive ?? '')} (${record.bundleId})`,
    )
  }
  const app = appOf(record)

  const failed: string[] = []
  const destinations = onDevice
    ? [...devices]
    : request.targets.map((target) => [target, target] as const)
  for (const [destination, target] of destinations) {
    try {
      if (onDevice) {
        await run(
          'xcrun',
          [
            'devicectl',
            'device',
            'install',
            'app',
            '--device',
            destination,
            app,
          ],
          { show: true },
        )
        console.log(`installed on ${target}`)
      } else {
        const history = await installOnSimulator(app, target, record)
        console.log(
          `installed and opened on ${target}; its build history:\n${history}`,
        )
      }
    } catch (error) {
      if (error instanceof Interrupted) throw error
      failed.push(
        `${target}: ${error instanceof Error ? error.message : error}`,
      )
    }
  }
  if (onDevice && failed.length < destinations.length)
    console.log(
      'The first time, trust the developer on the iPhone: Settings → General → VPN & Device Management',
    )
  if (failed.length) {
    console.error(`could not install on\n${failed.join('\n')}`)
    return 1
  }
  return 0
}

if (
  process.argv[1] &&
  resolve(process.argv[1]) === resolve(import.meta.filename)
)
  runTool(() => main(process.argv.slice(2)))
