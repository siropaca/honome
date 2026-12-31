import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { arrangeRecordBody, routes } from '@honome/api'
import {
  assertReleasedResponse,
  checkReleasedContracts,
} from '@honome/api/released'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { mergeRestoreData } from '../scripts/operations/restore-data.ts'
import { startPGlite } from '../scripts/pglite.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import type { Db } from '../src/deps.ts'
import { commitCommands } from '../src/records/commit.ts'
import { lockHead } from '../src/records/stream.ts'
import { capture, command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, harness, login, send } from './support.ts'

export function arrangeMove(owner: string, itemId = id(), from = id()) {
  return {
    owner,
    op: id(),
    kind: 'arrange' as const,
    action: 'move' as const,
    changedAt: '2026-12-31T10:00:00.001Z',
    from,
    to: id(),
    itemId,
    items: [itemId],
  }
}

const commitRoute = routes['records-commit']

async function commitReply(response: Response) {
  assert.equal(response.status, 200, await response.clone().text())
  return commitRoute.response.parse(await response.json())
}

/** Verifies the opaque stream entry through the current and published HTTP contracts. */
export async function arrangeCases(t: TestContext, db: Db) {
  let dropReceipt = false
  const wrapped: Db = {
    query: db.query,
    transaction: async (work) => {
      const receipt = await db.transaction(work)
      if (dropReceipt) {
        dropReceipt = false
        throw Object.assign(new Error('lost response'), { code: 'ECONNRESET' })
      }
      return receipt
    },
  }
  const { a, b, app, owner, post, head } = await recordClient(wrapped, {
    photos: memoryPhotoStore(),
  })
  const { epoch } = await head()
  const saved = capture(owner)
  const move = {
    ...arrangeMove(owner, saved.item.itemId, saved.membership.mealId),
    saveId: saved.saveId,
  }
  const raw = JSON.stringify(move, null, 2)
  const wire = command(move, raw)
  const input = { owner, epoch, operations: [wire] }

  await t.test(
    'arrange validates ownership, generation and the source digest',
    async () => {
      await expectProblem(
        await post(commitRoute.path, input, b),
        'owner_mismatch',
      )
      await expectProblem(
        await post(commitRoute.path, { ...input, owner: b.account.id }, b),
        'owner_mismatch',
      )
      const stale = await expectProblem(
        await post(commitRoute.path, { ...input, epoch: crypto.randomUUID() }),
        'sync_reset',
      )
      assert.equal('epoch' in stale && stale.epoch, epoch)
      const invalid = await expectProblem(
        await post(commitRoute.path, {
          ...input,
          operations: [{ ...wire, body: JSON.stringify(move) }],
        }),
        'content_mismatch',
      )
      assert.equal('op' in invalid && invalid.op, wire.op)
      assert.equal((await head()).high, 0)
    },
  )

  await t.test(
    'arrange survives response loss and removal of its first item',
    async () => {
      const save = await commitReply(
        await post(commitRoute.path, {
          owner,
          epoch,
          operations: [command(saved)],
          recordFirst: true,
        }),
      )
      assert.equal(save.results[0].result, 'committed')

      dropReceipt = true
      await expectProblem(await post(commitRoute.path, input), 'unavailable')
      const entry = { ...wire, seq: save.high + 1 }
      const receipt = await commitReply(await post(commitRoute.path, input))
      assert.equal(receipt.high, entry.seq)
      assert.deepEqual(receipt.results, [
        { op: wire.op, result: 'committed', entry, photoId: null },
      ])
      const conflict = await expectProblem(
        await post(commitRoute.path, { ...input, operations: [command(move)] }),
        'request_mismatch',
      )
      assert.equal('op' in conflict && conflict.op, wire.op)

      const removal = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: move.changedAt,
        removedAt: move.changedAt,
        itemId: move.itemId,
        photoId: saved.photo.photoId,
      })
      const removed = await commitReply(
        await post(commitRoute.path, { ...input, operations: [removal] }),
      )
      assert.equal(removed.results[0].result, 'committed')
      const retry = await commitReply(await post(commitRoute.path, input))
      assert.equal(retry.high, removed.high)
      assert.deepEqual(retry.results, receipt.results)
      const reusedSave = await expectProblem(
        await post(commitRoute.path, {
          ...input,
          operations: [command({ ...move, op: saved.op })],
        }),
        'request_mismatch',
      )
      assert.equal('op' in reusedSave && reusedSave.op, saved.op)
      assert.deepEqual(
        await db.query(
          `select item_id, meal_id, save_id, photo_id from record_changes
         where account_id=$1 and kind='arrange'`,
          [owner],
        ),
        [{ item_id: null, meal_id: null, save_id: null, photo_id: null }],
      )

      const late = command({ ...move, op: id() })
      const accepted = await commitReply(
        await post(commitRoute.path, { ...input, operations: [late] }),
      )
      assert.equal(accepted.high, removed.high + 1)
      assert.deepEqual(accepted.results[0].entry, {
        ...late,
        seq: accepted.high,
      })

      const releases = checkReleasedContracts(478)
      const legacy = releases.find(({ build }) => build === 1015)
      assert.ok(legacy)
      const bearer = a.session.accessToken
      const page = await send(app, 'POST', routes['records-changes'].path, {
        bearer,
        build: legacy.build,
        body: {
          owner,
          epoch,
          after: save.high,
          anchor: saved.op,
          through: accepted.high,
        },
      })
      assert.equal(page.status, 200, await page.clone().text())
      const changes = routes['records-changes'].response.parse(
        await page.json(),
      )
      assertReleasedResponse(releases, 'records-changes', changes)
      assert.deepEqual(changes.entries, [
        entry,
        { ...removal, seq: removed.high },
        { ...late, seq: accepted.high },
      ])
      const anchored = await send(app, 'POST', routes['records-head'].path, {
        bearer,
        build: legacy.build,
        body: { owner, epoch, cursor: entry.seq, anchor: entry.op },
      })
      assert.equal(anchored.status, 200, await anchored.clone().text())
      const snapshot = routes['records-head'].response.parse(
        await anchored.json(),
      )
      assertReleasedResponse(releases, 'records-head', snapshot)
      assert.equal(snapshot.high, accepted.high)
    },
  )
}

/** Checks the server side of restore comparison and replay across an epoch change. */
export async function arrangeRestoreCase(db: Db) {
  const source = await startPGlite()
  try {
    await migrate(source.db)
    await registerDocuments(source.db)
    const origin = harness(source.db)
    const subject = id()
    const originSession = await login(origin, { sub: subject })
    const owner = originSession.account.id
    const target = await recordClient(db)
    const { epoch: before } = await target.head()
    await source.db.query('update restore_state set epoch=$1 where singleton', [
      before,
    ])
    const retained = command(arrangeMove(target.owner))
    const retainedReceipt = await commitReply(
      await target.post(commitRoute.path, {
        owner: target.owner,
        epoch: before,
        operations: [retained],
      }),
    )
    const missing = command(arrangeMove(owner))
    await commitReply(
      await send(origin.app, 'POST', commitRoute.path, {
        bearer: originSession.session.accessToken,
        body: { owner, epoch: before, operations: [missing] },
      }),
    )

    const epoch = crypto.randomUUID()
    await db.transaction(async (sql) => {
      await sql.query('update restore_state set epoch=$1 where singleton', [
        epoch,
      ])
      await mergeRestoreData(sql, source.db, epoch, new Date(), [])
      await sql.query(
        "update sessions set revoked_at=now(),revoke_reason='restore' where revoked_at is null",
      )
    })
    const reauth = await login(target, { sub: subject }, owner)
    const post = (path: string, body: unknown) =>
      send(target.app, 'POST', path, {
        bearer: reauth.session.accessToken,
        body,
      })
    const stale = await expectProblem(
      await post(routes['records-head'].path, {
        owner,
        epoch: before,
        cursor: 1,
        anchor: missing.op,
      }),
      'sync_reset',
    )
    assert.equal('epoch' in stale && stale.epoch, epoch)
    const restored = await post(routes['records-head'].path, {
      owner,
      epoch,
      cursor: 0,
      anchor: null,
    })
    assert.equal(restored.status, 200, await restored.clone().text())
    assert.equal(
      routes['records-head'].response.parse(await restored.json()).high,
      0,
    )
    const replayed = await commitReply(
      await post(commitRoute.path, { owner, epoch, operations: [missing] }),
    )
    assert.deepEqual(replayed.results[0].entry, { ...missing, seq: 1 })

    const targetIdentity = await db.query<{ subject: string }>(
      'select subject from account_identities where account_id=$1',
      [target.owner],
    )
    const targetSession = await login(
      target,
      { sub: targetIdentity[0].subject },
      target.owner,
    )
    const retry = await commitReply(
      await send(target.app, 'POST', commitRoute.path, {
        bearer: targetSession.session.accessToken,
        body: { owner: target.owner, epoch, operations: [retained] },
      }),
    )
    assert.deepEqual(retry, { ...retainedReceipt, epoch })
  } finally {
    await source.close()
  }
}

/** Exercises the scoped stream deletion used when records and their account are erased. */
export async function arrangeAccountErasureCase(db: Db) {
  const erased = crypto.randomUUID()
  const kept = crypto.randomUUID()
  const move = arrangeMove(erased)
  const [{ epoch }] = await db.query<{ epoch: string }>(
    'select epoch from restore_state',
  )
  await db.query('insert into accounts(id) values($1),($2)', [erased, kept])
  await db.transaction(async (sql) => {
    await sql.query('set local role app')
    for (const owner of [erased, kept]) {
      const body = arrangeRecordBody.parse({ ...move, owner })
      const state = await lockHead(sql, owner, epoch)
      await commitCommands(
        sql,
        state,
        [{ body, wire: { ...command(body), kind: body.kind } }],
        {},
        new Date(),
      )
    }
  })
  await db.transaction(async (sql) => {
    await sql.query('delete from record_changes where account_id=$1', [erased])
    await sql.query('delete from sync_heads where account_id=$1', [erased])
    await sql.query('delete from accounts where id=$1', [erased])
  })
  assert.deepEqual(
    await db.query('select account_id, kind from record_changes where op=$1', [
      move.op,
    ]),
    [{ account_id: kept, kind: 'arrange' }],
  )
}
