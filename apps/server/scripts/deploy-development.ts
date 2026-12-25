import { spawnSync } from 'node:child_process'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { readMigrations } from '../src/db/migrate.ts'
import { deploymentReady, developmentConfigs } from './development-config.ts'

const dryRun = process.argv[2] === '--dry-run'
const env = process.env
let stage = '配備設定の確認'

/** Runs deployment commands without forwarding tool errors that may contain resource identifiers. */
function run(command: string, args: string[], dry = false) {
  const safeEnv = dry ? { PATH: env.PATH, HOME: env.HOME } : env
  const result = spawnSync(command, args, {
    env: { ...safeEnv, WRANGLER_SEND_METRICS: 'false' },
    stdio: dry ? 'inherit' : 'ignore',
  })
  if (result.status !== 0) throw new Error('Deployment command failed')
}

/** Skips obsolete jobs using the remote ref at the deployment boundary. */
function currentMain() {
  stage = 'main の先頭の確認'
  const sha = env.GITHUB_SHA ?? ''
  if (!/^[0-9a-f]{40}$/.test(sha)) throw new Error('Missing GitHub revision')
  const remote = spawnSync(
    'git',
    ['ls-remote', '--exit-code', 'origin', 'refs/heads/main'],
    {
      env: { PATH: env.PATH, HOME: env.HOME, GIT_TERMINAL_PROMPT: '0' },
      encoding: 'utf8',
      timeout: 15_000,
    },
  )
  if (remote.status !== 0) throw new Error('Could not read main')
  if (remote.stdout.trim() === `${sha}\trefs/heads/main`) return true
  console.log('main の先頭が進んだため、開発環境の配備を見送ります。')
  return false
}

/** Validates the locked inputs or deploys the configured development resources in order. */
async function deploy() {
  if (!dryRun && env.DEV_DEPLOY_ENABLED !== 'true') {
    console.log('開発環境の設定がそろうまで配備を見送ります。')
    return
  }
  if (!dryRun && !deploymentReady(env))
    throw new Error('Incomplete development settings')
  if (!dryRun && !currentMain()) return
  stage = '配備設定の確認'
  const configs = developmentConfigs(
    dryRun ? '0'.repeat(32) : (env.DEV_HYPERDRIVE_ID ?? ''),
    dryRun ? '1'.repeat(32) : (env.DEV_PHOTO_ERASER_HYPERDRIVE_ID ?? ''),
    dryRun ? '2'.repeat(32) : (env.DEV_USAGE_ERASER_HYPERDRIVE_ID ?? ''),
  )
  stage = 'マイグレーションのロックの確認'
  await readMigrations()
  stage = '一時ファイルの準備'
  const directory = await mkdtemp('node_modules/.honome-deploy-')
  try {
    const secretsPath = join(directory, 'worker-secrets.json')
    if (!dryRun) {
      await writeFile(
        secretsPath,
        JSON.stringify({
          GOOGLE_CLIENT_IDS: env.DEV_GOOGLE_CLIENT_IDS,
          ...(env.DEV_ADMIN_TOKEN
            ? { DEV_ADMIN_TOKEN: env.DEV_ADMIN_TOKEN }
            : {}),
        }),
        { mode: 0o600 },
      )
      stage = 'DB のマイグレーション'
      run('node', ['scripts/migrate.ts'])
      stage = 'DB の表への権限付与'
      run('node', ['scripts/grant-database.ts'])
      stage = '同意文書の登録'
      run('node', ['scripts/register-documents.ts'])
    }
    for (const [worker, config] of configs) {
      if (!dryRun && !currentMain()) return
      stage = {
        photos: '写真用 Worker の配備',
        api: 'API Worker の配備',
        eraser: '消去用 Worker の配備',
        usageExpiry: '使い方の期限処理 Worker の配備',
      }[worker]
      const file = join(directory, `${worker}.json`)
      await writeFile(file, JSON.stringify(config))
      run(
        'pnpm',
        [
          'exec',
          'wrangler',
          'deploy',
          '--config',
          file,
          ...(dryRun
            ? ['--dry-run', '--outdir', join(directory, worker)]
            : worker === 'api'
              ? ['--secrets-file', secretsPath]
              : []),
        ],
        dryRun,
      )
    }
    console.log(
      dryRun
        ? '開発環境の配備設定を検査しました。'
        : '開発環境に配備しました。',
    )
  } finally {
    await rm(directory, { recursive: true, force: true })
  }
}

try {
  await deploy()
} catch {
  console.error(`開発環境の配備処理が「${stage}」で止まりました。`)
  process.exitCode = 1
}
