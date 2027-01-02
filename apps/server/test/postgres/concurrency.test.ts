import assert from 'node:assert/strict'
import { after, before, beforeEach, test } from 'node:test'
import { setTimeout as delay } from 'node:timers/promises'
import { routes, saveRecordBody } from '@honome/api'
import pg from 'pg'
import { day, sha256 } from '../../src/auth/tokens.ts'
import { registerDocuments } from '../../src/consent/bundles.ts'
import { cleanup } from '../../src/db/cleanup.ts'
import { pgDb } from '../../src/db/client.ts'
import { migrate } from '../../src/db/migrate.ts'
import type { Db } from '../../src/deps.ts'
import {
  readMealArrangements,
  readMealMembership,
  readMealPresence,
} from '../../src/records/meal-membership.ts'
import { photoObject } from '../../src/records/photo-objects.ts'
import { saveCapture } from '../../src/records/record-data.ts'
import { snapshot } from '../../src/records/stream.ts'
import { arrangeMove } from '../arrange-cases.ts'
import {
  assertRetiredAttachments,
  attachedLinks,
  attachment,
  removeWrittenItem,
} from '../attachment-cases.ts'
import { capture, command, editItem, place } from '../commit-cases.ts'
import { id } from '../record-cases.ts'
import {
  begin,
  count,
  expectProblem,
  finish,
  harness,
  login,
  reset,
  rotate,
  send,
} from '../support.ts'
import { writtenItem } from '../written-item-cases.ts'

const connectionString = process.env.HONOME_TEST_DATABASE_URL
assert.ok(
  connectionString,
  'Set HONOME_TEST_DATABASE_URL to the isolated test Postgres',
)
const schema = `honome_test_${crypto.randomUUID().replaceAll('-', '')}`
const inspector = new pg.Pool({
  connectionString,
  max: 1,
  connectionTimeoutMillis: 5_000,
})
const poolA = new pg.Pool({
  connectionString,
  options: `-c search_path=${schema}`,
  max: 1,
  query_timeout: 12_000,
})
const poolB = new pg.Pool({
  connectionString,
  options: `-c search_path=${schema}`,
  max: 1,
  query_timeout: 12_000,
})
for (const pool of [inspector, poolA, poolB]) pool.on('error', () => undefined)
const dbA = pgDb(poolA)
const dbB = pgDb(poolB)
let pidA = 0
let pidB = 0

before(async () => {
  await inspector.query(`create schema ${schema}`)
  await migrate(dbA)
  await registerDocuments(dbA)
  const [[a], [b]] = await Promise.all([
    dbA.query<{ pid: number }>('select pg_backend_pid() as pid'),
    dbB.query<{ pid: number }>('select pg_backend_pid() as pid'),
  ])
  pidA = a.pid
  pidB = b.pid
  assert.notEqual(pidA, pidB)
})
beforeEach(() => reset(dbA))
after(async () => {
  await Promise.all([poolA.end(), poolB.end()])
  await inspector.query(`drop schema if exists ${schema} cascade`)
  await inspector.end()
})

/** Stops one transaction after the specified SQL statement while its locks are held. */
function pauseAfter(db: Db, statementFragment: string) {
  const reached = Promise.withResolvers<void>()
  const release = Promise.withResolvers<void>()
  let stopped = false
  const paused: Db = {
    query: db.query,
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: async <Row extends object>(
            statement: string,
            parameters?: readonly unknown[],
          ) => {
            const rows = await sql.query<Row>(statement, parameters)
            if (!stopped && statement.includes(statementFragment)) {
              stopped = true
              reached.resolve()
              await release.promise
            }
            return rows
          },
        }),
      ),
  }
  return { paused, reached, release }
}

/** Polls actual PostgreSQL blocking rather than relying on a scheduling delay. */
async function blockedByFirst() {
  const deadline = Date.now() + 5000
  while (Date.now() < deadline) {
    const {
      rows: [row],
    } = await inspector.query<{ blocked: boolean }>(
      'select $1::int = any(pg_blocking_pids($2::int)) as blocked',
      [pidA, pidB],
    )
    if (row.blocked) return
    await delay(10)
  }
  assert.fail('The second connection never waited on the first')
}

/** Starts the second operation only after the first owns its lock. */
async function orderedRace<A, B>(
  fragment: string,
  first: (app: ReturnType<typeof harness>) => Promise<A>,
  second: (app: ReturnType<typeof harness>) => Promise<B>,
): Promise<[A, B]> {
  const gate = pauseAfter(dbA, fragment)
  const a = first(harness(gate.paused))
  // Attach a handler immediately even while checking the barriers.
  void a.catch(() => undefined)
  let b: Promise<B> | undefined
  try {
    await Promise.race([
      gate.reached.promise,
      a.then(() => assert.fail('First operation finished before the barrier')),
    ])
    b = second(harness(dbB))
    void b.catch(() => undefined)
    await Promise.race([
      blockedByFirst(),
      b.then(() => assert.fail('Second operation finished without waiting')),
    ])
    gate.release.resolve()
    return await Promise.all([a, b])
  } finally {
    gate.release.resolve()
    await Promise.allSettled([a, b])
  }
}

for (const retry of [true, false]) {
  test(`concurrent arrange ${retry ? 'retry reuses its sequence' : 'operations use consecutive sequences'}`, async () => {
    const client = await login(harness(dbA))
    const owner = client.account.id
    const { epoch } = await snapshot(dbA, owner)
    const first = command(arrangeMove(owner))
    const second = retry ? first : command(arrangeMove(owner))
    const commit =
      (wire: typeof first) =>
      async ({ app }: ReturnType<typeof harness>) => {
        const route = routes['records-commit']
        const response = await send(app, 'POST', route.path, {
          bearer: client.session.accessToken,
          body: { owner, epoch, operations: [wire] },
        })
        assert.equal(response.status, 200, await response.clone().text())
        return route.response.parse(await response.json()).results[0]
      }
    const receipts = await orderedRace(
      'insert into record_changes',
      commit(first),
      commit(second),
    )
    const entries = [
      { ...first, seq: 1 },
      { ...second, seq: retry ? 1 : 2 },
    ]
    assert.deepEqual(
      receipts,
      entries.map((entry) => ({
        op: entry.op,
        result: 'committed',
        entry,
        photoId: null,
      })),
    )
    assert.deepEqual(
      await dbA.query(
        'select op, seq::float8 as seq from record_changes where account_id=$1 order by seq',
        [owner],
      ),
      entries.slice(0, retry ? 1 : 2).map(({ op, seq }) => ({ op, seq })),
    )
  })
}

/** Seeds a written item and prepares single-operation requests for both connections. */
async function attachmentRaceFixture() {
  const app = harness(dbA)
  const client = await login(app)
  const owner = client.account.id
  const otherDevice = await login(app, {}, owner)
  const { epoch } = await snapshot(dbA, owner)
  const written = writtenItem(owner, id())
  const { itemId } = written.item

  /** Sends one operation when the chosen connection is ready. */
  function commit(
    wire: ReturnType<typeof command>,
    bearer = client.session.accessToken,
  ) {
    /** Returns the validated receipt from the selected connection. */
    async function sendCommit({ app }: ReturnType<typeof harness>) {
      const route = routes['records-commit']
      const response = await send(app, 'POST', route.path, {
        bearer,
        build: wire.kind === 'remove' ? 1177 : undefined,
        body: {
          owner,
          epoch,
          operations: [wire],
          recordFirst: wire.kind === 'attach',
        },
      })
      assert.equal(response.status, 200, await response.clone().text())
      return route.response.parse(await response.json()).results[0]
    }
    return sendCommit
  }
  assert.equal((await commit(command(written))(app)).result, 'committed')
  return { owner, written, itemId, commit, otherDevice }
}

test('concurrent attachments to one item both commit in account-lock order', async () => {
  const { owner, itemId, commit, otherDevice } = await attachmentRaceFixture()
  const first = attachment(owner, itemId)
  const second = attachment(owner, itemId)
  const [a, b] = await orderedRace(
    'insert into record_changes',
    commit(command(first)),
    commit(command(second), otherDevice.session.accessToken),
  )
  assert.deepEqual(
    [a, b].map(({ result, entry }) => [result, entry?.seq]),
    [
      ['committed', 2],
      ['committed', 3],
    ],
  )
  assert.deepEqual(
    await attachedLinks(dbA, owner, itemId),
    [first, second].map(({ op, photo }, ordinal) => ({
      photoId: photo.photoId,
      saveId: op,
      ordinal,
    })),
  )
})

for (const removeFirst of [true, false]) {
  test(`concurrent attach and removal converge when ${removeFirst ? 'removal' : 'attach'} locks first`, async () => {
    const { owner, written, itemId, commit, otherDevice } =
      await attachmentRaceFixture()
    const body = attachment(owner, itemId)
    const attach = commit(command(body))
    const remove = commit(
      removeWrittenItem(written),
      otherDevice.session.accessToken,
    )
    const [first, second] = await orderedRace(
      'insert into record_changes',
      removeFirst ? remove : attach,
      removeFirst ? attach : remove,
    )
    assert.equal(first.result, 'committed')
    assert.deepEqual(await attachedLinks(dbA, owner, itemId), [])
    assert.deepEqual(
      await dbA.query(
        'select 1 from items where account_id=$1 and item_id=$2',
        [owner, itemId],
      ),
      [],
    )
    if (removeFirst) {
      assert.equal(second.result, 'removed')
      assert.deepEqual(second.entry, first.entry)
      assert.equal(
        await photoObject(dbA, { owner, photoId: body.photo.photoId }),
        undefined,
      )
      assert.equal((await snapshot(dbA, owner)).high, 2)
    } else {
      assert.equal(second.result, 'committed')
      await assertRetiredAttachments(dbA, owner, [body.photo.photoId])
      assert.deepEqual(
        await dbA.query(
          'select kind,body,digest from record_changes where account_id=$1 and op=$2',
          [owner, body.op],
        ),
        [{ kind: 'purged', body: null, digest: null }],
      )
      assert.equal((await snapshot(dbA, owner)).high, 3)
    }
  })
}

for (const removeFirst of [true, false]) {
  test(`concurrent removal and edit leave no edit body when ${removeFirst ? 'removal' : 'edit'} locks first`, async () => {
    const client = await login(harness(dbA))
    const owner = client.account.id
    const { epoch } = await snapshot(dbA, owner)
    const saved = saveRecordBody.parse(capture(owner))
    const { itemId } = saved.item
    await dbA.transaction((sql) => saveCapture(sql, saved))
    const edit = command(editItem(owner, itemId))
    const remove = command({
      owner,
      itemId,
      op: id(),
      kind: 'remove',
      changedAt: saved.changedAt,
      removedAt: saved.changedAt,
      photoId: saved.photo.photoId,
    })
    const route = routes['records-commit']
    const commit =
      (operation: typeof edit | typeof remove) =>
      async (testApp: ReturnType<typeof harness>) => {
        const response = await send(testApp.app, 'POST', route.path, {
          bearer: client.session.accessToken,
          body: { owner, epoch, operations: [operation] },
        })
        assert.equal(response.status, 200)
        return route.response.parse(await response.json()).results[0]
      }
    const [first, second] = await orderedRace(
      'select high from sync_heads',
      commit(removeFirst ? remove : edit),
      commit(removeFirst ? edit : remove),
    )
    assert.equal(first.result, 'committed')
    assert.equal(second.result, removeFirst ? 'removed' : 'committed')
    const removal = removeFirst ? first : second
    assert.equal(removal.entry?.op, remove.op)
    if (removeFirst) assert.deepEqual(second.entry, removal.entry)
    assert.deepEqual(
      await dbA.query(
        'select kind, body, digest from record_changes where account_id=$1 and op=$2',
        [owner, edit.op],
      ),
      removeFirst ? [] : [{ kind: 'purged', body: null, digest: null }],
    )
  })
}

for (const race of [
  'two removals',
  'removal before move',
  'move before removal',
]) {
  test(`concurrent arranged removal: ${race}`, async () => {
    const sub = id()
    const firstDevice = await login(harness(dbA), { sub })
    const owner = firstDevice.account.id
    const secondDevice = await login(harness(dbB), { sub }, owner)
    const { epoch } = await snapshot(dbA, owner)
    const saved = saveRecordBody.parse(capture(owner))
    const from = saved.membership.mealId
    await dbA.transaction((sql) => saveCapture(sql, saved))
    const move = arrangeMove(owner, saved.item.itemId, from)
    const remove = {
      owner,
      op: id(),
      kind: 'remove',
      changedAt: saved.changedAt,
      removedAt: saved.changedAt,
      itemId: saved.item.itemId,
      photoId: saved.photo.photoId,
    }
    const route = routes['records-commit']
    const commit =
      (wire: ReturnType<typeof command>, device = firstDevice) =>
      async ({ app }: ReturnType<typeof harness>) => {
        const response = await send(app, 'POST', route.path, {
          bearer: device.session.accessToken,
          body: { owner, epoch, operations: [wire] },
        })
        assert.equal(response.status, 200, await response.clone().text())
        return route.response.parse(await response.json()).results[0]
      }
    const choice = command(place(owner, from))
    assert.equal((await commit(choice)(harness(dbA))).result, 'committed')
    const duplicate = command({ ...remove, op: id() })
    const removal = command(remove)
    const moving = command(move)
    const [first, second] = await orderedRace(
      'select high from sync_heads',
      commit(race === 'move before removal' ? moving : removal),
      commit(
        race === 'two removals'
          ? duplicate
          : race === 'move before removal'
            ? removal
            : moving,
        secondDevice,
      ),
    )
    assert.equal(first.result, 'committed')
    assert.equal(
      second.result,
      race === 'two removals' ? 'removed' : 'committed',
    )
    if (race === 'two removals') assert.deepEqual(second.entry, first.entry)
    assert.deepEqual(
      await dbA.query('select op from removed_items where account_id=$1', [
        owner,
      ]),
      [{ op: removal.op }],
    )
    for (const mealId of [from, move.to]) {
      assert.equal(await readMealPresence(dbA, owner, mealId), 'empty')
    }
    assert.deepEqual(
      await dbA.query(
        `select kind, item_id, body is null as purged from record_changes
         where account_id=$1 and op=any($2::uuid[]) order by seq`,
        [owner, [choice.op, moving.op]],
      ),
      [
        { kind: 'purged', item_id: null, purged: true },
        ...(race === 'two removals'
          ? []
          : [{ kind: 'arrange', item_id: null, purged: false }]),
      ],
    )
    assert.deepEqual(
      await dbA.query('select state from photo_objects where account_id=$1', [
        owner,
      ]),
      [{ state: 'retired' }],
    )
  })
}

for (const change of ['merge', 'remove'] as const) {
  for (const writeFirst of [true, false]) {
    test(`concurrent written addition and ${change}: ${writeFirst ? 'write' : change} locks first`, async () => {
      const sub = id()
      const writer = await login(harness(dbA), { sub })
      const owner = writer.account.id
      const editor = await login(harness(dbB), { sub }, owner)
      const { epoch } = await snapshot(dbA, owner)
      const mealId = id()
      const original = writtenItem(owner, mealId)
      const choice = place(owner, mealId)
      const added = writtenItem(owner, mealId)
      const write = command({
        ...added,
        item: { ...added.item, clockSource: 'meal' },
        membership: {
          ...added.membership,
          basis: 'chosen',
          shownDecisionId: choice.op,
          choice: 'kept',
        },
        location: null,
        shownDecision: choice.decision,
      })
      const destination = writtenItem(owner, id())
      const target = destination.membership.mealId
      const competing =
        change === 'merge'
          ? command({
              owner,
              kind: 'arrange',
              op: id(),
              action: 'merge',
              from: target,
              other: mealId,
              earlier: mealId,
              itemId: destination.item.itemId,
              changedAt: '2026-12-31T10:00:00.001Z',
            })
          : command({
              owner,
              kind: 'remove',
              op: id(),
              itemId: original.item.itemId,
              photoId: null,
              changedAt: original.changedAt,
              removedAt: original.changedAt,
            })

      /** Submits one of the competing operations through an authenticated connection. */
      function commit(wire: ReturnType<typeof command>, device = writer) {
        return async ({ app }: ReturnType<typeof harness>) => {
          const route = routes['records-commit']
          const response = await send(app, 'POST', route.path, {
            bearer: device.session.accessToken,
            body: { owner, epoch, operations: [wire] },
          })
          assert.equal(response.status, 200, await response.clone().text())
          const [result] = route.response.parse(await response.json()).results
          assert.equal(result.result, 'committed')
          assert.deepEqual(result.entry, { ...wire, seq: result.entry?.seq })
          assert.ok(result.entry)
          return result.entry.seq
        }
      }

      const first = harness(dbA)
      await commit(command(original))(first)
      let high = await commit(command(choice))(first)
      if (change === 'merge') high = await commit(command(destination))(first)
      const writing = commit(write, writer)
      const editing = commit(competing, editor)
      assert.deepEqual(
        await orderedRace(
          'select high from sync_heads',
          writeFirst ? writing : editing,
          writeFirst ? editing : writing,
        ),
        [high + 1, high + 2],
      )
      const arrangements = await readMealArrangements(dbA, owner)
      const expectedMeal = change === 'merge' ? target : mealId
      const { mealByItem } = await readMealMembership(
        dbA,
        owner,
        arrangements,
        [expectedMeal],
      )
      const expectedItems =
        change === 'merge' ? [original, added, destination] : [added]
      assert.deepEqual(
        mealByItem,
        new Map(expectedItems.map(({ item }) => [item.itemId, expectedMeal])),
      )
      assert.deepEqual(
        await dbA.query(
          'select decision_id from place_decisions where account_id=$1 and meal_id=$2',
          [owner, mealId],
        ),
        [{ decision_id: choice.op }],
      )
    })
  }
}

test('two devices race on the identity constraint, then share one account and append eight ordered agreements', async () => {
  const seed = harness(dbA)
  const one = await begin(seed)
  const two = await begin(seed)
  const [first, second] = await orderedRace(
    'insert into account_identities',
    (t) => finish(t, one.request),
    (t) => finish(t, two.request),
  )
  assert.equal(first.account.id, second.account.id)
  assert.equal(first.account.createdNow, true)
  assert.equal(second.account.createdNow, false)
  assert.equal(await count(dbA, 'select count(*)::int from accounts'), 1)
  assert.equal(
    await count(dbA, 'select count(*)::int from account_identities'),
    1,
  )
  assert.equal(
    await count(
      dbA,
      'select count(*)::int from accounts a where not exists (select 1 from account_identities i where i.account_id = a.id)',
    ),
    0,
  )
  assert.equal(
    await count(
      dbA,
      'select count(*)::int from sessions where revoked_at is null',
    ),
    2,
  )
  const consents = await dbA.query<{ seq: string; request_id: string }>(
    'select seq, request_id from consent_events order by seq',
  )
  assert.deepEqual(
    consents.map(({ seq }) => Number(seq)),
    [1, 2, 3, 4, 5, 6, 7, 8],
  )
  assert.deepEqual(
    consents.map(({ request_id }) => request_id),
    [
      ...Array<string>(4).fill(one.body.attemptId),
      ...Array<string>(4).fill(two.body.attemptId),
    ],
  )
})

test('two sends of one attempt serialize and only the latest session remains live', async () => {
  const { request } = await begin(harness(dbA))
  const [first, second] = await orderedRace(
    'from auth_attempts where id = $1 for update',
    (t) => finish(t, request),
    (t) => finish(t, request),
  )
  assert.deepEqual(first.account, second.account)
  assert.notEqual(first.session.id, second.session.id)
  assert.equal(await count(dbA, 'select count(*)::int from accounts'), 1)
  assert.equal(await count(dbA, 'select count(*)::int from consent_events'), 4)
  assert.deepEqual(
    await dbA.query('select id from sessions where revoked_at is null'),
    [{ id: second.session.id }],
  )
  assert.deepEqual(
    await dbA.query('select revoke_reason from sessions where id = $1', [
      first.session.id,
    ]),
    [{ revoke_reason: 'superseded' }],
  )
})

test('two simultaneous refreshes leave one usable child refresh token', async () => {
  const { session } = await login(harness(dbA))
  const [first, second] = await orderedRace(
    'from sessions\n       where id = (select session_id',
    (t) => rotate(t, session.refreshToken),
    (t) => rotate(t, session.refreshToken),
  )
  assert.equal(first.id, second.id)
  assert.notEqual(first.refreshToken, second.refreshToken)
  assert.equal(
    await count(
      dbA,
      'select count(*)::int from refresh_tokens where used_at is null and revoked_at is null',
    ),
    1,
  )
  assert.equal(
    await count(
      dbA,
      `select count(*)::int from refresh_tokens
    where used_at is null and revoked_at is not null`,
    ),
    1,
  )
  assert.deepEqual(
    await dbA.query(
      'select session_id from refresh_tokens where token_hash = $1 and revoked_at is null',
      [await sha256(second.refreshToken)],
    ),
    [{ session_id: second.id }],
  )
})

test('a revoke behind refresh also revokes the pair that refresh just issued', async () => {
  const { session } = await login(harness(dbA))
  const [refreshed, revocation] = await orderedRace(
    'from sessions\n       where id = (select session_id',
    (t) => rotate(t, session.refreshToken),
    (t) =>
      send(t.app, 'POST', '/v1/auth/revoke', {
        body: { refreshTokens: [session.refreshToken] },
      }),
  )
  assert.equal(revocation.status, 204)
  const t = harness(dbA)
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: refreshed.accessToken }),
    'access_token_invalid',
  )
  await expectProblem(
    await send(t.app, 'POST', '/v1/auth/refresh', {
      body: { refreshToken: refreshed.refreshToken },
    }),
    'session_revoked',
  )
})

test('a refresh behind revoke cannot issue a pair', async () => {
  const { session } = await login(harness(dbA))
  const [revocation, refresh] = await orderedRace(
    'update sessions set revoked_at',
    (t) =>
      send(t.app, 'POST', '/v1/auth/revoke', {
        body: { refreshTokens: [session.refreshToken] },
      }),
    (t) =>
      send(t.app, 'POST', '/v1/auth/refresh', {
        body: { refreshToken: session.refreshToken },
      }),
  )
  assert.equal(revocation.status, 204)
  await expectProblem(refresh, 'session_revoked')
  assert.equal(await count(dbA, 'select count(*)::int from refresh_tokens'), 1)
  assert.equal(await count(dbA, 'select count(*)::int from access_tokens'), 0)
})

test('trying the replaced child after two refreshes revokes the family', async () => {
  const t = harness(dbA)
  const { session } = await login(t)
  const [first, second] = await orderedRace(
    'from sessions\n       where id = (select session_id',
    (app) => rotate(app, session.refreshToken),
    (app) => rotate(app, session.refreshToken),
  )
  assert.notEqual(first.refreshToken, second.refreshToken)
  const late = await send(t.app, 'POST', '/v1/auth/refresh', {
    body: { refreshToken: first.refreshToken },
  })
  await expectProblem(late, 'session_revoked')
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: second.accessToken }),
    'access_token_invalid',
  )
  assert.equal(
    await count(
      dbA,
      'select count(*)::int from refresh_tokens where revoked_at is null',
    ),
    0,
  )
})

test('resending a sign-in behind refresh revokes the newly refreshed old session', async () => {
  const seed = harness(dbA)
  const { request } = await begin(seed)
  const original = await finish(seed, request)
  const [rotated, replay] = await orderedRace(
    'from sessions\n       where id = (select session_id',
    (t) => rotate(t, original.session.refreshToken),
    (t) => finish(t, request),
  )
  assert.deepEqual(replay.account, original.account)
  assert.notEqual(replay.session.id, rotated.id)
  await expectProblem(
    await send(seed.app, 'GET', '/v1/me', { bearer: rotated.accessToken }),
    'access_token_invalid',
  )
  await expectProblem(
    await send(seed.app, 'POST', '/v1/auth/refresh', {
      body: { refreshToken: rotated.refreshToken },
    }),
    'session_revoked',
  )
  assert.equal(await count(dbA, 'select count(*)::int from consent_events'), 4)
})

test('refresh waits for cleanup of expired access in the same live session', async () => {
  const seed = harness(dbA)
  const { session } = await login(seed)
  const expiration = seed.clock.now() + 2 * day
  const [, refreshed] = await orderedRace(
    'delete from access_tokens',
    (t) => cleanup(t.deps.db, expiration),
    (t) => rotate(t, session.refreshToken),
  )
  assert.equal(session.id, refreshed.id)
  await expectProblem(
    await send(seed.app, 'GET', '/v1/me', { bearer: session.accessToken }),
    'access_token_invalid',
  )
  assert.equal(
    (await send(seed.app, 'GET', '/v1/me', { bearer: refreshed.accessToken }))
      .status,
    200,
  )
})

for (const action of ['refresh', 'revoke'] as const) {
  test(`cleanup defers expired access keys when a ${action} holds the session lock`, async () => {
    const seed = harness(dbA)
    const { session } = await login(seed)
    const timestamp = seed.clock.now() + 2 * day
    const gate = pauseAfter(
      dbA,
      action === 'refresh'
        ? 'from sessions\n       where id = (select session_id'
        : 'update sessions set revoked_at',
    )
    const t = harness(gate.paused)
    const mutation =
      action === 'refresh'
        ? rotate(t, session.refreshToken)
        : send(t.app, 'POST', '/v1/auth/revoke', {
            body: { refreshTokens: [session.refreshToken] },
          })
    void mutation.catch(() => undefined)
    const tokenHash = await sha256(session.accessToken)
    try {
      await Promise.race([
        gate.reached.promise,
        mutation.then(() => assert.fail('The session lock was not held')),
      ])
      await cleanup(dbB, timestamp)
      assert.equal(
        (
          await dbB.query('select 1 from access_tokens where token_hash = $1', [
            tokenHash,
          ])
        ).length,
        1,
      )
    } finally {
      gate.release.resolve()
      await mutation
    }
    if (action === 'refresh') await cleanup(dbB, timestamp)
    assert.equal(
      (
        await dbB.query('select 1 from access_tokens where token_hash = $1', [
          tokenHash,
        ])
      ).length,
      0,
    )
  })
}
