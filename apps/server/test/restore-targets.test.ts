import assert from 'node:assert/strict'
import { test } from 'node:test'
import { validateRestoreTargets } from '../scripts/db-restore.ts'

/** Uses a synthetic PlanetScale-shaped endpoint without contacting it. */
function endpoint(
  role: string,
  branch: string,
  host = 'example.horizon.psdb.cloud',
) {
  return `postgresql://${role}.${branch}@${host}:5432/postgres?sslmode=verify-full`
}

test('PlanetScale permits recovery across branches on the same host', () => {
  assert.doesNotThrow(() =>
    validateRestoreTargets({
      admin: endpoint('postgres', 'copy'),
      target: endpoint('migrator', 'copy'),
      production: endpoint('backup', 'original'),
      source: endpoint('reader', 'original'),
    }),
  )
})

test('restore refuses a mismatched administrator and protects production without source evidence', () => {
  const target = endpoint('migrator', 'copy')
  assert.throws(
    () =>
      validateRestoreTargets({
        admin: endpoint('postgres', 'other'),
        target,
        production: endpoint('reader', 'original'),
      }),
    /destination/,
  )
  assert.throws(
    () =>
      validateRestoreTargets({
        admin: endpoint('postgres', 'copy'),
        target,
        production: endpoint('reader', 'copy', 'other.horizon.psdb.cloud'),
      }),
    /production/,
  )
  assert.throws(
    () =>
      validateRestoreTargets({
        admin: endpoint('postgres', 'copy'),
        target,
        production: endpoint('reader', 'original'),
        source: endpoint('reader', 'copy'),
      }),
    /source/,
  )
})

test('mixed-case PlanetScale hostnames cannot bypass the live branch guard', () => {
  const mixedHost = 'Example.Horizon.Psdb.Cloud.'
  const target = endpoint('migrator', 'original', mixedHost)
  assert.throws(
    () =>
      validateRestoreTargets({
        admin: endpoint('postgres', 'original', mixedHost),
        target,
        production: endpoint('backup', 'original'),
      }),
    /production/,
  )
  assert.doesNotThrow(() =>
    validateRestoreTargets({
      admin: endpoint('postgres', 'copy', mixedHost),
      target: endpoint('migrator', 'copy'),
      production: endpoint('backup', 'original'),
    }),
  )
})

test('the live reference is mandatory and PlanetScale must include a branch', () => {
  const admin = endpoint('postgres', 'copy')
  assert.throws(() =>
    validateRestoreTargets({ admin, target: admin, production: '' }),
  )
  assert.throws(() =>
    validateRestoreTargets({
      admin,
      target: admin,
      production: 'postgresql://postgres@example.horizon.psdb.cloud/postgres',
    }),
  )
})

test('the restore command rejects the live branch with source unavailable and reports only the stage', async () => {
  const { spawnSync } = await import('node:child_process')
  const result = spawnSync(
    process.execPath,
    [new URL('../scripts/db-restore.ts', import.meta.url).pathname],
    {
      encoding: 'utf8',
      env: {
        RESTORE_ADMIN_URL: endpoint('postgres', 'original'),
        RESTORE_DATABASE_URL: endpoint('migrator', 'original'),
        RESTORE_PRODUCTION_URL: endpoint('backup', 'original'),
        RESTORE_SOURCE_UNAVAILABLE: 'yes',
        RESTORE_CONFIRM_ISOLATED: 'yes',
      },
      timeout: 5_000,
    },
  )
  assert.equal(result.status, 1)
  assert.equal(result.stdout, '')
  assert.deepEqual(JSON.parse(result.stderr), {
    event: 'db_restore',
    failed: 1,
    stage: 'production',
  })
})
