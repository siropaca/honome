import assert from 'node:assert/strict'
import { cp, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, beforeEach, test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { saveRecordBody } from '@honome/api'
import { startPGlite } from '../scripts/pglite.ts'
import { day, hex, sha256 } from '../src/auth/tokens.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { cleanup } from '../src/db/cleanup.ts'
import { migrate, readMigrations } from '../src/db/migrate.ts'
import type { Db, Sql } from '../src/deps.ts'
import { saveCapture } from '../src/records/record-data.ts'
import { capture } from './commit-cases.ts'
import {
  count,
  crashReport,
  harness,
  login,
  reset,
  rotate,
  send,
} from './support.ts'

const engine = await startPGlite()
const { db } = engine
before(async () => {
  await migrate(db)
  await registerDocuments(db)
})
beforeEach(() => reset(db))
after(() => engine.close())

test('migration lock rejects modified committed SQL', async () => {
  const folder = await mkdtemp(join(tmpdir(), 'honome-migrations-'))
  try {
    await cp(new URL('../migrations/', import.meta.url), folder, {
      recursive: true,
    })
    const directory = pathToFileURL(`${folder}/`)
    await readMigrations(directory)
    await writeFile(new URL('0001_init.sql', directory), '\n-- changed\n', {
      flag: 'a',
    })
    await assert.rejects(readMigrations(directory), /lock/)
  } finally {
    await rm(folder, { recursive: true, force: true })
  }
})

test('migrations are repeatable and refuse a changed database ledger', async () => {
  const original = await db.query('select * from schema_migrations')
  await login(harness(db))
  await migrate(db)
  await migrate(db)
  assert.deepEqual(await db.query('select * from schema_migrations'), original)
  assert.equal(await count(db, 'select count(*)::int from consent_events'), 4)
  try {
    await db.query("update schema_migrations set sha256 = 'different'")
    await assert.rejects(migrate(db), /ledger/)
  } finally {
    for (const { version, sha256 } of await readMigrations()) {
      await db.query(
        'update schema_migrations set sha256 = $2 where version = $1',
        [version, sha256],
      )
    }
  }
})

test('migrations 0008 through 0011 preserve an existing stream and its camera items', async () => {
  await db.query('drop table photo_sources, photo_locations')
  await db.query('alter table memberships drop column counts_as_latest')
  await db.query('alter table photos alter column at set not null')
  await db.query(
    `alter table photo_objects drop constraint photo_objects_media_type_check,
      add constraint photo_objects_media_type_check check (media_type in ('image/heic', 'image/jpeg'))`,
  )
  await db.query('drop index if exists record_changes_arrange')
  await db.query(
    'alter table record_changes drop column recoverable_place_digest',
  )
  await db.query(
    `alter table items drop constraint items_method_check,
      add constraint items_method_check check (method = 'camera')`,
  )
  await db.query("delete from schema_migrations where version >= '0008'")
  const { account } = await login(harness(db))
  const saved = saveRecordBody.parse(capture(account.id))
  await db.transaction((sql) => saveCapture(sql, saved))
  await db.query('insert into sync_heads(account_id,high) values($1,1)', [
    account.id,
  ])
  await db.query(
    "insert into record_changes(account_id,seq,op,kind) values($1,1,$2,'purged')",
    [account.id, crypto.randomUUID()],
  )
  const original = await db.query('select * from record_changes')
  const photos = await db.query('select * from photos')
  const memberships = await db.query('select * from memberships')
  const indexes = () =>
    db.query<{ indexdef: string }>(
      "select indexdef from pg_indexes where schemaname='public' and tablename='record_changes' order by indexname",
    )
  const before = await indexes()
  await migrate(db)
  assert.deepEqual(await db.query('select * from photos'), photos)
  assert.deepEqual(
    await db.query('select * from memberships'),
    memberships.map((row) => ({ ...row, counts_as_latest: null })),
  )
  assert.deepEqual(
    await db.query('select item_id, method from items where account_id=$1', [
      account.id,
    ]),
    [{ item_id: saved.item.itemId, method: 'camera' }],
  )
  assert.deepEqual(
    await db.query('select * from record_changes'),
    original.map((row) => ({
      ...row,
      recoverable_place_digest: null,
    })),
  )
  assert.deepEqual(
    (await indexes()).filter(
      (row) => !before.some(({ indexdef }) => indexdef === row.indexdef),
    ),
    [
      {
        indexdef:
          "CREATE INDEX record_changes_arrange ON public.record_changes USING btree (account_id, seq) WHERE (kind = 'arrange'::text)",
      },
    ],
  )
  assert.equal((await indexes()).length, before.length + 1)
})

test('document registration is immutable, repeatable and refuses altered text or bundles', async () => {
  const snapshot = await db.query('select * from legal_documents order by doc')
  const bundles = await db.query('select * from consent_bundles')
  await registerDocuments(db)
  assert.deepEqual(
    await db.query('select * from legal_documents order by doc'),
    snapshot,
  )
  assert.deepEqual(await db.query('select * from consent_bundles'), bundles)
  try {
    await db.query(`update legal_documents set body = '[]' where doc = 'terms'`)
    await assert.rejects(registerDocuments(db), /document differs/)
  } finally {
    await db.query('delete from consent_bundles')
    await db.query("delete from legal_documents where doc = 'terms'")
    await registerDocuments(db)
  }
  try {
    await db.query("update consent_bundles set purposes = array['terms']")
    await assert.rejects(registerDocuments(db), /bundle differs/)
  } finally {
    await db.query('delete from consent_bundles')
    await registerDocuments(db)
  }
})

test('daily cleanup removes old data and preserves the parent of an unused current refresh token', async () => {
  const t = harness(db)
  const expired = await login(t, { sub: 'expired' })
  const revoked = await login(t, { sub: 'revoked' })
  const used = await login(t, { sub: 'used' })
  const retry = await login(t, { sub: 'retry' })
  const oldChild = await rotate(t, used.session.refreshToken)
  await rotate(t, oldChild.refreshToken)
  const replaced = await rotate(t, retry.session.refreshToken)
  const current = await rotate(t, retry.session.refreshToken)
  const report = await crashReport()
  assert.equal(
    (
      await send(t.app, 'POST', '/v1/diagnostics/reports', {
        bearer: current.accessToken,
        body: { reports: [report] },
      })
    ).status,
    200,
  )
  assert.equal(
    (
      await send(t.app, 'POST', '/v1/auth/revoke', {
        body: { refreshTokens: [revoked.session.refreshToken] },
      })
    ).status,
    204,
  )
  await db.query('update sessions set idle_expires_at = $2 where id = $1', [
    expired.session.id,
    new Date(t.clock.now()),
  ])
  await db.query('update diagnostic_reports set received_at = $1', [
    new Date(t.clock.now() - 334 * day),
  ])
  t.clock.advance(31 * day)
  const recent = await login(t, { sub: 'recent' })
  assert.equal(
    (
      await send(t.app, 'POST', '/v1/diagnostics/reports', {
        bearer: recent.session.accessToken,
        body: { reports: [report] },
      })
    ).status,
    200,
  )
  await cleanup(db, t.clock.now())
  await cleanup(db, t.clock.now())
  assert.equal(await count(db, 'select count(*)::int from auth_attempts'), 1)
  assert.deepEqual(await db.query('select id from sessions order by id'), [
    ...[used.session.id, retry.session.id, recent.session.id]
      .sort()
      .map((id) => ({ id })),
  ])
  const hashOf = async (token: string) => hex(await sha256(token))
  const tokens = await db.query<{ hash: string }>(
    "select encode(token_hash, 'hex') as hash from refresh_tokens",
  )
  const hashes = new Set(tokens.map(({ hash }) => hash))
  for (const token of [
    revoked.session.refreshToken,
    expired.session.refreshToken,
    used.session.refreshToken,
    replaced.refreshToken,
  ]) {
    assert.ok(!hashes.has(await hashOf(token)))
  }
  for (const token of [
    oldChild.refreshToken,
    retry.session.refreshToken,
    current.refreshToken,
  ]) {
    assert.ok(hashes.has(await hashOf(token)))
  }
  assert.equal(await count(db, 'select count(*)::int from access_tokens'), 1)
  assert.equal(
    await count(db, 'select count(*)::int from diagnostic_reports'),
    1,
  )
  assert.equal(await count(db, 'select count(*)::int from consent_events'), 20)
  await rotate(t, retry.session.refreshToken)
})

test('database roles allow app flows and deny rewriting the consent trail', async () => {
  const roles = await readFile(
    new URL('../../../infra/db/roles.sql', import.meta.url),
    'utf8',
  )
  const grants = await readFile(
    new URL('../../../infra/db/grants.sql', import.meta.url),
    'utf8',
  )
  await db.query(roles)
  await db.query(grants)
  await db.query(grants)

  /** Runs commands as a role for the duration of each transaction. */
  function asRole(
    role: 'app' | 'app_development' | 'config_writer' | 'backup_reader',
  ): Db {
    /** Sets the role within the enclosing transaction. */
    function withRole<T>(work: (sql: Sql) => Promise<T>): Promise<T> {
      return db.transaction(async (sql) => {
        await sql.query(`set local role ${role}`)
        return work(sql)
      })
    }
    return {
      query: (statement, parameters) =>
        withRole((sql) => sql.query(statement, parameters)),
      transaction: withRole,
    }
  }

  const prodRole = asRole('app')
  const t = harness(prodRole)
  const { session } = await login(t)
  await rotate(t, session.refreshToken)
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: session.accessToken }))
      .status,
    200,
  )
  await cleanup(prodRole, t.clock.now() + 2 * day)
  for (const statement of [
    'delete from accounts',
    'update accounts set created_at = now()',
    'delete from account_identities',
    "update account_identities set subject = 'changed'",
    'delete from consent_events',
    "update consent_events set source = 'settings'",
    'delete from legal_documents',
    'delete from consent_bundles',
    'delete from remote_config',
  ])
    await assert.rejects(prodRole.query(statement), { code: '42501' })
  const dev = harness(asRole('app_development'))
  assert.equal(
    (
      await send(dev.app, 'PUT', '/v1/dev/config/min_build.ios', {
        bearer: 'test-admin',
        body: { value: 600 },
      })
    ).status,
    204,
  )
  const configWriter = asRole('config_writer')
  await configWriter.query(
    "insert into remote_config values ('min_build.ios', '3', null, now(), 'test')",
  )
  await assert.rejects(configWriter.query('delete from sessions'), {
    code: '42501',
  })
  const backup = asRole('backup_reader')
  assert.equal(
    await count(backup, 'select count(*)::int from consent_events'),
    4,
  )
  await assert.rejects(backup.query('delete from access_tokens'), {
    code: '42501',
  })
})

test('the technical specification lists migration indexes and protected account columns', async () => {
  const migration = await readFile(
    new URL('../migrations/0001_init.sql', import.meta.url),
    'utf8',
  )
  const specification = await readFile(
    new URL('../../../docs/tech/server.md', import.meta.url),
    'utf8',
  )
  for (const index of migration.matchAll(
    /^create (?:unique )?index .[^;]*;/gm,
  )) {
    assert.ok(specification.includes(index[0]), index[0])
  }
  assert.ok(
    specification.includes(
      '`accounts`、`account_identities`、`consent_events` は消せない。書き換えられるのは `consent_seq`、`email`、`updated_at` だけ',
    ),
  )
})
