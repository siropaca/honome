import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  mkdir,
  mkdtemp,
  readFile,
  rename,
  rm,
  stat,
  writeFile,
} from 'node:fs/promises'
import { delimiter, join, resolve } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import {
  runSetupTool,
  type SetupDependencies,
  saveDevelopmentAdminToken,
  setupDevelopment,
} from '../scripts/setup-development.ts'
import { parsePlanetScale } from '../scripts/setup-development-db.ts'

const accountId = 'a'.repeat(32)
const admin =
  'postgresql://postgres.branch:fixture-db-password@fixture.pg.psdb.cloud:5432/postgres?sslmode=require&sslrootcert=system&sslnegotiation=direct'
const deployToken = 'fixture-deploy-token'
const oauth = 'fixture-wrangler-token'
const google = 'fixture.apps.googleusercontent.com'

/** Simulates the documented command and HTTP boundaries without opening a network connection. */
function fixture() {
  const terminal: string[] = []
  const secrets = new Map<string, string>()
  const variables = new Map<string, string>()
  const drives = new Map<string, { id: string; password: string }>()
  const local: string[] = []
  const commands: string[][] = []
  let custom = false
  let rules = [{ name: '*', type: 'tag', id: 1 }]
  let revision = 0
  let failDrive = false
  let rejectReadback = false
  const ids = { api: '1'.repeat(32), eraser: '2'.repeat(32) }
  const deps: SetupDependencies = {
    tty: true,
    tell: (message) => terminal.push(message),
    ask: async (prompt) =>
      prompt.includes('PlanetScale') ? admin : deployToken,
    readGoogle: async () => google,
    checkLocal: async () => {},
    saveLocal: async (token) => {
      local.push(token)
    },
    database: async (_target, stage) => {
      stage('DB の権限を確認')
      revision++
      return {
        migrator: new URL(
          admin.replace('fixture-db-password', `fixture-migration-${revision}`),
        ),
        api: new URL(
          admin.replace('fixture-db-password', `fixture-api-${revision}`),
        ),
        eraser: new URL(
          admin.replace('fixture-db-password', `fixture-eraser-${revision}`),
        ),
      }
    },
    run: (tool, args, input) => {
      commands.push([tool, ...args])
      if (tool === 'git') return 'git@github.com:fixture/honome.git'
      if (tool === 'wrangler') {
        if (args[0] === 'whoami')
          return JSON.stringify({
            loggedIn: true,
            authType: 'OAuth Token',
            accounts: [
              { id: 'b'.repeat(32), name: '対象外の試験用アカウント' },
              { id: accountId, name: 'HONOME 開発' },
            ],
          })
        if (args[0] === 'auth')
          return JSON.stringify({ type: 'oauth', token: oauth })
      }
      if (args[0] === 'auth') return ''
      if (args[0] === 'repo')
        return JSON.stringify({
          nameWithOwner: 'fixture/honome',
          viewerPermission: 'ADMIN',
          defaultBranchRef: { name: 'main' },
          isFork: false,
        })
      if (args[0] === 'secret' || args[0] === 'variable') {
        assert.equal(args.includes('--body'), false)
        assert.ok(input)
        ;(args[0] === 'secret' ? secrets : variables).set(args[2], input)
        return ''
      }
      const path = args[1]
      const method = args[args.indexOf('--method') + 1]
      if (path.split('?')[0].endsWith('/deployment-branch-policies')) {
        if (method === 'POST') {
          rules.push({ id: 2, name: 'main', type: 'branch' })
          return '{}'
        }
        return JSON.stringify([
          {
            branch_policies: rejectReadback
              ? [...rules, { id: 9, name: 'main', type: 'tag' }]
              : rules,
            total_count: rules.length,
          },
        ])
      }
      if (path.endsWith('/deployment-branch-policies/1')) {
        rules = rules.filter(({ id }) => id !== 1)
        return ''
      }
      if (path.split('?')[0].endsWith('/environments'))
        return JSON.stringify([
          {
            environments: custom ? [{ name: 'development' }] : [],
            total_count: custom ? 1 : 0,
          },
        ])
      if (method === 'PUT') {
        custom = true
        return '{}'
      }
      return JSON.stringify({
        deployment_branch_policy: {
          protected_branches: false,
          custom_branch_policies: custom,
        },
      })
    },
    fetch: async (input, init) => {
      const url = new URL(String(input))
      assert.equal(url.origin, 'https://api.cloudflare.com')
      const headers = new Headers(init?.headers)
      const method = init?.method ?? 'GET'
      if (url.pathname.endsWith('/workers/scripts')) {
        assert.equal(headers.get('authorization'), `Bearer ${deployToken}`)
        return Response.json({ success: true, result: [] })
      }
      assert.equal(headers.get('authorization'), `Bearer ${oauth}`)
      if (url.pathname.includes('/r2/'))
        return Response.json({
          success: true,
          result: { name: 'honome-dev-photos' },
        })
      if (method === 'GET')
        return Response.json({
          success: true,
          result: [...drives].map(([name, { id }]) => ({ name, id })),
          result_info: { total_pages: 1 },
        })
      const body = JSON.parse(String(init?.body))
      if (failDrive && body.name.endsWith('photo-eraser-db'))
        throw new Error(
          `${admin} ${deployToken} ${oauth} ${body.origin.password}`,
        )
      const id = body.name.endsWith('photo-eraser-db') ? ids.eraser : ids.api
      assert.equal(body.caching.disabled, true)
      assert.equal(method, drives.has(body.name) ? 'PUT' : 'POST')
      drives.set(body.name, { id, password: body.origin.password })
      return Response.json({
        success: true,
        result: {
          id,
          name: body.name,
          origin: body.origin,
          caching: body.caching,
        },
      })
    },
  }
  return {
    deps,
    terminal,
    secrets,
    variables,
    drives,
    local,
    commands,
    driveFailure: () => {
      failDrive = !failDrive
    },
    badReadback: () => {
      rejectReadback = true
    },
    secretSafe: () => {
      const visible = JSON.stringify({ terminal, commands })
      for (const secret of [
        admin,
        accountId,
        deployToken,
        oauth,
        google,
        ...secrets.values(),
        ...local,
        ...[...drives.values()].map(({ password }) => password),
      ])
        assert.ok(
          !visible.includes(secret),
          'A credential reached output or a command argument',
        )
    },
  }
}

test('retries rotate the passwords and align both Hyperdrives, GitHub and the local token', async () => {
  const f = fixture()
  f.driveFailure()
  assert.equal(await setupDevelopment(f.deps), false)
  assert.match(f.terminal.join(' '), /Hyperdrive/)
  assert.equal(f.secrets.size, 0)
  assert.equal(f.drives.size, 1)
  f.driveFailure()
  assert.equal(await setupDevelopment(f.deps), true)
  assert.equal(f.drives.get('honome-dev-db')?.password, 'fixture-api-2')
  assert.equal(
    f.drives.get('honome-dev-photo-eraser-db')?.password,
    'fixture-eraser-2',
  )
  assert.equal(f.secrets.get('CLOUDFLARE_ACCOUNT_ID'), accountId)
  assert.equal(f.secrets.get('CLOUDFLARE_API_TOKEN'), deployToken)
  assert.equal(f.secrets.get('DEV_GOOGLE_CLIENT_IDS'), google)
  assert.equal(
    new URL(f.secrets.get('DEV_MIGRATOR_DATABASE_URL') ?? '').password,
    'fixture-migration-2',
  )
  assert.equal(f.secrets.get('DEV_ADMIN_TOKEN'), f.local[0])
  assert.equal(f.variables.size, 2)
  assert.ok(!f.variables.has('DEV_DEPLOY_ENABLED'))
  f.secretSafe()
})

test('no secrets or variables are written until main-only without tags is verified', async () => {
  const f = fixture()
  f.badReadback()
  assert.equal(await setupDevelopment(f.deps), false)
  assert.equal(f.secrets.size, 0)
  assert.equal(f.variables.size, 0)
  assert.equal(f.local.length, 0)
  f.secretSafe()
})

test('stops without tools or prompts when there is no TTY', async () => {
  const f = fixture()
  assert.equal(await setupDevelopment({ ...f.deps, tty: false }), false)
  assert.equal(f.commands.length, 0)
})

test('only accepts the public direct PlanetScale administrator URL and normalizes TLS', () => {
  const target = parsePlanetScale(admin)
  assert.equal(target.admin.searchParams.get('sslmode'), 'verify-full')
  assert.equal(target.admin.searchParams.has('sslrootcert'), false)
  assert.equal(target.loginName('honome_setup_api'), 'honome_setup_api.branch')
  for (const input of [
    admin.replace(':5432', ':6432'),
    admin.replace('.pg.psdb.cloud', '.pg.psdb.cloud.example.net'),
    admin.replace('/postgres?', '/other?'),
    admin.replace('postgres.branch:', 'app.branch:'),
    `${admin}&host=elsewhere.invalid`,
    `${admin}&options=-c%20role%3Dother`,
  ])
    assert.throws(() => parsePlanetScale(input))
})

test('uses honome-dev and selects its exact development account without a prompt', async () => {
  const f = fixture()
  const prompts: string[] = []
  assert.equal(
    await setupDevelopment({
      ...f.deps,
      ask: async (prompt) => {
        prompts.push(prompt)
        return f.deps.ask(prompt)
      },
    }),
    true,
  )
  assert.equal(f.secrets.get('CLOUDFLARE_ACCOUNT_ID'), accountId)
  assert.deepEqual(
    f.commands.filter(([tool]) => tool === 'wrangler'),
    [
      ['wrangler', 'auth', 'token', '--json', '--profile', 'honome-dev'],
      ['wrangler', 'whoami', '--json'],
    ],
  )
  assert.equal(prompts.length, 2)
  assert.doesNotMatch(f.terminal.join(' '), /対象外の試験用アカウント/)
})

test('stops before entering credentials when there is no unique exact development account', async () => {
  for (const accounts of [
    [],
    [{ id: accountId, name: 'HONOME 開発 (別)' }],
    [
      { id: accountId, name: 'HONOME 開発' },
      { id: 'b'.repeat(32), name: 'HONOME 開発' },
    ],
  ]) {
    const f = fixture()
    let used = 0
    assert.equal(
      await setupDevelopment({
        ...f.deps,
        run: (tool, args, input) =>
          tool === 'wrangler' && args[0] === 'whoami'
            ? JSON.stringify({
                loggedIn: true,
                authType: 'OAuth Token',
                accounts,
              })
            : f.deps.run(tool, args, input),
        ask: async () => {
          used++
          return ''
        },
        fetch: async () => {
          used++
          throw new Error('Unexpected request')
        },
      }),
      false,
    )
    assert.equal(used, 0)
    assert.equal(f.secrets.size, 0)
    assert.match(f.terminal.join(' '), /HONOME 開発/)
    assert.doesNotMatch(f.terminal.join(' '), /別|wrangler login/)
    f.secretSafe()
  }
})

test('a missing named login only shows the command for creating honome-dev', async () => {
  const f = fixture()
  assert.equal(
    await setupDevelopment({
      ...f.deps,
      run: (tool, args, input) => {
        if (tool === 'wrangler') throw new Error(oauth)
        return f.deps.run(tool, args, input)
      },
    }),
    false,
  )
  assert.match(
    f.terminal.join(' '),
    /pnpm --filter @honome\/server exec wrangler auth create honome-dev/,
  )
  assert.equal(f.secrets.size, 0)
  f.secretSafe()
})

test('Wrangler with no honome-dev credential never uses an isolated default fixture', async (t) => {
  const directory = resolve(await mkdtemp('node_modules/.setup-profile-test-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const config = join(directory, 'config')
  const credentials = join(config, '.wrangler', 'config')
  await mkdir(credentials, { recursive: true })
  const cli = fileURLToPath(
    new URL('../node_modules/wrangler/bin/wrangler.js', import.meta.url),
  )
  /** Invokes the actual Wrangler with a disposable credential store and no remote endpoint. */
  function wrangler(...args: string[]) {
    return spawnSync(process.execPath, [cli, ...args], {
      cwd: directory,
      encoding: 'utf8',
      // Only a guard against a hang. Wrangler can take many seconds to start on a busy machine.
      timeout: 60_000,
      env: {
        PATH: process.env.PATH,
        HOME: directory,
        XDG_CONFIG_HOME: config,
        XDG_STATE_HOME: join(directory, 'state'),
        XDG_CACHE_HOME: join(directory, 'cache'),
        CLOUDFLARE_AUTH_PROFILE: 'honome-dev',
        CLOUDFLARE_AUTH_USE_KEYRING: 'false',
        CLOUDFLARE_API_BASE_URL: 'http://127.0.0.1:0',
        WRANGLER_SEND_METRICS: 'false',
        WRANGLER_WRITE_LOGS: 'false',
        CI: 'true',
      },
    })
  }
  /** Ensures the identity command fails as unauthenticated without using any account. */
  function assertMissing() {
    const identity = wrangler('whoami', '--json')
    assert.equal(identity.status, 1)
    assert.deepEqual(JSON.parse(identity.stdout), { loggedIn: false })
    const token = wrangler('auth', 'token', '--json', '--profile', 'honome-dev')
    assert.equal(token.status, 1)
    assert.doesNotMatch(token.stdout + token.stderr, /isolated-profile-fixture/)
  }
  assertMissing()
  const named = join(credentials, 'honome-dev.toml')
  await writeFile(
    named,
    'oauth_token = "isolated-profile-fixture"\nexpiration_time = "2099-01-01T00:00:00.000Z"\n',
  )
  const token = wrangler('auth', 'token', '--json', '--profile', 'honome-dev')
  assert.equal(token.status, 0)
  assert.deepEqual(JSON.parse(token.stdout), {
    type: 'oauth',
    token: 'isolated-profile-fixture',
  })
  await rename(named, join(credentials, 'default.toml'))
  assertMissing()
})

test('pins the named profile in the Wrangler child environment', async (t) => {
  const directory = resolve(await mkdtemp('node_modules/.setup-tool-test-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const path = process.env.PATH ?? ''
  process.env.PATH = [directory, path].join(delimiter)
  t.after(() => {
    process.env.PATH = path
  })
  await writeFile(
    join(directory, 'wrangler'),
    `#!${process.execPath}
process.stdout.write(process.env.CLOUDFLARE_AUTH_PROFILE ?? '');
`,
    { mode: 0o700 },
  )
  assert.equal(runSetupTool('wrangler', ['whoami', '--json']), 'honome-dev')
})

test('the process runner sends values only on stdin and suppresses tool errors', async (t) => {
  const directory = resolve(await mkdtemp('node_modules/.setup-tool-test-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const path = process.env.PATH ?? ''
  process.env.PATH = [directory, path].join(delimiter)
  t.after(() => {
    process.env.PATH = path
  })
  await writeFile(
    join(directory, 'gh'),
    `#!${process.execPath}
const fs = require('node:fs');
const secret = fs.readFileSync(0, 'utf8');
if (process.argv.includes(secret) || Object.values(process.env).includes(secret)) process.exit(2);
if (process.argv[2] === 'fail') { console.error(secret); process.exit(1); }
console.log(JSON.stringify({ bytes: Buffer.byteLength(secret) }));
`,
    { mode: 0o700 },
  )
  assert.deepEqual(
    JSON.parse(runSetupTool('gh', ['secret', 'set', 'FIXTURE'], deployToken)),
    { bytes: deployToken.length },
  )
  assert.throws(() => runSetupTool('gh', ['fail'], deployToken), {
    message: 'Tool failed',
  })
})

test('rotates the local remote-admin token atomically with mode 0600', async (t) => {
  const directory = await mkdtemp('node_modules/.setup-local-test-')
  t.after(() => rm(directory, { recursive: true, force: true }))
  const local = join(directory, '.dev.vars')
  await writeFile(local, 'DEV_ADMIN_TOKEN=fixture-local\n')
  await saveDevelopmentAdminToken(directory, 'fixture-old')
  await saveDevelopmentAdminToken(directory, 'fixture-rotated')
  const deployed = join(directory, '.dev.vars.deployed-development')
  assert.equal((await stat(deployed)).mode & 0o777, 0o600)
  assert.equal(
    await readFile(deployed, 'utf8'),
    'DEV_ADMIN_TOKEN=fixture-rotated\n',
  )
  assert.equal(await readFile(local, 'utf8'), 'DEV_ADMIN_TOKEN=fixture-local\n')
})
