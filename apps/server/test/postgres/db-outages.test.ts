import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { once } from 'node:events'
import net from 'node:net'
import { after, before, beforeEach, test } from 'node:test'
import { routes } from '@honome/api'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import { ApiError, publicError } from '../../src/errors.ts'
import { id, recordClient } from '../record-cases.ts'
import {
  begin,
  count,
  expectProblem,
  finish,
  harness,
  reset,
  send,
} from '../support.ts'
import { postgresTestDatabase } from './database.ts'

const { db, start, close, connectionString } = postgresTestDatabase()
before(start)
beforeEach(() => reset(db))
after(close)

/** Relays local database traffic and interrupts a simple-query response at a controlled point. */
async function useProxy(
  work: (
    pool: pg.Pool,
    proxy: {
      stopAt?: string
      afterCommit?: boolean
      committed?: boolean
      stall?: boolean
      reached: PromiseWithResolvers<void>
      rollbacks: number
      disconnect?: () => void
    },
  ) => Promise<void>,
) {
  const address = new URL(connectionString)
  const port = Number(address.port)
  const host = address.hostname
  const sockets = new Set<net.Socket>()
  const proxy: Parameters<typeof work>[1] = {
    reached: Promise.withResolvers(),
    rollbacks: 0,
  }
  const server = net
    .createServer((downstream) => {
      const upstream = net.connect(port, host)
      for (const socket of [downstream, upstream]) {
        sockets.add(socket)
        socket.on('error', () => socket.destroy())
        socket.on('close', () => sockets.delete(socket))
      }
      /** Cuts both halves of the single local connection. */
      function cut() {
        downstream.destroy()
        upstream.destroy()
      }
      proxy.disconnect = cut
      let committing = false
      let buffer = Buffer.alloc(0)
      let stalled = false
      downstream.on('data', (chunk: Buffer) => {
        const hit =
          proxy.stopAt !== undefined && chunk.includes(`${proxy.stopAt}\0`)
        if (hit) {
          if (proxy.afterCommit) committing = true
          else if (proxy.stall) {
            stalled = true
            proxy.reached.resolve()
            return
          } else {
            cut()
            return
          }
        }
        if (!stalled) upstream.write(chunk)
      })
      upstream.on('data', (chunk: Buffer) => {
        if (!committing) {
          downstream.write(chunk)
          return
        }
        buffer = Buffer.concat([buffer, chunk])
        // CommandComplete for COMMIT followed by ReadyForQuery in idle state.
        if (
          buffer.includes('COMMIT\0') &&
          buffer.includes(Buffer.from([90, 0, 0, 0, 5, 73]))
        ) {
          proxy.committed = true
          proxy.reached.resolve()
          cut()
        }
      })
      downstream.on('close', () => upstream.destroy())
    })
    .listen(0, '127.0.0.1')
  await once(server, 'listening')
  const target = server.address()
  assert.ok(target && typeof target === 'object')
  address.port = String(target.port)
  const pool = new pg.Pool({
    connectionString: address.href,
    max: 1,
    connectionTimeoutMillis: 1000,
    query_timeout: 500,
  })
  pool.on('error', () => undefined)
  pool.on('connect', (client) => {
    // A stuck socket can keep a queued ROLLBACK from ever reaching the proxy.
    client.query = new Proxy(client.query, {
      apply: (query, receiver, args: unknown[]) => {
        if (args[0] === 'ROLLBACK') proxy.rollbacks++
        return Reflect.apply(query, receiver, args)
      },
    })
  })
  try {
    await work(pool, proxy)
  } finally {
    for (const socket of sockets) socket.destroy()
    await pool.end()
    await new Promise<void>((resolve) => server.close(() => resolve()))
  }
}

for (const statement of ['BEGIN', 'select 42', 'COMMIT']) {
  test(`a lost connection during ${statement} maps to 503 and discards the client`, async () => {
    await useProxy(async (pool, proxy) => {
      proxy.stopAt = statement
      await assert.rejects(
        pgDb(pool).transaction((sql) => sql.query('select 42')),
        (error: unknown) =>
          error instanceof ApiError && error.detail.code === 'unavailable',
      )
      assert.equal(proxy.rollbacks, 0)
      proxy.stopAt = undefined
      assert.deepEqual(await pgDb(pool).query('select 42 as value'), [
        { value: 42 },
      ])
    })
  })
}

test('a query read timeout drops the connection without waiting for a second timeout', async () => {
  await useProxy(async (pool, proxy) => {
    proxy.stall = true
    proxy.stopAt = 'select 42'
    const response = pgDb(pool).transaction((sql) => sql.query('select 42'))
    void response.catch(() => undefined)
    await Promise.race([
      proxy.reached.promise,
      response.then(() => assert.fail('The query did not stall')),
    ])
    await assert.rejects(
      response,
      (error: unknown) =>
        error instanceof ApiError && error.detail.code === 'unavailable',
    )
    assert.equal(proxy.rollbacks, 0)
    assert.equal(
      pool.totalCount,
      0,
      'The stalled connection is no longer available to the pool',
    )
  })
})

test('Hyperdrive system errors become unavailable without exposing driver text', () => {
  const error = Object.assign(new Error('private database message'), {
    code: '58000',
  })
  assert.equal(publicError(error).detail.code, 'unavailable')
})

test('sign-in replay after COMMIT was confirmed at the database does not duplicate account or consent', async () => {
  const seed = harness(db)
  const attempt = await begin(seed)
  await useProxy(async (pool, proxy) => {
    proxy.stopAt = 'COMMIT'
    proxy.afterCommit = true
    const t = harness(pgDb(pool))
    const response = await send(t.app, 'POST', '/v1/auth/google', {
      body: attempt.request,
    })
    await expectProblem(response, 'unavailable')
    assert.ok(proxy.committed, 'The database must have acknowledged COMMIT')
    assert.equal(await count(db, 'select count(*)::int from accounts'), 1)
    assert.equal(await count(db, 'select count(*)::int from consent_events'), 4)
    assert.equal(await count(db, 'select count(*)::int from sessions'), 1)
  })
  const second = await finish(seed, attempt.request)
  assert.equal(second.account.createdNow, true)
  assert.equal(await count(db, 'select count(*)::int from accounts'), 1)
  assert.equal(await count(db, 'select count(*)::int from consent_events'), 4)
  assert.equal(
    await count(
      db,
      'select count(*)::int from sessions where revoked_at is null',
    ),
    1,
  )
  assert.equal(
    await count(
      db,
      "select count(*)::int from sessions where revoke_reason = 'superseded'",
    ),
    1,
  )
})

test('a disconnect while a borrowed client has no pending query is contained', async () => {
  await useProxy(async (pool, proxy) => {
    const waiting = Promise.withResolvers<void>()
    try {
      const transaction = pgDb(pool).transaction(async (sql) => {
        await sql.query('select 42')
        assert.ok(proxy.disconnect)
        proxy.disconnect()
        await waiting.promise
      })
      await assert.rejects(
        transaction,
        (error: unknown) =>
          error instanceof ApiError && error.detail.code === 'unavailable',
      )
      assert.equal(proxy.rollbacks, 0)
    } finally {
      waiting.resolve()
    }
  })
})

test('the request deadline drops an active transaction without attempting rollback', async () => {
  await useProxy(async (pool, proxy) => {
    proxy.stall = true
    proxy.stopAt = 'select 42'
    const deadline = new AbortController()
    const transaction = pgDb(pool, deadline.signal).transaction((sql) =>
      sql.query('select 42'),
    )
    void transaction.catch(() => undefined)
    await Promise.race([
      proxy.reached.promise,
      transaction.then(() => assert.fail('The query did not stall')),
    ])
    deadline.abort()
    await assert.rejects(
      transaction,
      (error: unknown) =>
        error instanceof ApiError && error.detail.code === 'unavailable',
    )
    assert.equal(proxy.rollbacks, 0)
    assert.equal(pool.totalCount, 0)
  })
})

for (const afterCommit of [false, true]) {
  test(`record commit recovers when the Postgres connection is cut ${afterCommit ? 'after' : 'before'} COMMIT`, async () => {
    const client = await recordClient(db)
    const { owner } = client
    const { epoch } = await client.head()
    const op = id()
    const changedAt = new Date(client.clock.now()).toISOString()
    const body = JSON.stringify({
      owner,
      op,
      changedAt,
      kind: 'remove',
      itemId: id(),
      removedAt: changedAt,
      photoId: null,
    })
    const request = {
      owner,
      epoch,
      operations: [
        {
          op,
          body,
          kind: 'remove',
          digest: createHash('sha256').update(body).digest('hex'),
        },
      ],
    }
    const route = routes['records-commit']
    await useProxy(async (pool, proxy) => {
      proxy.stopAt = 'COMMIT'
      proxy.afterCommit = afterCommit
      const interrupted = harness(pgDb(pool))
      await expectProblem(
        await send(interrupted.app, 'POST', route.path, {
          bearer: client.a.session.accessToken,
          body: request,
        }),
        'unavailable',
      )
      assert.equal(Boolean(proxy.committed), afterCommit)
    })
    assert.equal((await client.head()).high, afterCommit ? 1 : 0)
    const retry = await client.post(route.path, request)
    assert.equal(retry.status, 200, await retry.clone().text())
    const accepted = route.response.parse(await retry.json())
    assert.equal(accepted.results[0].entry?.op, op)
    assert.equal(accepted.results[0].entry?.seq, 1)
    assert.equal(await count(db, 'select count(*)::int from removed_items'), 1)
  })
}
