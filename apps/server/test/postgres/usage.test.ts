import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { after, test } from 'node:test'
import { day } from '../../src/auth/tokens.ts'
import type { Db } from '../../src/deps.ts'
import { expireUsage, usageExpiryBudgetMs } from '../../src/usage/expiry.ts'
import worker from '../../src/usage-eraser-worker.ts'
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
  await db.query('insert into accounts(id) values($1), ($2)', [owner, other])
  await db.query(
    `insert into usage_events(event_id, account_id, name, occurred_at, received_at, expires_at, build)
    select gen_random_uuid(), $1::uuid, 'save', $2::timestamptz, $2::timestamptz, $3::timestamptz, 478 from generate_series(1, 501)
    union all select gen_random_uuid(), $4::uuid, 'save', $2, $2, $5::timestamptz, 478`,
    [
      owner,
      new Date(now - 365 * day),
      new Date(now),
      other,
      new Date(now + day),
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

test('the private scheduled Worker logs counts only, even with no work', async (t) => {
  const empty = postgresTestDatabase()
  t.after(() => empty.close())
  await empty.start()
  const log = t.mock.method(console, 'log', () => {})
  await worker.scheduled(
    {},
    { DATABASE: { connectionString: empty.connectionString } },
  )
  assert.equal('fetch' in worker, false)
  assert.equal(log.mock.callCount(), 1)
  assert.deepEqual(JSON.parse(String(log.mock.calls[0].arguments[0])), {
    event: 'usage_expiry',
    completed: 1,
    deleted: 0,
    interrupted: 0,
    failedDb: 0,
  })
})
