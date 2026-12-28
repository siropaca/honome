import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { test } from 'node:test'
import {
  deploymentReady,
  developmentConfigs,
} from '../scripts/development-config.ts'

test('the deployment prerequisites require every configured credential', () => {
  assert.equal(deploymentReady({}), false)
  assert.equal(
    deploymentReady({
      CLOUDFLARE_ACCOUNT_ID: 'test',
      CLOUDFLARE_API_TOKEN: 'test',
      DEV_HYPERDRIVE_ID: 'test',
      DEV_GOOGLE_CLIENT_IDS: 'test',
    }),
    false,
  )
})

test('the API can only reach photos through the private Worker', () => {
  const [[, photos], [, api]] = developmentConfigs(
    '0'.repeat(32),
    '1'.repeat(32),
  )
  assert.deepEqual(api.hyperdrive, [
    { binding: 'DATABASE', id: '0'.repeat(32) },
  ])
  assert.deepEqual(api.services, [
    { binding: 'PHOTO_WORKER', service: 'honome-photos-dev' },
  ])
  assert.equal('r2_buckets' in api, false)
  assert.equal(photos.workers_dev, false)
  assert.equal(photos.preview_urls, false)
  assert.deepEqual(photos.r2_buckets, [
    { binding: 'PHOTOS', bucket_name: 'honome-dev-photos' },
  ])
  assert.equal(api.observability.logs.invocation_logs, false)
  assert.deepEqual(api.triggers.crons, ['0 19 * * *'])
  assert.deepEqual(photos.triggers.crons, [])
})

test('the declared deploy sequence creates the bound Worker first', () => {
  assert.deepEqual(
    developmentConfigs('0'.repeat(32), '1'.repeat(32)).map(
      ([worker]) => worker,
    ),
    ['photos', 'api', 'eraser'],
  )
})

test('only the photo Worker can transform photos and the preview budget matches local', async () => {
  const [[, photos], [, api], [, eraser]] = developmentConfigs(
    '0'.repeat(32),
    '1'.repeat(32),
  )
  assert.deepEqual(photos.images, { binding: 'IMAGES' })
  assert.equal('images' in api, false)
  assert.equal('images' in eraser, false)
  const preview = api.ratelimits.find(
    ({ name }) => name === 'PHOTO_PREVIEW_LIMIT',
  )
  const original = api.ratelimits.find(
    ({ name }) => name === 'PHOTO_TRANSFER_LIMIT',
  )
  assert.ok(preview && original)
  assert.deepEqual(preview.simple, { limit: 600, period: 60 })
  assert.notEqual(preview.namespace_id, original.namespace_id)
  const local = await readFile(
    new URL('../scripts/local.ts', import.meta.url),
    'utf8',
  )
  assert.equal(
    Number(/\bphotoPreview:\s*(\d+)/.exec(local)?.[1]),
    preview.simple.limit,
  )
})

test('an enabled job with missing credentials fails at prerequisites', () => {
  const result = spawnSync(
    process.execPath,
    ['scripts/deploy-development.ts'],
    {
      env: { PATH: process.env.PATH, DEV_DEPLOY_ENABLED: 'true' },
      encoding: 'utf8',
    },
  )
  assert.equal(result.status, 1)
  assert.match(result.stderr, /配備設定の確認/)
})

/** Runs the real entry with disposable subprocess doubles and fixture credentials. */
async function simulateDeployment(options: {
  main: string
  failWorker?: string
  newerAfter?: string
}) {
  const folder = await mkdtemp('node_modules/.deploy-test-')
  try {
    const trace = resolve(folder, 'trace')
    const current = 'a'.repeat(40)
    const bin = resolve(folder, 'bin')
    await mkdir(bin)
    for (const tool of ['git', 'node', 'pnpm']) {
      await writeFile(
        join(bin, tool),
        `#!${process.execPath}
const fs = require('node:fs')
const args = process.argv.slice(2)
const tool = ${JSON.stringify(tool)}
const step = tool === 'pnpm' ? require('node:path').basename(args[4], '.json') : args[0]
fs.appendFileSync(${JSON.stringify(trace)}, tool + ' ' + step + '\\n')
if (tool === 'git') {
  const progressed = fs.readFileSync(${JSON.stringify(trace)}, 'utf8').includes(${JSON.stringify(options.newerAfter ?? 'unused fixture')})
  console.log((progressed ? 'b'.repeat(40) : ${JSON.stringify(options.main)}) + '\trefs/heads/main')
}
if (tool === 'pnpm' && step === ${JSON.stringify(options.failWorker ?? '')}) {
  console.error('fixture-connection-and-secret')
  process.exitCode = 1
}
`,
        { mode: 0o700 },
      )
    }
    const result = spawnSync(
      process.execPath,
      ['scripts/deploy-development.ts'],
      {
        encoding: 'utf8',
        env: {
          PATH: bin,
          DEV_DEPLOY_ENABLED: 'true',
          GITHUB_SHA: current,
          CLOUDFLARE_ACCOUNT_ID: 'fixture',
          CLOUDFLARE_API_TOKEN: 'fixture',
          DEV_HYPERDRIVE_ID: '0'.repeat(32),
          DEV_PHOTO_ERASER_HYPERDRIVE_ID: '1'.repeat(32),
          DEV_GOOGLE_CLIENT_IDS: 'fixture',
          DATABASE_URL: 'fixture',
        },
      },
    )
    return {
      ...result,
      steps: (await readFile(trace, 'utf8')).trim().split('\n'),
    }
  } finally {
    await rm(folder, { recursive: true, force: true })
  }
}

test('an old main revision cannot migrate or deploy', async () => {
  const result = await simulateDeployment({ main: 'b'.repeat(40) })
  assert.equal(result.status, 0)
  assert.deepEqual(result.steps, ['git ls-remote'])
})

test('a photo deployment failure stops before the API and reveals only the stage', async () => {
  const result = await simulateDeployment({
    main: 'a'.repeat(40),
    failWorker: 'photos',
  })
  assert.equal(result.status, 1)
  assert.deepEqual(result.steps, [
    'git ls-remote',
    'node scripts/migrate.ts',
    'node scripts/grant-database.ts',
    'node scripts/register-documents.ts',
    'git ls-remote',
    'pnpm photos',
  ])
  assert.match(result.stderr, /写真用 Worker の配備/)
  assert.doesNotMatch(result.stderr, /fixture-connection-and-secret/)
})

test('main advancing after the photo Worker skips the remaining Workers', async () => {
  const result = await simulateDeployment({
    main: 'a'.repeat(40),
    newerAfter: 'pnpm photos',
  })
  assert.equal(result.status, 0)
  assert.deepEqual(result.steps, [
    'git ls-remote',
    'node scripts/migrate.ts',
    'node scripts/grant-database.ts',
    'node scripts/register-documents.ts',
    'git ls-remote',
    'pnpm photos',
    'git ls-remote',
  ])
})

test('only the isolated eraser receives its database binding and development stays manual', async () => {
  const [[, photos], [, api], [, eraser]] = developmentConfigs(
    '0'.repeat(32),
    '1'.repeat(32),
  )
  assert.deepEqual(eraser.hyperdrive, [
    { binding: 'DATABASE', id: '1'.repeat(32) },
  ])
  assert.deepEqual(eraser.r2_buckets, photos.r2_buckets)
  assert.equal(eraser.workers_dev, false)
  assert.equal(eraser.preview_urls, false)
  assert.deepEqual(eraser.triggers.crons, [])
  assert.equal(
    api.services.some(({ service }) => service === String(eraser.name)),
    false,
  )
  assert.throws(() => developmentConfigs('0'.repeat(32), '0'.repeat(32)))
  const production = JSON.parse(
    await readFile(
      new URL('../wrangler.photo-eraser.jsonc', import.meta.url),
      'utf8',
    ),
  )
  assert.deepEqual(production.triggers.crons, ['17 * * * *'])
  assert.equal(production.workers_dev, false)
})

test('the eraser deploys after both other Workers', async () => {
  const result = await simulateDeployment({ main: 'a'.repeat(40) })
  assert.equal(result.status, 0)
  assert.deepEqual(
    result.steps.filter((step) => step.startsWith('pnpm')),
    ['pnpm photos', 'pnpm api', 'pnpm eraser'],
  )
})
