import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { after, test } from 'node:test'
import { routes } from '@honome/api'
import pg from 'pg'
import { day } from '../../src/auth/tokens.ts'
import { pgDb } from '../../src/db/client.ts'
import type { Db } from '../../src/deps.ts'
import { expireUsage, usageExpiryBudgetMs } from '../../src/usage/expiry.ts'
import worker from '../../src/workers.ts'
import { id, recordClient } from '../record-cases.ts'
import { send } from '../support.ts'
import { usageCases } from '../usage-cases.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
after(() => engine.close())
test('usage ingestion', (t) => usageCases(t, engine.db))

test('deadline leaves committed usage batches for a subsequent run and cleanup survives account deletion', async (t) => {
  const isolated = postgresTestDatabase()
  t.after(() => isolated.close())
  await isolated.start()
  const db = isolated.db
  const now = Date.now()
  let current = now
  const owner = crypto.randomUUID()
  const other = crypto.randomUUID()
  const sharedId = crypto.randomUUID()
  await db.query('insert into accounts(id) values($1), ($2)', [owner, other])
  await db.query(
    `insert into usage_events(event_id, account_id, name, occurred_at, received_at, expires_at, build)
    select case when g=1 then $6::uuid else gen_random_uuid() end, $1::uuid, 'save', $2::timestamptz, $2::timestamptz, $3::timestamptz, 478 from generate_series(1, 501) as rows(g)
    union all select $6::uuid, $4::uuid, 'save', $2, $2, $5::timestamptz, 478`,
    [
      owner,
      new Date(now - 365 * day),
      new Date(now),
      other,
      new Date(now + day),
      sharedId,
    ],
  )
  const bounded: Db = {
    query: db.query,
    transaction: async (work) => {
      const result = await db.transaction(work)
      current += usageExpiryBudgetMs
      return result
    },
  }
  const clock = { now: () => current }
  const partial = await expireUsage(bounded, clock)
  assert.equal(partial.deleted, 500)
  assert.equal(partial.completed, 0)
  assert.equal(partial.interrupted, 1)
  assert.equal((await expireUsage(db, clock)).deleted, 1)
  const [remaining] = await db.query<{ total: number }>(
    'select count(*)::int as total from usage_events where account_id=$1',
    [other],
  )
  assert.equal(remaining.total, 1)
  await db.query('delete from accounts where id=$1', [other])
  assert.deepEqual(
    await db.query('select 1 from usage_events where account_id=$1', [other]),
    [],
  )
})

test('restoring an older database still removes expired usage', async () => {
  const db = engine.db
  const owner = crypto.randomUUID()
  const now = Date.now()
  await db.query('insert into accounts(id) values($1)', [owner])
  await db.query(
    `insert into usage_events(event_id, account_id, name, occurred_at, received_at, expires_at, build)
      values ($1,$2,'save',$3,$3,$3,478), ($4,$2,'save',$3,$3,$5,478)`,
    [
      crypto.randomUUID(),
      owner,
      new Date(now - day),
      crypto.randomUUID(),
      new Date(now + day),
    ],
  )
  const restore = await readFile(
    new URL('../../../../infra/db/restore-usage-events.sql', import.meta.url),
    'utf8',
  )
  await db.query(restore)
  await db.query(restore)
  const rows = await db.query<{ expiresAt: Date }>(
    'select expires_at as "expiresAt" from usage_events where account_id=$1',
    [owner],
  )
  assert.deepEqual(rows, [{ expiresAt: new Date(now + day) }])
})

test('a stalled usage insert does not hold the session needed for token refresh', async (t) => {
  const pool = new pg.Pool({
    connectionString: engine.connectionString,
    max: 3,
    query_timeout: 3000,
  })
  t.after(() => pool.end())
  const real = pgDb(pool)
  const entered = Promise.withResolvers<void>()
  const release = Promise.withResolvers<void>()
  const db: Db = {
    query: real.query,
    transaction: (work) =>
      real.transaction((sql) =>
        work({
          query: async (statement, parameters) => {
            if (statement.includes('insert into usage_events')) {
              entered.resolve()
              await release.promise
            }
            return sql.query(statement, parameters)
          },
        }),
      ),
  }
  const { post, owner, head, clock, app, a } = await recordClient(db)
  const { epoch } = await head()
  const receiving = post(routes['usage-events'].path, {
    owner,
    epoch,
    events: [
      {
        eventId: id(),
        name: 'save',
        occurredAt: new Date(clock.now()).toISOString(),
        detail: null,
        answer: null,
        build: 478,
      },
    ],
  })
  try {
    await Promise.race([
      entered.promise,
      receiving.then(() => assert.fail('Usage did not reach its insert')),
    ])
    const refreshed = await send(app, 'POST', routes['auth-refresh'].path, {
      body: { refreshToken: a.session.refreshToken },
    })
    assert.equal(refreshed.status, 200)
  } finally {
    release.resolve()
    await receiving
  }
  assert.equal((await receiving).status, 200)
})

for (const failure of ['none', 'usage', 'cleanup'] as const) {
  test(`the API daily job reports both independent outcomes with ${failure} failure`, async (t) => {
    const isolated = postgresTestDatabase()
    t.after(() => isolated.close())
    await isolated.start()
    const { db, connectionString } = isolated
    await recordClient(db)
    await db.query(
      "update auth_attempts set created_at = now() - interval '2 days'",
    )
    if (failure === 'cleanup') {
      await db.query('alter table auth_attempts rename to blocked_attempts')
      await db.query(`insert into usage_events(event_id, account_id, name, occurred_at, received_at, expires_at, build)
        select gen_random_uuid(), id, 'save', now(), now(), now(), 478 from accounts`)
    }
    if (failure === 'usage')
      await db.query('alter table usage_events rename to blocked_usage')
    const log = t.mock.method(console, 'log', () => {})
    await worker.scheduled(
      {},
      {
        DATABASE: { connectionString },
        AUTH_LIMIT: { limit: async () => ({ success: true }) },
        DIAGNOSTICS_LIMIT: { limit: async () => ({ success: true }) },
      },
    )
    const entries = log.mock.calls.map(
      ({ arguments: [entry] }) =>
        entry as {
          event: string
          route?: string
          status?: number
          completed: number
        },
    )
    assert.equal(entries.length, 2)
    assert.deepEqual(
      entries.find(({ event }) => event === 'usage_expiry'),
      {
        event: 'usage_expiry',
        completed: failure === 'usage' ? 0 : 1,
        deleted: failure === 'cleanup' ? 2 : 0,
        interrupted: 0,
        failedDb: failure === 'usage' ? 1 : 0,
      },
    )
    assert.equal(
      entries.find(({ route }) => route === 'cron:cleanup')?.status,
      failure === 'cleanup' ? 500 : 200,
    )
    assert.equal(
      entries.find(({ event }) => event === 'daily_cleanup')?.completed,
      failure === 'cleanup' ? 0 : 1,
    )
    assert.equal(
      entries.some((entry) =>
        ['accountId', 'position', 'body'].some((field) =>
          Object.hasOwn(JSON.parse(JSON.stringify(entry)), field),
        ),
      ),
      false,
    )
    if (failure !== 'cleanup')
      assert.deepEqual(await db.query('select 1 from auth_attempts'), [])
    if (failure === 'cleanup')
      assert.deepEqual(await db.query('select 1 from usage_events'), [])
  })
}
