import { type ChildProcess, spawn } from 'node:child_process'
import { once } from 'node:events'
import { createInterface } from 'node:readline'

const swift = [
  'test',
  '--jobs',
  '4',
  '--package-path',
  'apps/ios/Packages/HONOMEKit',
]

/** Waits for the test fixture's OS-assigned loopback port. */
async function ready(server: ChildProcess): Promise<string> {
  if (!server.stdout) throw new Error('Fixture output unavailable')
  const lines = createInterface({ input: server.stdout })
  for await (const line of lines) {
    const match = /^READY ([1-9][0-9]*)$/.exec(line)
    if (match?.[1]) return match[1]
  }
  throw new Error('Fixture exited before listening')
}

/** Runs the regular Swift suite or one small batch of convergence cases. */
async function run(
  port: string,
  args: string[],
  overrides: Record<string, string>,
  onChild: (child: ChildProcess) => void,
) {
  const child = spawn('swift', [...swift, ...args], {
    stdio: 'inherit',
    env: {
      ...process.env,
      HONOME_RECORD_PORT: port,
      HONOME_RECORD_LOCAL: '1',
      ...overrides,
    },
  })
  onChild(child)
  const [code, signal] = await once(child, 'exit')
  if (code !== 0) throw new Error(`Swift tests failed (${signal ?? code})`)
}

/** Runs only the real-server app scenarios on the simulator explicitly supplied by the caller. */
async function runUI(
  port: string,
  manifest: string,
  simulator: string,
  result: string,
  selected: readonly string[],
  register: (child: ChildProcess) => void,
) {
  const tests = [
    'BlockedOriginalsDoNotBlockRecordDelivery',
    'DishCardClosesAfterRemoteRemoval',
    'DishDraftMovesToForegroundWindow',
    'DishDraftSurvivesLogout',
    'DishDraftSurvivesSessionExpiry',
    'DuplicateRemovalAndAdditionDuringMealConfirmation',
    'EarlierMeal',
    'ExpiredCaptureAndDraftReturnOnlyToOwner',
    'ExpiredNoticeOpensReauthentication',
    'ExpiryWaitsForPreviewSave',
    'OfflineRemovalDoesNotResurrect',
    'OfflineBandSaysSyncLater',
    'OnlineClearsBadgeAndCountsRemoval',
    'MealMemoResumesAfterAReplacementArrives',
    'OpenCardPlacePickerRebasesOnReceivedPlace',
    'OpenFeelingCanSaveAfterSessionExpiry',
    'OtherAccountSignOutWarning',
    'ReconnectAndAccountIsolation',
    'ReleasedOriginalOnScreen',
    'ReopensRemovedMealMemoAfterRelaunch',
    'SaveTiming',
    'SettingsRetriesUnknownFailure',
    'SingleDishQuestionOpensTheFeelingPickerOnce',
    'WrittenDishInQuestionBandAndSettings',
  ]
  const child = spawn(
    'xcodebuild',
    [
      'test-without-building',
      '-jobs',
      '4',
      '-xctestrun',
      manifest,
      '-destination',
      `id=${simulator}`,
      '-parallel-testing-enabled',
      'NO',
      '-resultBundlePath',
      result,
      ...(selected.length ? selected : tests).map(
        (test) =>
          `-only-testing:HONOMEUITests/RecordScreenTests/testLiveSync${test}`,
      ),
    ],
    {
      stdio: 'inherit',
      env: {
        ...process.env,
        TEST_RUNNER_HONOME_RECORD_UI_BASE: `http://127.0.0.1:${port}`,
      },
    },
  )
  register(child)
  const [code, signal] = await once(child, 'exit')
  if (code !== 0) throw new Error(`App UI tests failed (${signal ?? code})`)
}

/** Initializes independent PGlite lanes before the Swift HTTP deadlines start. */
async function warmLanes(port: string, lanes: string[]) {
  for (let index = 0; index < lanes.length; index += 2) {
    await Promise.all(
      lanes.slice(index, index + 2).map(async (lane) => {
        const response = await fetch(
          `http://127.0.0.1:${port}${lane}/v1/health`,
          { signal: AbortSignal.timeout(120_000) },
        )
        if (!response.ok)
          throw new Error(`Fixture lane failed (${response.status})`)
        await response.arrayBuffer()
      }),
    )
  }
}

/** Owns one fixture for this invocation and shuts it down on every exit path. */
async function main() {
  const all = process.argv[2] === '--all'
  const ui = process.argv[2] === '--ui'
  const filtering = process.argv[2] === '--filter'
  const filter = process.argv[3]
  const [, , , manifest, simulator, result, ...selected] = process.argv
  if (
    ui
      ? !manifest ||
        !simulator?.match(/^[0-9a-f-]{36}$/i) ||
        !result ||
        selected.some((name) => !/^[A-Za-z][A-Za-z0-9]*$/.test(name))
      : filtering
        ? !filter || process.argv.length !== 4
        : process.argv.length !== (all ? 3 : 2)
  )
    throw new Error(
      'Expected --all, --filter <Swift test pattern>, or --ui <xctestrun> <simulator UUID> <xcresult> [test suffix ...]',
    )
  const server = spawn(
    process.execPath,
    ['apps/server/test/record-sync-fixture.ts'],
    {
      stdio: ['ignore', 'pipe', 'inherit'],
      env: {
        ...process.env,
        HONOME_RECORD_PORT: '0',
        HONOME_RECORD_UI_TESTS: ui ? '1' : '0',
      },
    },
  )
  const exited = once(server, 'exit')
  const peer =
    all || ui
      ? undefined
      : spawn('python3', ['apps/ios/Scripts/slow-photo-peer.py'], {
          stdio: ['ignore', 'pipe', 'inherit'],
        })
  const peerExited = peer ? once(peer, 'exit') : undefined
  let child: ChildProcess | undefined
  /** Retains the Swift process for signal-driven cleanup. */
  const register = (next: ChildProcess) => {
    child = next
  }
  /** Terminates only the processes that this invocation still owns. */
  const stop = () => {
    if (child?.exitCode === null && child.signalCode === null) child.kill()
    if (server.exitCode === null && server.signalCode === null) server.kill()
    if (peer?.exitCode === null && peer.signalCode === null) peer.kill()
  }
  process.once('SIGTERM', stop)
  process.once('SIGINT', stop)
  try {
    const [port, peerPort] = await Promise.all([
      ready(server),
      peer && ready(peer),
    ])
    if (ui && manifest && simulator && result) {
      await warmLanes(port, [''])
      await runUI(port, manifest, simulator, result, selected, register)
      return
    }
    if (!all) {
      await warmLanes(port, [
        '',
        '/loss',
        '/review',
        '/written',
        '/selected',
        '/seed1',
        '/seed2',
      ])
      await run(
        port,
        filter ? ['--filter', filter] : [],
        {
          HONOME_SYNC_FIRST_SEED: '1',
          HONOME_SYNC_LAST_SEED: '2',
          HONOME_SYNC_LOSS_TEST: '1',
          HONOME_TRANSFER_PORT: peerPort ?? '',
        },
        register,
      )
      return
    }
    await warmLanes(port, ['/seed0', '/seed1', '/seed2', '/seed3'])
    for (let first = 1; first <= 128; first += 4) {
      console.log(`記録同期の乱数試験 ${first}〜${first + 3}`)
      await run(
        port,
        [
          ...(first === 1 ? [] : ['--skip-build']),
          '--filter',
          'seededRecordRecovery',
        ],
        {
          HONOME_SYNC_FIRST_SEED: String(first),
          HONOME_SYNC_LAST_SEED: String(first + 3),
          HONOME_SYNC_LOSS_TEST: '0',
        },
        register,
      )
    }
  } finally {
    stop()
    await Promise.all([exited, peerExited])
    process.removeListener('SIGTERM', stop)
    process.removeListener('SIGINT', stop)
  }
}

await main()
