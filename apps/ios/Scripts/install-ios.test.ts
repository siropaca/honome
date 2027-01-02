import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  copyFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  utimesSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { delimiter, join } from 'node:path'
import { type TestContext, test } from 'node:test'
import {
  accountSettingsOf,
  type BuildRecord,
  buildsFolder,
  hasUITestingSetting,
  installCheckouts,
  isUITesting,
  keepArchive,
  keptFolder,
  keptProblem,
  keptRecords,
  lastBuildIs,
  leftBehind,
  lockOwner,
  parseArgs,
  renewalMargin,
  signingMargin,
  signingOf,
  signingProblem,
  type Wanted,
  whyNotReuse,
  xcconfigSettings,
} from './install-ios.ts'

/**
 * Makes a folder for a test, removed when the test ends.
 * @param t - The test.
 * @param t.after - Runs a function when the test ends.
 * @returns The folder.
 */
function scratch(t: { after: (fn: () => void) => void }): string {
  const folder = mkdtempSync(join(tmpdir(), 'install-ios-test-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  return folder
}

/** A build asked for, on the iPhone. */
const wanted: Wanted = {
  number: '421',
  commit: 'c421',
  kind: 'daily',
  platform: 'iphoneos',
  signing: { team: 'TEAM123456', bundleIdPrefix: 'dev.honome.personal' },
}

/** The record of the build asked for, as kept. */
const record: BuildRecord = {
  number: '421',
  commit: 'c421',
  kind: 'daily',
  configuration: 'Release-Production',
  platform: 'iphoneos',
  bundleId: 'dev.honome.personal',
  built: '2026-12-16T00:00:00.000Z',
  uuids: { arm64: 'AAAAAAAA-0000-0000-0000-000000000001' },
  archive: 'AAAAAAAA-0000-0000-0000-000000000001/HONOME.xcarchive',
  signedUntil: '2026-12-23T00:00:00.000Z',
  signing: { team: 'TEAM123456', bundleIdPrefix: 'dev.honome.personal' },
}

test('the command line names the kind, the devices and the commit', () => {
  assert.deepEqual(parseArgs(['daily', 'iPhone 16 Pro']), {
    kind: 'daily',
    platform: 'iphoneos',
    targets: ['iPhone 16 Pro'],
    commit: 'main',
  })
  assert.deepEqual(parseArgs(['dev', 'iPhone 16 Pro', 'iPhone Duo']).targets, [
    'iPhone 16 Pro',
    'iPhone Duo',
  ])
  assert.deepEqual(
    parseArgs([
      'dev',
      '--simulator',
      'HONOME iPhone 16',
      'HONOME iPhone 16',
      '--commit',
      'abc1234',
    ]),
    {
      kind: 'dev',
      platform: 'iphonesimulator',
      targets: ['HONOME iPhone 16'],
      commit: 'abc1234',
    },
  )
})

test('a wrong command line is refused', () => {
  for (const args of [
    [],
    ['nightly', 'iPhone'],
    ['daily'],
    ['daily', '--simulator'],
    ['daily', 'iPhone', '--commit'],
    ['daily', 'iPhone', '--commit', '--simulator'],
    ['daily', 'iPhone', '--force'],
  ]) {
    assert.throws(() => parseArgs(args), Error, args.join(' '))
  }
})

test('builds are kept by number and kind, the simulator builds apart', () => {
  assert.equal(
    keptFolder('421', 'daily', 'iphoneos'),
    join(buildsFolder, '421', 'daily'),
  )
  assert.equal(
    keptFolder('421', 'dev', 'iphonesimulator', '/b'),
    join('/b', '421', 'dev-simulator'),
  )
})

test('an xcconfig is read as Xcode reads it', () => {
  const settings = xcconfigSettings(
    [
      '// the team',
      'DEVELOPMENT_TEAM = TEAM123456 // the personal team',
      '#include? "Other.xcconfig"',
      'HONOME_BUNDLE_ID_PREFIX=dev.honome.old',
      'HONOME_BUNDLE_ID_PREFIX = dev.honome.personal',
      'OTHER[sdk=iphoneos*] = x',
    ].join('\n'),
  )
  assert.equal(settings.get('DEVELOPMENT_TEAM'), 'TEAM123456')
  assert.equal(settings.get('HONOME_BUNDLE_ID_PREFIX'), 'dev.honome.personal')
  assert.equal(settings.has('OTHER'), false)
})

test('signing needs a team other than the example, and the head of the bundle IDs', () => {
  assert.equal(
    signingProblem(
      'DEVELOPMENT_TEAM = TEAM123456\nHONOME_BUNDLE_ID_PREFIX = dev.honome.personal\n',
    ),
    undefined,
  )
  // A comment after the value is not the value.
  assert.equal(
    signingProblem(
      'DEVELOPMENT_TEAM = TEAM123456 // mine\nHONOME_BUNDLE_ID_PREFIX = dev.honome.personal // personal\n',
    ),
    undefined,
  )
  assert.match(
    signingProblem('HONOME_BUNDLE_ID_PREFIX = a\n') ?? '',
    /DEVELOPMENT_TEAM/,
  )
  assert.match(
    signingProblem(
      'DEVELOPMENT_TEAM = // none yet\nHONOME_BUNDLE_ID_PREFIX = a\n',
    ) ?? '',
    /DEVELOPMENT_TEAM/,
  )
  assert.match(
    signingProblem(
      'DEVELOPMENT_TEAM = ABCDE12345\nHONOME_BUNDLE_ID_PREFIX = a\n',
    ) ?? '',
    /example/,
  )
  assert.match(
    signingProblem('DEVELOPMENT_TEAM = TEAM123456\n') ?? '',
    /HONOME_BUNDLE_ID_PREFIX/,
  )
  assert.deepEqual(signingOf(undefined), {})
  assert.deepEqual(signingOf('DEVELOPMENT_TEAM = T // x\n'), { team: 'T' })
})

test('a number kept for another commit stops the build', () => {
  assert.match(
    keptProblem([{ ...record, commit: 'other', kind: 'dev' }], wanted) ?? '',
    /kept for other/,
  )
  assert.equal(keptProblem([record], wanted), undefined)
})

test('the number does not go back for a kind', () => {
  const later = { ...record, number: '425', commit: 'c425' }
  assert.match(keptProblem([later], wanted) ?? '', /take the number back/)
  // Another kind, or the simulator, has numbers of its own.
  assert.equal(keptProblem([{ ...later, kind: 'dev' }], wanted), undefined)
  assert.equal(
    keptProblem([{ ...later, platform: 'iphonesimulator' }], wanted),
    undefined,
  )
  assert.equal(keptProblem([], wanted), undefined)
})

test('a kept build is installed again while its signing lasts', () => {
  const now = new Date('2026-12-18T00:00:00.000Z')
  assert.equal(whyNotReuse(record, wanted, now), undefined)
  assert.match(whyNotReuse(undefined, wanted, now) ?? '', /none/)
  assert.match(
    whyNotReuse(
      record,
      wanted,
      new Date(Date.parse(record.signedUntil ?? '') - signingMargin + 1),
    ) ?? '',
    /signing ends/,
  )
  assert.match(
    whyNotReuse({ ...record, signedUntil: undefined }, wanted, now) ?? '',
    /not known/,
  )
  assert.match(
    whyNotReuse(
      record,
      { ...wanted, signing: { ...wanted.signing, team: 'TEAM999999' } },
      now,
    ) ?? '',
    /Local.xcconfig/,
  )
  assert.match(
    whyNotReuse({ ...record, archive: undefined }, wanted, now) ?? '',
    /before builds were archived/,
  )
  // The simulator's builds are not signed.
  assert.equal(
    whyNotReuse(
      { ...record, platform: 'iphonesimulator', signedUntil: undefined },
      { ...wanted, platform: 'iphonesimulator' },
      now,
    ),
    undefined,
  )
})

test('an archive is kept by its UUID, and an archive made again keeps the earlier one', (t) => {
  const root = scratch(t)
  const folder = keptFolder('421', 'daily', 'iphoneos', root)
  /**
   * Makes an archive with a dSYM.
   * @param name - Its folder's name.
   * @returns The archive.
   */
  const made = (name: string) => {
    const archive = join(root, name)
    mkdirSync(join(archive, 'dSYMs/HONOME.app.dSYM'), { recursive: true })
    writeFileSync(join(archive, 'Info.plist'), name)
    return archive
  }
  const first = keepArchive(made('first.xcarchive'), folder, {
    ...record,
    uuids: { arm64: 'AAAAAAAA-0000-0000-0000-000000000001' },
  })
  assert.equal(
    first.archive,
    'AAAAAAAA-0000-0000-0000-000000000001/HONOME.xcarchive',
  )
  const second = keepArchive(made('second.xcarchive'), folder, {
    ...record,
    uuids: {
      x86_64: 'BBBBBBBB-0000-0000-0000-000000000003',
      arm64: 'BBBBBBBB-0000-0000-0000-000000000002',
    },
  })
  assert.equal(
    second.archive,
    'BBBBBBBB-0000-0000-0000-000000000002/HONOME.xcarchive',
  )
  for (const kept of [first, second]) {
    const archive = join(folder, kept.archive ?? '')
    assert.ok(existsSync(join(archive, 'dSYMs/HONOME.app.dSYM')))
    assert.deepEqual(
      JSON.parse(readFileSync(join(archive, '../build.json'), 'utf8')),
      kept,
    )
  }
  assert.ok(!existsSync(join(root, 'first.xcarchive')))
  // The kind's own record is the archive installed last.
  assert.deepEqual(
    JSON.parse(readFileSync(join(folder, 'build.json'), 'utf8')),
    second,
  )
  assert.deepEqual(
    keptRecords(root)
      .map((r) => r.archive)
      .sort(),
    [first.archive, second.archive, second.archive],
  )
})

test('the build history is read for its last build', () => {
  const history = JSON.stringify({
    firstOpened: '2026-12-16T00:00:00Z',
    entries: [
      { build: { number: '420', commit: 'c420' }, firstOpened: 'x' },
      { build: { number: '421', commit: 'c421' }, firstOpened: 'y' },
    ],
  })
  assert.equal(lastBuildIs(history, '421', 'c421'), true)
  assert.equal(lastBuildIs(history, '420', 'c420'), false)
  assert.equal(lastBuildIs(history, '421', 'other'), false)
  assert.equal(lastBuildIs('{"entries": [', '421', 'c421'), false)
})

test('the checkouts the tool made are found among the worktrees', () => {
  const porcelain = [
    'worktree /repo',
    'HEAD 1234',
    'branch refs/heads/main',
    '',
    'worktree /private/var/folders/x/T/honome-install-421-abc/checkout',
    'HEAD 5678',
    'detached',
    '',
    'worktree /repo/.claude/worktrees/agent-1',
    'HEAD 9abc',
    '',
  ].join('\n')
  assert.deepEqual(installCheckouts(porcelain), [
    '/private/var/folders/x/T/honome-install-421-abc/checkout',
  ])
})

test('a work folder is left behind when its run has ended', (t) => {
  const work = scratch(t)
  const alive = (pid: number) => pid === 100
  writeFileSync(join(work, 'pid'), '100\n')
  assert.equal(leftBehind(work, alive), false)
  writeFileSync(join(work, 'pid'), '200\n')
  assert.equal(leftBehind(work, alive), true)
  // Without a run's name, by its age.
  rmSync(join(work, 'pid'))
  assert.equal(leftBehind(work, alive), false)
  const old = new Date(Date.now() - 2 * 60 * 60 * 1000)
  utimesSync(work, old, old)
  assert.equal(leftBehind(work, alive), true)
})

test('the lock files of the builds are told by the work folder they belong to', () => {
  assert.equal(
    lockOwner(
      '_private_var_folders_ab_cd_T_honome-install-421-09Wt36_DerivedData_SourcePackages_workspace-state.json.lock',
    ),
    'honome-install-421-09Wt36',
  )
  assert.equal(lockOwner('honome-install-421-09Wt36'), undefined)
  assert.equal(
    lockOwner('_private_var_folders_ab_cd_T_other_DerivedData_x.lock'),
    undefined,
  )
})

const firstUdid = '00000000-0000000000000001'
const secondUdid = '00000000-0000000000000002'
const identity = `  1) ${'A'.repeat(40)} "Apple Development: Example"`

// Synthetic certificates with the same common name and different subjects' OU values.
const wwdrG2 = `-----BEGIN CERTIFICATE-----
MIIB/DCCAaGgAwIBAgIUTlMPw6qjPM82KQOIUOLICBLHOUwwCgYIKoZIzj0EAwIw
UzFEMEIGA1UEAww7QXBwbGUgV29ybGR3aWRlIERldmVsb3BlciBSZWxhdGlvbnMg
Q2VydGlmaWNhdGlvbiBBdXRob3JpdHkxCzAJBgNVBAsMAkcyMB4XDTI2MTIxNzE2
MzEzM1oXDTI3MDExNjE2MzEzM1owUzFEMEIGA1UEAww7QXBwbGUgV29ybGR3aWRl
IERldmVsb3BlciBSZWxhdGlvbnMgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkxCzAJ
BgNVBAsMAkcyMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEcFXXzjO3qtLtKzE/
BlfkeKP1vVpmAF+3jsWr2OsuKGlDeGm3OvmbLR1IzHADVJT4VFqSYga/VGJzZY5o
bkKsq6NTMFEwHQYDVR0OBBYEFK7pJAr1DNyCnalzweaB5xS0iBfEMB8GA1UdIwQY
MBaAFK7pJAr1DNyCnalzweaB5xS0iBfEMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZI
zj0EAwIDSQAwRgIhAPo68Vbv7iiGvs/hQRfgKH/yhnsWJhPU6H04UTFbDvCPAiEA
xxP0zJknZG1Q+PoxZAdmRshoTgkBInOi8ewNuBiBBB4=
-----END CERTIFICATE-----`
const wwdrG3 = `-----BEGIN CERTIFICATE-----
MIIB+jCCAaGgAwIBAgIUb5P9h8q9IzqMc71jsHhZVKoaLNswCgYIKoZIzj0EAwIw
UzFEMEIGA1UEAww7QXBwbGUgV29ybGR3aWRlIERldmVsb3BlciBSZWxhdGlvbnMg
Q2VydGlmaWNhdGlvbiBBdXRob3JpdHkxCzAJBgNVBAsMAkczMB4XDTI2MTIxNzE2
MzEzM1oXDTI3MDExNjE2MzEzM1owUzFEMEIGA1UEAww7QXBwbGUgV29ybGR3aWRl
IERldmVsb3BlciBSZWxhdGlvbnMgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkxCzAJ
BgNVBAsMAkczMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIOdZZ4bJwVVsRHIc
wiFoXik4oLI76BhfczUv6XbOsDGJHa7e31EhFxxNGhxmwhlBd4GwXYccNMvq/JhX
yV6ZdaNTMFEwHQYDVR0OBBYEFKqVhAWPzMcGp99fTzoV3Xcg0NM4MB8GA1UdIwQY
MBaAFKqVhAWPzMcGp99fTzoV3Xcg0NM4MA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZI
zj0EAwIDRwAwRAIgHZ+dOmzLmtL7IrOuqTier8ZqHZ/BqN0W7GobqPQj0+QCIBv4
4GbI2MTVu0tB1x62mVzZsoKFDV8pQh80zuWQSwR7
-----END CERTIFICATE-----`

interface LocalProfileFixture {
  readonly devices: readonly string[]
  readonly team?: string
  readonly appId?: string
  readonly getTaskAllow?: boolean
  readonly expiresIn?: number
}

/**
 * Runs the CLI in a disposable checkout, with every Apple command replaced.
 * @param t - The test context.
 * @param options - The keychain, provisioning, and build fixtures.
 * @returns A function that installs on the given targets and returns the command log.
 * @throws {Error} When the fixtures cannot be set up or the CLI cannot be started.
 */
function installFixture(
  t: TestContext,
  options: {
    readonly kind?: 'daily' | 'dev'
    readonly loginCertificates?: string
    readonly systemCertificates?: string
    readonly identity?: string
    readonly registered?: readonly string[]
    readonly localProfiles?: readonly LocalProfileFixture[]
    readonly archiveDevices?: readonly (readonly string[])[]
    readonly archiveExpiresIn?: number
    /** Xcode cannot reach the portal, so a provisioning build fails. */
    readonly offline?: boolean
    readonly omitFilm?: boolean
    readonly dictionary?: 'missing' | 'changed'
  } = {},
) {
  const root = realpathSync(scratch(t))
  const home = join(root, 'home')
  const temp = join(root, 'temp')
  const bin = join(root, 'bin')
  const ios = join(root, 'apps/ios')
  const scripts = join(ios, 'Scripts')
  const config = join(ios, 'Config')
  const profiles = join(
    home,
    'Library/Developer/Xcode/UserData/Provisioning Profiles',
  )
  for (const folder of [temp, bin, config, scripts, profiles])
    mkdirSync(folder, { recursive: true })
  // The extensionless fake tools use require even if TMPDIR is inside the ESM workspace.
  writeFileSync(join(bin, 'package.json'), '{"type":"commonjs"}\n')
  copyFileSync(
    join(import.meta.dirname, 'install-ios.ts'),
    join(scripts, 'install-ios.ts'),
  )
  cpSync(join(import.meta.dirname, 'lib'), join(scripts, 'lib'), {
    recursive: true,
  })
  writeFileSync(join(config, 'Local.example.xcconfig'), '')
  writeFileSync(
    join(config, 'Local.xcconfig'),
    'DEVELOPMENT_TEAM = T\nHONOME_BUNDLE_ID_PREFIX = example.app\n',
  )
  const film = join(ios, 'Film')
  if (!options.omitFilm) {
    mkdirSync(film)
    for (const name of [
      'welcome-cards.mp4',
      'welcome-start.heic',
      'welcome-morning.heic',
      'welcome-noon.heic',
      'welcome-night.heic',
      'welcome-table.heic',
    ])
      writeFileSync(join(film, name), name)
  }
  const dictionary = join(ios, 'Regions')
  const regionTool = join(scripts, 'regions')
  mkdirSync(dictionary)
  mkdirSync(regionTool)
  const content = 'test dictionary'
  if (options.dictionary !== 'missing')
    writeFileSync(
      join(dictionary, 'regions.hnr'),
      options.dictionary === 'changed' ? 'changed' : content,
    )
  writeFileSync(
    join(regionTool, 'dictionary.sha256'),
    `${createHash('sha256').update(content).digest('hex')}\n`,
  )
  const git = (...args: string[]) =>
    execFileSync('git', args, { cwd: root }).toString().trim()
  git('init', '-q', '-b', 'main')
  git(
    'add',
    'apps/ios/Config/Local.example.xcconfig',
    'apps/ios/Scripts/regions/dictionary.sha256',
  )
  git(
    '-c',
    'user.name=Fixture',
    '-c',
    'user.email=fixture.invalid',
    '-c',
    'commit.gpgSign=false',
    '-c',
    'core.hooksPath=/dev/null',
    'commit',
    '-qm',
    '試験用',
  )
  const preload = join(root, 'preload.mjs')
  writeFileSync(
    preload,
    `
    import os from 'node:os'
    import { syncBuiltinESMExports } from 'node:module'
    os.homedir = () => ${JSON.stringify(home)}
    os.tmpdir = () => ${JSON.stringify(temp)}
    syncBuiltinESMExports()
  `,
  )
  const log = join(root, 'commands')
  const registered = join(root, 'registered')
  writeFileSync(registered, JSON.stringify(options.registered ?? []))
  const bundleId = options.kind === 'dev' ? 'example.app.dev' : 'example.app'
  const loginKeychain = join(home, 'fixture login.keychain-db')
  const expires = (offset = 7 * signingMargin) =>
    new Date(Date.now() + offset).toISOString()
  for (const [index, profile] of (options.localProfiles ?? []).entries()) {
    writeFileSync(
      join(profiles, `${index}.mobileprovision`),
      JSON.stringify({
        ExpirationDate: expires(profile.expiresIn),
        ProvisionedDevices: profile.devices,
        TeamIdentifier: [profile.team ?? 'T'],
        Entitlements: {
          'application-identifier': profile.appId ?? `T.${bundleId}`,
          'get-task-allow': profile.getTaskAllow ?? true,
        },
      }),
    )
  }
  const fakeCommand = `#!${process.execPath}
    const { appendFileSync, cpSync, mkdirSync, readFileSync, writeFileSync } = require('node:fs')
    const { basename, join } = require('node:path')
    const command = basename(process.argv[1])
    const args = process.argv.slice(2)
    const after = (key) => args[args.indexOf(key) + 1]
    const print = (value) => console.log(typeof value === 'string' ? value : JSON.stringify(value))
    const registered = ${JSON.stringify(registered)}
    const log = ${JSON.stringify(log)}
    const devices = JSON.parse(readFileSync(registered, 'utf8'))
    appendFileSync(log, JSON.stringify([command, ...args]) + '\\n')
    if (command === 'security' && args[0] === 'find-identity') {
      print(args.includes('-v') ? '0 valid identities found' : ${JSON.stringify(options.identity ?? '')})
    } else if (command === 'security' && args[0] === 'login-keychain') {
      print(JSON.stringify(${JSON.stringify(loginKeychain)}))
    } else if (command === 'security' && args[0] === 'find-certificate') {
      if (args.includes(${JSON.stringify(loginKeychain)})) print(${JSON.stringify(options.loginCertificates ?? wwdrG3)})
      if (args.includes('/Library/Keychains/System.keychain')) print(${JSON.stringify(options.systemCertificates ?? '')})
    } else if (command === 'security' && args[0] === 'cms') {
      print(readFileSync(after('-i'), 'utf8'))
    } else if (command === 'xcrun' && args[2] === 'info') {
      const target = after('--device')
      const first = target === 'First iPhone' || target === ${JSON.stringify(firstUdid)}
      const hardware = { udid: first ? ${JSON.stringify(firstUdid)} : ${JSON.stringify(secondUdid)}, reality: 'physical', platform: 'iOS' }
      print({ result: first ? { properties: { hardware } } : { hardwareProperties: hardware } })
    } else if (command === 'xcodebuild' && args[0] === 'build' &&
               args.includes('-allowProvisioningUpdates') && args.includes('-allowProvisioningDeviceRegistration')) {
      if (${JSON.stringify(options.offline ?? false)}) process.exit(1)
      const udid = after('-destination').split('=')[1]
      writeFileSync(registered, JSON.stringify([...devices, udid]))
    } else if (command === 'xcodebuild' && args[0] === 'archive') {
      if (!devices.length) {
        console.error('Your team has no devices from which to generate a provisioning profile.')
        process.exit(1)
      }
      const attempt = readFileSync(log, 'utf8').split('\\n')
        .filter((line) => line.startsWith('["xcodebuild","archive",')).length - 1
      const app = join(after('-archivePath'), 'Products/Applications/HONOME.app')
      mkdirSync(app, { recursive: true })
      cpSync('Film', join(app, 'Film'), { recursive: true })
      if (require('node:fs').existsSync('Regions')) cpSync('Regions', join(app, 'Regions'), { recursive: true })
      writeFileSync(join(app, 'Info.plist'), JSON.stringify({
        CFBundleVersion: '1', HONOMECommit: ${JSON.stringify(git('rev-parse', 'HEAD'))},
        CFBundleExecutable: 'HONOME', CFBundleIdentifier: ${JSON.stringify(bundleId)},
      }))
      writeFileSync(join(app, 'embedded.mobileprovision'), JSON.stringify({
        ExpirationDate: ${JSON.stringify(expires(options.archiveExpiresIn))},
        ProvisionedDevices: ${JSON.stringify(options.archiveDevices ?? [])}[attempt] ?? devices,
        TeamIdentifier: ['T'],
        Entitlements: { 'application-identifier': ${JSON.stringify(`T.${bundleId}`)}, 'get-task-allow': true },
      }))
    } else if (command === 'plutil' && args[0] === '-extract') {
      const payload = JSON.parse(readFileSync(args.at(-1) === '-' ? 0 : args.at(-1), 'utf8'))
      const value = args[1].split('.').reduce((object, key) => object?.[key], payload)
      if (value === undefined) process.exit(1)
      print(value)
    } else if (command === 'xcrun' && args[0] === 'dwarfdump') {
      print('UUID: AAAAAAAA-0000-0000-0000-000000000001 (arm64)')
    } else if (command !== 'xcrun' || args[2] !== 'install') {
      console.error('Unexpected command', command, args)
      process.exit(1)
    }
  `
  for (const tool of ['security', 'xcrun', 'xcodebuild', 'plutil'])
    writeFileSync(join(bin, tool), fakeCommand, { mode: 0o755 })
  return (...targets: string[]) => {
    writeFileSync(log, '')
    const result = spawnSync(
      process.execPath,
      [
        '--import',
        preload,
        join(scripts, 'install-ios.ts'),
        options.kind ?? 'daily',
        ...targets,
      ],
      {
        cwd: root,
        encoding: 'utf8',
        env: { ...process.env, PATH: [bin, process.env.PATH].join(delimiter) },
        // Only a guard against a hang, kept wide for a busy machine.
        timeout: 60_000,
      },
    )
    assert.ifError(result.error)
    const calls = readFileSync(log, 'utf8')
      .trim()
      .split('\n')
      .filter(Boolean)
      .map((line) => JSON.parse(line) as string[])
    return { ...result, calls, film, profiles: readdirSync(profiles) }
  }
}

test('a new Mac lets Xcode create an identity and register both iPhones before archiving once', (t) => {
  const install = installFixture(t)
  const result = install('First iPhone', secondUdid)
  assert.equal(result.status, 0, result.stderr)
  const builds = result.calls.filter(([command]) => command === 'xcodebuild')
  assert.deepEqual(
    builds.map((call) => call[1]),
    ['build', 'build', 'archive'],
  )
  for (const [call, udid] of [
    [builds[0], firstUdid],
    [builds[1], secondUdid],
  ] as const) {
    assert.ok(call)
    assert.ok(call.includes(`id=${udid}`))
    assert.ok(call.includes('-allowProvisioningUpdates'))
    assert.ok(call.includes('-allowProvisioningDeviceRegistration'))
  }
  const installs = result.calls.filter((call) => call[3] === 'install')
  assert.equal(installs.length, 2)
  assert.equal(installs[0]?.at(-1), installs[1]?.at(-1))
})

for (const [label, certificates] of [
  ['an empty keychain', ''],
  ['only an older WWDR generation', wwdrG2],
] as const) {
  test(`${label} triggers the WWDR instructions before running Xcode`, (t) => {
    const result = installFixture(t, { loginCertificates: certificates })(
      'First iPhone',
    )
    assert.equal(result.status, 1)
    assert.match(result.stderr, /WWDR.*G3|G3.*WWDR/i)
    assert.match(
      result.stderr,
      /https:\/\/www\.apple\.com\/certificateauthority\/AppleWWDRCAG3\.cer/,
    )
    assert.match(result.stderr, /login keychain/i)
    assert.deepEqual(
      result.calls.filter(([command]) => command === 'xcodebuild'),
      [],
    )
  })
}

test('G3 in the system keychain lets Xcode replace expired signing identities', (t) => {
  const result = installFixture(t, {
    loginCertificates: wwdrG2,
    systemCertificates: wwdrG3,
    identity: `Matching identities\n${identity} (CSSMERR_TP_CERT_EXPIRED)\n${identity.replace('Apple Development', 'iPhone Developer')} (CSSMERR_TP_CERT_EXPIRED)\n0 valid identities found`,
  })('First iPhone')
  assert.equal(result.status, 0, result.stderr)
  assert.ok(
    result.calls.some(
      ([tool, action]) => tool === 'xcodebuild' && action === 'archive',
    ),
  )
  assert.equal(
    result.calls.some(([, action]) => action === 'find-identity'),
    false,
  )
})

test('an archive with stale coverage provisions only the missing iPhone and archives again', (t) => {
  const result = installFixture(t, {
    registered: [firstUdid],
    localProfiles: [{ devices: [firstUdid, secondUdid] }],
    archiveDevices: [[firstUdid]],
  })('First iPhone', secondUdid)
  assert.equal(result.status, 0, result.stderr)
  const builds = result.calls.filter(([command]) => command === 'xcodebuild')
  assert.deepEqual(
    builds.map((call) => call[1]),
    ['archive', 'build', 'archive'],
  )
  assert.ok(builds[1]?.includes(`id=${secondUdid}`))
  const firstInstall = result.calls.findIndex((call) => call[3] === 'install')
  assert.ok(
    firstInstall >
      result.calls.findLastIndex(([command]) => command === 'xcodebuild'),
  )
  assert.equal(result.calls.filter((call) => call[3] === 'install').length, 2)
})

test('a new archive that expires in less than a day warns and is installed', (t) => {
  const result = installFixture(t, {
    registered: [firstUdid],
    localProfiles: [{ devices: [firstUdid] }],
    archiveExpiresIn: signingMargin / 2,
  })('First iPhone')
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stderr, /expires in less than 24 hours/i)
  assert.equal(result.calls.filter((call) => call[3] === 'install').length, 1)
})

test('a newly archived profile that has expired is refused before installing', (t) => {
  const result = installFixture(t, {
    registered: [firstUdid],
    localProfiles: [{ devices: [firstUdid] }],
    archiveExpiresIn: -signingMargin,
  })('First iPhone')
  assert.equal(result.status, 1)
  assert.match(result.stderr, /profile expired/i)
  assert.equal(
    result.calls.some((call) => call[3] === 'install'),
    false,
  )
})

test('adding an iPhone rebuilds a kept archive and only provisions the uncovered iPhone', (t) => {
  const install = installFixture(t, {
    registered: [firstUdid],
    localProfiles: [{ devices: [firstUdid] }],
  })
  const initial = install('First iPhone')
  assert.equal(initial.status, 0, initial.stderr)
  assert.deepEqual(
    initial.calls
      .filter(([command]) => command === 'xcodebuild')
      .map((call) => call[1]),
    ['archive'],
  )
  const result = install('First iPhone', secondUdid)
  assert.equal(result.status, 0, result.stderr)
  const builds = result.calls.filter(([command]) => command === 'xcodebuild')
  assert.deepEqual(
    builds.map((call) => call[1]),
    ['build', 'archive'],
  )
  assert.ok(builds[0]?.includes(`id=${secondUdid}`))
  const reused = install('First iPhone', secondUdid)
  assert.equal(reused.status, 0, reused.stderr)
  assert.equal(
    reused.calls.some(([command]) => command === 'xcodebuild'),
    false,
  )
})

test('an archive still missing one iPhone after one retry stops with recovery instructions', (t) => {
  const install = installFixture(t, {
    registered: [firstUdid, secondUdid],
    localProfiles: [{ devices: [firstUdid, secondUdid] }],
    archiveDevices: [[firstUdid], [firstUdid]],
  })
  const result = install('First iPhone', secondUdid)
  assert.equal(result.status, 1)
  assert.match(result.stderr, new RegExp(secondUdid))
  assert.match(result.stderr, /connect.*Xcode/i)
  assert.deepEqual(
    result.calls
      .filter(([command]) => command === 'xcodebuild')
      .map((call) => call[1]),
    ['archive', 'build', 'archive'],
  )
  assert.equal(
    result.calls.some((call) => call[3] === 'install'),
    false,
  )
})

const excludedProfiles = [
  ['another team', { team: 'U' }],
  ['another bundle ID', { appId: 'T.example.other' }],
  [
    'the daily bundle ID for a dev build',
    { appId: 'T.example.app', kind: 'dev' },
  ],
  ['a wildcard App ID', { appId: 'T.example.*' }],
  ['get-task-allow is false', { getTaskAllow: false }],
  ['an expired profile', { expiresIn: -signingMargin }],
  ['a profile that ends soon', { expiresIn: renewalMargin - 60_000 }],
] as const
for (const [label, overrides] of excludedProfiles) {
  test(`local provisioning does not reuse a profile with ${label}`, (t) => {
    const kind = 'kind' in overrides ? overrides.kind : 'daily'
    const result = installFixture(t, {
      kind,
      localProfiles: [{ devices: [firstUdid], ...overrides }],
    })('First iPhone')
    assert.equal(result.status, 0, result.stderr)
    const builds = result.calls.filter(([command]) => command === 'xcodebuild')
    assert.deepEqual(
      builds.map((call) => call[1]),
      ['build', 'archive'],
    )
    assert.ok(builds[0]?.includes(`id=${firstUdid}`))
    // Xcode keeps signing with a local profile of this app until it ends.
    assert.equal(result.profiles.length, 'expiresIn' in overrides ? 0 : 1)
  })
}

test('a profile that ends soon is put back and used when a new one cannot be made', (t) => {
  const result = installFixture(t, {
    offline: true,
    registered: [firstUdid],
    localProfiles: [{ devices: [firstUdid], expiresIn: signingMargin * 2 }],
  })('First iPhone')
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stderr, /could not make a new provisioning profile/i)
  assert.equal(result.profiles.length, 1)
  assert.equal(result.calls.filter((call) => call[3] === 'install').length, 1)
})

test('account settings select the build destination', () => {
  const settings = [
    'HONOME_API_BASE_URL = https:/$()/legacy.example.com',
    'HONOME_API_BASE_URL_DEVELOPMENT = https:/$()/dev.example.com',
    'HONOME_GOOGLE_CLIENT_ID_DEVELOPMENT = dev.apps.googleusercontent.com',
    'HONOME_GOOGLE_REDIRECT_SCHEME_DEVELOPMENT = com.googleusercontent.apps.dev',
    'HONOME_API_BASE_URL_PRODUCTION = https:/$()/api.example.com',
    'HONOME_GOOGLE_CLIENT_ID_PRODUCTION = prod.apps.googleusercontent.com',
    'HONOME_GOOGLE_REDIRECT_SCHEME_PRODUCTION = com.googleusercontent.apps.prod',
  ].join('\n')
  assert.deepEqual(accountSettingsOf(settings, 'dev'), {
    apiBaseURL: 'https:/$()/dev.example.com',
    googleClientId: 'dev.apps.googleusercontent.com',
    googleRedirectScheme: 'com.googleusercontent.apps.dev',
    distribution: 'direct',
  })
  assert.deepEqual(accountSettingsOf(settings, 'daily'), {
    apiBaseURL: 'https:/$()/api.example.com',
    googleClientId: 'prod.apps.googleusercontent.com',
    googleRedirectScheme: 'com.googleusercontent.apps.prod',
    distribution: 'direct',
  })
  assert.equal(
    accountSettingsOf(
      'HONOME_API_BASE_URL_DEVELOPMENT = https:/$()/dev.example.com',
      'daily',
    ).apiBaseURL,
    '',
  )
})

test('an archive is reused only with matching account configuration', () => {
  const settings = accountSettingsOf(
    [
      'HONOME_API_BASE_URL_PRODUCTION = https:/$()/api.example.com',
      'HONOME_GOOGLE_CLIENT_ID_PRODUCTION = example.apps.googleusercontent.com',
      'HONOME_GOOGLE_REDIRECT_SCHEME_PRODUCTION = com.googleusercontent.apps.example',
      'HONOME_DISTRIBUTION = direct',
    ].join('\n'),
    'daily',
  )
  const kept = { ...record, accountSettings: settings }
  const now = new Date('2026-12-22T00:00:00Z')
  assert.equal(
    whyNotReuse(kept, { ...wanted, accountSettings: settings }, now),
    undefined,
  )
  for (const field of [
    'apiBaseURL',
    'googleClientId',
    'googleRedirectScheme',
    'distribution',
  ] as const) {
    assert.match(
      whyNotReuse(
        kept,
        { ...wanted, accountSettings: { ...settings, [field]: 'changed' } },
        now,
      ) ?? '',
      /account build settings/,
    )
  }
})

test('recognizes UI testing flags including SDK conditions', () => {
  assert.equal(
    hasUITestingSetting('HONOME_UI_TESTING[sdk=iphonesimulator*] = YES'),
    true,
  )
  assert.equal(hasUITestingSetting('HONOME_UI_TESTING = 1 // test'), true)
  assert.equal(hasUITestingSetting('HONOME_UI_TESTING = NO'), false)
  assert.equal(hasUITestingSetting('// HONOME_UI_TESTING = YES'), false)
  assert.equal(isUITesting(undefined), false)
})

test('install stops before Xcode when the source checkout has no baked film', (t) => {
  const result = installFixture(t, { omitFilm: true })('First iPhone')
  assert.equal(result.status, 1)
  assert.match(result.stderr, /welcome-cards.mp4.*task film:ios/)
  assert.deepEqual(result.calls, [])
})

test('install rejects missing or changed dictionaries before Apple tools run', (t) => {
  for (const dictionary of ['missing', 'changed'] as const) {
    const result = installFixture(t, { dictionary })('First iPhone')
    assert.equal(result.status, 1)
    assert.match(result.stderr, /Regions\/regions.hnr.*task regions:ios/)
    assert.deepEqual(result.calls, [])
  }
})

test('install copies the film into the archive and rebuilds when it changes', (t) => {
  const install = installFixture(t, { registered: [firstUdid] })
  const first = install('First iPhone')
  assert.equal(first.status, 0, first.stderr)
  const app = first.calls.find((call) => call[3] === 'install')?.at(-1)
  assert.ok(app)
  assert.equal(
    readFileSync(join(app, 'Film/welcome-cards.mp4'), 'utf8'),
    'welcome-cards.mp4',
  )
  assert.equal(
    readFileSync(join(app, 'Regions/regions.hnr'), 'utf8'),
    'test dictionary',
  )
  const repeated = install('First iPhone')
  assert.equal(repeated.status, 0, repeated.stderr)
  assert.ok(!repeated.calls.some(([command]) => command === 'xcodebuild'))
  writeFileSync(join(first.film, 'welcome-cards.mp4'), 'replacement')
  writeFileSync(join(first.film, 'days-latte.jpg'), 'days photo')
  const rebuilt = install('First iPhone')
  assert.equal(rebuilt.status, 0, rebuilt.stderr)
  assert.ok(
    rebuilt.calls.some(
      ([command, action]) => command === 'xcodebuild' && action === 'archive',
    ),
  )
  assert.equal(
    readFileSync(join(app, 'Film/welcome-cards.mp4'), 'utf8'),
    'replacement',
  )
  assert.equal(
    readFileSync(join(app, 'Film/days-latte.jpg'), 'utf8'),
    'days photo',
  )
})

test('only a development archive compares an admin token digest', () => {
  const previous = 'HONOME_DEV_ADMIN_TOKEN = first-example'
  const changed = 'HONOME_DEV_ADMIN_TOKEN = second-example'
  const existing = accountSettingsOf(previous, 'dev')
  assert.match(existing.devAdminTokenDigest ?? '', /^[0-9a-f]{64}$/)
  assert.notEqual(
    existing.devAdminTokenDigest,
    accountSettingsOf(changed, 'dev').devAdminTokenDigest,
  )
  assert.ok(!JSON.stringify(existing).includes('first-example'))
  assert.deepEqual(
    accountSettingsOf(previous, 'daily'),
    accountSettingsOf(changed, 'daily'),
  )
})
