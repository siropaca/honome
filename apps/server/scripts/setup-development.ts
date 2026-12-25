import { spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtemp, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { createInterface } from 'node:readline/promises'
import { Writable } from 'node:stream'
import { fileURLToPath } from 'node:url'
import { parseEnv } from 'node:util'
import {
  type DatabaseTarget,
  type DevelopmentConnections,
  parsePlanetScale,
  setupDatabase,
} from './setup-development-db.ts'
import {
  checkRepository,
  cloudflare,
  configureHyperdrive,
  type RunTool,
  restrictDevelopment,
  wranglerAccounts,
  wranglerToken,
  writeDevelopment,
} from './setup-development-services.ts'

const serverDir = fileURLToPath(new URL('../', import.meta.url))
const localName = '.dev.vars.deployed-development'
const developmentName = 'HONOME 開発'

export interface SetupDependencies {
  tty: boolean
  signal?: AbortSignal
  tell(message: string): void
  ask(prompt: string): Promise<string>
  run: RunTool
  fetch: typeof fetch
  readGoogle(): Promise<string | undefined>
  checkLocal(): Promise<void>
  saveLocal(token: string): Promise<void>
  database(
    target: DatabaseTarget,
    stage: (label: string) => void,
  ): Promise<DevelopmentConnections>
}

/** Provisions development resources and reports only the fixed name of a failed step. */
export async function setupDevelopment(
  deps: SetupDependencies,
): Promise<boolean> {
  if (!deps.tty) {
    deps.tell('端末で直接 task server:setup-dev を流してください。')
    return false
  }
  let step = 'GitHub の認証と対象リポジトリの確認'
  /** Updates the public label without including a tool response. */
  const stage = (label: string) => {
    step = label
    deps.signal?.throwIfAborted()
  }
  try {
    const repo = checkRepository(deps.run)
    stage('Wrangler のログイン確認')
    const identity = await Promise.resolve()
      .then(() => ({
        accounts: wranglerAccounts(deps.run),
        oauth: wranglerToken(deps.run),
      }))
      .catch(() => undefined)
    if (!identity) {
      deps.tell(
        'Wrangler のログインを確認できません。wrangler login を流してください。',
      )
      return false
    }
    const display = (name: string) =>
      name.replace(/[\p{Cc}\p{Cf}]/gu, '').slice(0, 100)
    let selected = identity.accounts[0]
    if (identity.accounts.length > 1) {
      stage('Cloudflare の開発アカウントの選択')
      for (const [index, item] of identity.accounts.entries())
        deps.tell(`${index + 1}. ${display(item.name)}`)
      const number = await deps.ask('開発に使うアカウントの番号')
      selected = identity.accounts[Number(number) - 1]
      if (!/^[1-9][0-9]*$/.test(number) || !selected)
        throw new Error('Invalid selection')
    }
    if (selected.name !== developmentName) {
      stage('Cloudflare の開発アカウントの確認')
      if (
        (await deps.ask(`「${display(selected.name)}」で続ける場合は yes`)) !==
        'yes'
      )
        throw new Error('Account declined')
    }
    const cloud = cloudflare(deps.fetch, identity.oauth, selected.id)
    stage('開発 R2 バケットの確認')
    const { result: bucket } = await cloud('/r2/buckets/honome-dev-photos')
    if (
      typeof bucket !== 'object' ||
      bucket === null ||
      !('name' in bucket) ||
      bucket.name !== 'honome-dev-photos'
    )
      throw new Error('Unexpected development bucket')
    stage('開発 DB の管理者接続の入力')
    const target = parsePlanetScale(
      await deps.ask('PlanetScale の開発 DB の管理者接続文字列'),
    )
    stage('Cloudflare の配備トークンの確認')
    const deployToken = await deps.ask('Cloudflare の開発用配備トークン')
    if (!deployToken || /\s/.test(deployToken))
      throw new Error('Missing deployment token')
    await cloudflare(deps.fetch, deployToken, selected.id)('/workers/scripts')
    stage('Google の開発クライアント ID の確認')
    const google =
      (await deps.readGoogle()) ||
      (await deps.ask(
        'Google の開発用 OAuth クライアント ID（複数はカンマ区切り）',
      ))
    const googleIds = google.split(',').map((id) => id.trim())
    if (
      googleIds.some(
        (id) => !/^[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com$/.test(id),
      )
    )
      throw new Error('Invalid Google client ID')
    stage('管理用トークンの手元の保存先の確認')
    await deps.checkLocal()

    const connections = await deps.database(target, stage)
    stage('API 用 Hyperdrive の設定')
    const apiId = await configureHyperdrive(
      cloud,
      'honome-dev-db',
      connections.api,
    )
    stage('写真消去用 Hyperdrive の設定')
    const eraserId = await configureHyperdrive(
      cloud,
      'honome-dev-photo-eraser-db',
      connections.eraser,
    )
    if (apiId === eraserId) throw new Error('Hyperdrive bindings overlap')
    stage('GitHub の development を main ブランチだけに制限')
    restrictDevelopment(deps.run, repo)
    const adminToken = randomBytes(32).toString('hex')
    stage('GitHub の development への鍵と変数の登録')
    writeDevelopment(
      deps.run,
      repo,
      {
        CLOUDFLARE_ACCOUNT_ID: selected.id,
        DEV_MIGRATOR_DATABASE_URL: connections.migrator.href,
        CLOUDFLARE_API_TOKEN: deployToken,
        DEV_GOOGLE_CLIENT_IDS: googleIds.join(','),
        DEV_ADMIN_TOKEN: adminToken,
      },
      { DEV_HYPERDRIVE_ID: apiId, DEV_PHOTO_ERASER_HYPERDRIVE_ID: eraserId },
    )
    stage('管理用トークンの手元への保存')
    await deps.saveLocal(adminToken)
    deps.tell('DB の権限、Hyperdrive、GitHub の development を設定しました。')
    deps.tell(
      'DEV_DEPLOY_ENABLED は現在の設定のままです。配備を始めるときに GitHub で有効にしてください。',
    )
    return true
  } catch {
    deps.tell(
      `「${step}」で止まりました。確認後に同じコマンドを流すと設定をそろえ直します。`,
    )
    return false
  }
}

/** Runs a CLI with bounded output, with input passed only on a pipe. */
export const runSetupTool: RunTool = (tool, args, input) => {
  const env = {
    ...process.env,
    GH_HOST: 'github.com',
    GH_PROMPT_DISABLED: '1',
    GH_NO_UPDATE_NOTIFIER: '1',
    GH_NO_EXTENSION_UPDATE_NOTIFIER: '1',
    WRANGLER_SEND_METRICS: 'false',
    WRANGLER_WRITE_LOGS: 'false',
    WRANGLER_LOG_SANITIZE: 'true',
    WRANGLER_LOG: 'error',
    CLOUDFLARE_LOAD_DEV_VARS_FROM_DOT_ENV: 'false',
    CI: 'true',
  }
  for (const key of [
    'GH_DEBUG',
    'GH_FORCE_TTY',
    'GH_TOKEN',
    'GITHUB_TOKEN',
    'NODE_DEBUG',
    'NODE_DEBUG_NATIVE',
    'CLOUDFLARE_API_TOKEN',
    'CLOUDFLARE_API_KEY',
    'CLOUDFLARE_EMAIL',
    'CLOUDFLARE_ACCOUNT_ID',
    'CF_API_TOKEN',
    'CF_API_KEY',
    'CF_EMAIL',
    'CF_ACCOUNT_ID',
  ])
    delete (env as NodeJS.ProcessEnv)[key]
  const result = spawnSync(tool, args, {
    cwd: serverDir,
    env,
    input: input ?? '',
    encoding: 'utf8',
    stdio: ['pipe', 'pipe', 'ignore'],
    timeout: 45_000,
    maxBuffer: 2 * 1024 * 1024,
  })
  if (result.status !== 0) throw new Error('Tool failed')
  return result.stdout
}

/** Atomically replaces the local token without widening its file permissions. */
export async function saveDevelopmentAdminToken(
  directory: string,
  token: string,
): Promise<void> {
  const temporary = await mkdtemp(join(directory, '.dev.vars.setup-'))
  try {
    const file = join(temporary, 'admin')
    await writeFile(file, `DEV_ADMIN_TOKEN=${token}\n`, {
      mode: 0o600,
      flag: 'wx',
    })
    await rename(file, join(directory, localName))
  } finally {
    await rm(temporary, { recursive: true, force: true })
  }
}

/** Accepts input from the terminal without echoing a value or retaining line history. */
async function terminalSetup() {
  if (!process.stdin.isTTY || !process.stderr.isTTY) {
    console.error('端末で直接 task server:setup-dev を流してください。')
    process.exitCode = 1
    return
  }
  const invisible = new Writable({ write: (_chunk, _encoding, done) => done() })
  const terminal = createInterface({
    input: process.stdin,
    output: invisible,
    terminal: true,
    historySize: 0,
  })
  const closed = new AbortController()
  terminal.on('close', () => closed.abort())
  terminal.on('SIGINT', () => terminal.close())
  try {
    /** Checks for an interrupt before starting another external tool. */
    const run: RunTool = (...args) => {
      closed.signal.throwIfAborted()
      return runSetupTool(...args)
    }
    const ok = await setupDevelopment({
      tty: true,
      signal: closed.signal,
      tell: (message) => console.error(message),
      ask: async (prompt) => {
        process.stderr.write(`${prompt}（入力は表示されません）: `)
        try {
          return (await terminal.question('', { signal: closed.signal })).trim()
        } finally {
          process.stderr.write('\n')
        }
      },
      run,
      fetch,
      database: setupDatabase,
      readGoogle: async () => {
        try {
          return parseEnv(await readFile(join(serverDir, '.dev.vars'), 'utf8'))
            .GOOGLE_CLIENT_IDS
        } catch (failure) {
          if (
            typeof failure === 'object' &&
            failure !== null &&
            'code' in failure &&
            failure.code === 'ENOENT'
          )
            return undefined
          throw failure
        }
      },
      checkLocal: async () => {
        if (
          run('git', ['check-ignore', '--', localName]).trim() !== localName ||
          run('git', ['ls-files', '--', localName]).trim()
        )
          throw new Error('Local credential path is tracked')
      },
      saveLocal: (token) => saveDevelopmentAdminToken(serverDir, token),
    })
    if (!ok) process.exitCode = 1
  } finally {
    terminal.close()
  }
}

if (import.meta.main) {
  await terminalSetup().catch(() => {
    console.error('開発環境の設定を開始できませんでした。')
    process.exitCode = 1
  })
}
