import { spawnSync } from 'node:child_process'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { readMigrations } from '../src/db/migrate.ts'
import { deploymentReady, developmentConfigs } from './development-config.ts'

const dryRun = process.argv[2] === '--dry-run'
const env = process.env

/** Runs deployment commands without forwarding tool errors that may contain resource identifiers. */
function run(command: string, args: string[], dry = false) {
  const safeEnv = dry ? { PATH: env.PATH, HOME: env.HOME } : env
  const result = spawnSync(command, args, {
    env: { ...safeEnv, WRANGLER_SEND_METRICS: 'false' },
    stdio: dry ? 'inherit' : 'ignore',
  })
  if (result.status !== 0) throw new Error('Deployment command failed')
}

/** Validates the locked inputs or deploys the configured development resources in order. */
async function deploy() {
  if (!dryRun && !deploymentReady(env)) {
    console.log('開発環境の設定がそろうまで配備を見送ります。')
    return
  }
  const configs = developmentConfigs(
    dryRun ? '0'.repeat(32) : (env.DEV_HYPERDRIVE_ID ?? ''),
  )
  await readMigrations()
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
      run('node', ['scripts/migrate.ts'])
      run('node', ['scripts/register-documents.ts'])
    }
    for (const [worker, config] of Object.entries(configs)) {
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
  console.error('開発環境の配備処理に失敗しました。')
  process.exitCode = 1
}
