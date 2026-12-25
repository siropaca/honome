import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { after, test } from 'node:test'
import { routes } from '@honome/api'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import type { Db } from '../../src/deps.ts'
import { id, recordClient } from '../record-cases.ts'
import { expectProblem } from '../support.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
const pool = new pg.Pool({ connectionString: engine.connectionString, max: 4 })
const db = pgDb(pool)
after(async () => {
  await pool.end()
  await engine.close()
})

/** Stops one transaction just after a selected query returns, leaving its connection open. */
function pauseTransaction() {
  let active:
    | {
        startsWith: string
        observed: PromiseWithResolvers<void>
        resume: PromiseWithResolvers<void>
      }
    | undefined
  const gated: Db = {
    query: db.query,
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: async <Row extends object>(
            query: string,
            parameters?: readonly unknown[],
          ) => {
            const rows = await sql.query<Row>(query, parameters)
            const gate = active
            if (gate && query.startsWith(gate.startsWith)) {
              active = undefined
              gate.observed.resolve()
              await gate.resume.promise
            }
            return rows
          },
        }),
      ),
  }
  return {
    gated,
    /** Runs a concurrent write between two queries of the HTTP request. */
    interleave: async (
      startsWith: string,
      run: () => Promise<Response>,
      change: () => Promise<unknown>,
    ) => {
      const gate = {
        startsWith,
        observed: Promise.withResolvers<void>(),
        resume: Promise.withResolvers<void>(),
      }
      active = gate
      const response = run()
      try {
        await Promise.race([
          gate.observed.promise,
          response.then(() => assert.fail('Request finished before the gate')),
        ])
        await change()
      } finally {
        gate.resume.resolve()
        active = undefined
      }
      return response
    },
  }
}

/** Makes a valid commit without touching the original storage. */
function removal(owner: string, epoch: string) {
  const changedAt = '2026-12-25T00:00:00.000Z'
  const op = id()
  const body = JSON.stringify({
    owner,
    op,
    kind: 'remove',
    changedAt,
    removedAt: changedAt,
    itemId: id(),
    photoId: null,
  })
  return {
    owner,
    epoch,
    operations: [
      {
        op,
        kind: 'remove',
        body,
        digest: createHash('sha256').update(body).digest('hex'),
      },
    ],
  }
}

for (const boundary of ['epoch', 'session'] as const) {
  test(`commit checks current ${boundary} after acquiring the account lock`, async () => {
    const { gated, interleave } = pauseTransaction()
    const client = await recordClient(gated)
    const { epoch } = await client.head()
    const nextEpoch = crypto.randomUUID()
    const response = await interleave(
      'select high from sync_heads',
      () =>
        client.post(
          routes['records-commit'].path,
          removal(client.owner, epoch),
        ),
      () =>
        boundary === 'epoch'
          ? db.query('update restore_state set epoch=$1', [nextEpoch])
          : db.query('update sessions set revoked_at=now() where id=$1', [
              client.a.session.id,
            ]),
    )
    const problem = await expectProblem(
      response,
      boundary === 'epoch' ? 'sync_reset' : 'access_token_invalid',
    )
    if (boundary === 'epoch')
      assert.equal('epoch' in problem && problem.epoch, nextEpoch)
    assert.deepEqual(
      await db.query('select 1 from record_changes where account_id=$1', [
        client.owner,
      ]),
      [],
    )
  })
}

test('changes read a repeatable snapshot through a concurrent purge', async () => {
  const { gated, interleave } = pauseTransaction()
  const client = await recordClient(gated)
  const { epoch } = await client.head()
  const input = removal(client.owner, epoch)
  assert.equal(
    (await client.post(routes['records-commit'].path, input)).status,
    200,
  )
  const req = { owner: client.owner, epoch, after: 0, anchor: null, through: 1 }
  const read = () => client.post(routes['records-changes'].path, req)
  const response = await interleave('select epoch, coalesce', read, () =>
    db.query(
      "update record_changes set kind='purged', body=null, digest=null where account_id=$1",
      [client.owner],
    ),
  )
  const route = routes['records-changes']
  assert.equal(response.status, 200)
  const page = route.response.parse(await response.json())
  assert.equal(page.entries[0].body, input.operations[0].body)
  assert.equal(
    route.response.parse(await (await read()).json()).entries[0].kind,
    'purged',
  )
})

test('head reads a repeatable snapshot through a concurrent photo state change', async () => {
  const { gated, interleave } = pauseTransaction()
  const client = await recordClient(gated)
  const req = { owner: client.owner, cursor: 0, anchor: null }
  const read = () => client.post(routes['records-head'].path, req)
  const photoId = id()
  const response = await interleave('select epoch, coalesce', read, () =>
    db.query(
      `insert into photo_objects(account_id, photo_id, item_id, object_key, state)
      values ($1,$2,$3,$4,'missing')`,
      [client.owner, photoId, id(), `photos/${client.owner}/${photoId}`],
    ),
  )
  const route = routes['records-head']
  assert.equal(response.status, 200)
  assert.deepEqual(route.response.parse(await response.json()).needPhotoIds, [])
  assert.deepEqual(
    route.response.parse(await (await read()).json()).needPhotoIds,
    [photoId],
  )
})
