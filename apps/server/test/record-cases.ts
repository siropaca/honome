import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { recordLimits, routes } from '@honome/api'
import { timeId } from '../src/auth/tokens.ts'
import { type Db, systemRandom } from '../src/deps.ts'
import { expectProblem, harness, login, send } from './support.ts'

/** Makes independent test IDs with the same version as the device. */
export function id() {
  return timeId(Date.now(), systemRandom)
}

/** Creates two authenticated accounts against the normal app entry points. */
export async function recordClient(
  db: Db,
  overrides: Parameters<typeof harness>[2] = {},
) {
  const test = harness(db, undefined, overrides)
  const a = await login(test, { sub: id() })
  const b = await login(test, { sub: id() })
  const owner = a.account.id
  /** Sends an authenticated request, optionally from the other account. */
  function post(path: string, body: unknown, actor = a) {
    return send(test.app, 'POST', path, {
      bearer: actor.session.accessToken,
      body,
    })
  }
  /** Reads the head with the envelope used for later requests. */
  async function head() {
    const res = await post(routes['records-head'].path, {
      owner,
      cursor: 0,
      anchor: null,
    })
    assert.equal(res.status, 200, await res.clone().text())
    return routes['records-head'].response.parse(await res.json())
  }
  return { ...test, a, b, owner, post, head }
}

/** Runs the same HTTP assertions on either local database. */
export async function readCases(t: TestContext, db: Db) {
  let selects = 0
  const measured: Db = {
    query: (statement, parameters) => {
      selects++
      return db.query(statement, parameters)
    },
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: (statement, parameters) => {
            selects++
            return sql.query(statement, parameters)
          },
        }),
      ),
  }
  const { owner, post, head, b } = await recordClient(measured)
  const snapshot = await head()
  assert.equal(snapshot.high, 0)
  await expectProblem(
    await post(
      routes['records-head'].path,
      { owner, cursor: 0, anchor: null },
      b,
    ),
    'owner_mismatch',
  )
  await t.test(
    'bounded pages preserve original bytes and purged anchors',
    async () => {
      const body = JSON.stringify({ future: '\\"'.repeat(10_000) })
      const digest = createHash('sha256').update(body).digest('hex')
      const ops = Array.from({ length: 20 }, id)
      await db.query(
        'insert into sync_heads(account_id, high) values ($1, $2)',
        [owner, ops.length],
      )
      await db.query(
        `insert into record_changes(account_id, seq, op, kind, body, digest)
      select $1, ord, op, 'future', convert_to($3, 'UTF8'), $4
      from unnest($2::uuid[]) with ordinality as changes(op, ord)`,
        [owner, ops, body, digest],
      )
      const input = {
        owner,
        epoch: snapshot.epoch,
        after: 0,
        anchor: null,
        through: ops.length,
      }
      selects = 0
      const one = await post(routes['records-changes'].path, {
        ...input,
        through: 1,
      })
      assert.equal(one.status, 200)
      assert.equal(
        routes['records-changes'].response.parse(await one.json()).entries
          .length,
        1,
      )
      const singlePageQueries = selects
      selects = 0
      const res = await post(routes['records-changes'].path, input)
      assert.equal(res.status, 200)
      const wire = await res.text()
      assert.equal(selects, singlePageQueries)
      assert.ok(Buffer.byteLength(wire) <= recordLimits.pageBytes)
      const page = routes['records-changes'].response.parse(JSON.parse(wire))
      assert.equal(page.more, true)
      assert.equal(page.entries[0].body, body)
      const last = page.entries.at(-1)
      assert.ok(last)
      await db.query(
        "update record_changes set kind = 'purged', body = null, digest = null where account_id = $1 and seq = $2",
        [owner, last.seq],
      )
      const rest = await post(routes['records-changes'].path, {
        ...input,
        after: last.seq,
        anchor: last.op,
      })
      assert.equal(rest.status, 200)
      assert.equal(
        routes['records-changes'].response.parse(await rest.json()).entries[0]
          .seq,
        last.seq + 1,
      )
      for (const invalid of [
        { ...input, through: ops.length + 1 },
        { ...input, after: last.seq, anchor: id() },
        { ...input, epoch: crypto.randomUUID() },
      ]) {
        const problem = await expectProblem(
          await post(routes['records-changes'].path, invalid),
          'sync_reset',
        )
        assert.equal('epoch' in problem && problem.epoch, snapshot.epoch)
      }
    },
  )
}
