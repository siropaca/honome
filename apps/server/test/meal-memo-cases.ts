import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { routes, saveRecordBody } from '@honome/api'
import type { Db } from '../src/deps.ts'
import { saveCapture } from '../src/records/record-data.ts'
import { capture, command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

export async function mealMemoCases(
  t: TestContext,
  db: Db,
  concurrent = false,
) {
  const { a, app, b, clock, owner, head, post } = await recordClient(db)
  const { epoch } = await head()
  const at = new Date(clock.now()).toISOString()
  const memo = (mealId: string, value: string | null) => ({
    owner,
    op: id(),
    kind: 'mealMemo' as const,
    mealId,
    installId: crypto.randomUUID(),
    build: 862,
    changedAt: at,
    offsetMin: 0,
    memo: { value },
  })
  async function addItem(mealId: string, account = owner) {
    const save = capture(account)
    save.membership.mealId = mealId
    await db.transaction((sql) => saveCapture(sql, saveRecordBody.parse(save)))
    return command({
      owner: account,
      op: id(),
      kind: 'remove',
      changedAt: at,
      itemId: save.item.itemId,
      removedAt: at,
      photoId: save.photo.photoId,
    })
  }
  const commit = (operation: ReturnType<typeof command>, actor = a) =>
    post(
      routes['records-commit'].path,
      { owner, epoch, operations: [operation] },
      actor,
    )
  async function receipt(operation: ReturnType<typeof command>) {
    const response = await commit(operation)
    assert.equal(response.status, 200)
    return routes['records-commit'].response.parse(await response.json())
      .results[0]
  }

  await t.test(
    'retries a text only after membership arrives and keeps exact bytes and receipts',
    async () => {
      const mealId = id()
      const operation = command({
        ...memo(mealId, '  fixture\n '),
        saveId: id(),
        itemId: id(),
        photoId: id(),
      })
      const before = (await head()).high
      await addItem(mealId, b.account.id)
      await expectProblem(await commit(operation, b), 'owner_mismatch')
      assert.equal((await receipt(operation)).result, 'emptyMeal')
      assert.equal((await head()).high, before)
      await addItem(mealId)
      const accepted = await receipt(operation)
      assert.equal(accepted.result, 'committed')
      assert.equal(accepted.entry?.body, operation.body)
      assert.equal(accepted.entry?.digest, operation.digest)
      assert.deepEqual(await receipt(operation), accepted)
      const [identity] = await db.query(
        'select meal_id,item_id,save_id,photo_id from record_changes where account_id=$1 and op=$2',
        [owner, operation.op],
      )
      assert.deepEqual(identity, {
        meal_id: mealId,
        item_id: null,
        save_id: null,
        photo_id: null,
      })
      const changed = command({
        ...memo(mealId, 'other fixture'),
        op: operation.op,
      })
      await expectProblem(await commit(changed), 'request_mismatch')
      const response = await send(app, 'POST', routes['records-changes'].path, {
        bearer: a.session.accessToken,
        build: 861,
        body: {
          owner,
          epoch,
          after: 0,
          anchor: null,
          through: accepted.entry?.seq,
        },
      })
      assert.equal(response.status, 200)
      assert.deepEqual(
        routes['records-changes'].response
          .parse(await response.json())
          .entries.at(-1),
        accepted.entry,
      )
    },
  )

  for (const clearFirst of [false, true]) {
    await t.test(
      `purges only when the last removal and newest null have both landed (${clearFirst})`,
      async () => {
        const mealId = id()
        const remove = await addItem(mealId)
        const removeFirst = await addItem(mealId)
        const text = command(memo(mealId, 'fixture'))
        const olderNull = command({
          ...memo(mealId, null),
          changedAt: '2026-12-01T00:00:00.000Z',
        })
        const clear = command({
          ...memo(mealId, null),
          op: 'ffffffff-ffff-7fff-bfff-ffffffffffff',
        })
        // Give each meal a distinct tie-breaking operation under the same owner.
        const finalNull = clearFirst
          ? command({
              ...memo(mealId, null),
              op: 'ffffffff-ffff-7fff-bfff-fffffffffffe',
            })
          : clear
        assert.equal((await receipt(olderNull)).result, 'committed')
        const original = await receipt(text)
        assert.equal(original.result, 'committed')
        if (clearFirst) await receipt(finalNull)
        await receipt(removeFirst)
        assert.deepEqual(await receipt(text), original)
        if (!clearFirst) await receipt(remove)
        assert.deepEqual(await receipt(text), original)
        await receipt(clearFirst ? remove : finalNull)
        const purged = await receipt(text)
        assert.equal(purged.result, 'purged')
        assert.deepEqual(purged.entry, {
          seq: original.entry?.seq,
          op: text.op,
          kind: 'purged',
          body: null,
          digest: null,
        })
        assert.equal((await receipt(olderNull)).result, 'committed')
        assert.equal((await receipt(finalNull)).result, 'committed')
      },
    )
  }

  await t.test(
    'a newer text survives a late null while the meal is temporarily empty',
    async () => {
      const mealId = id()
      const remove = await addItem(mealId)
      const text = command(memo(mealId, 'fixture'))
      const saved = await receipt(text)
      await receipt(remove)
      assert.equal(
        (
          await receipt(
            command({
              ...memo(mealId, null),
              changedAt: '2026-12-01T00:00:00.000Z',
            }),
          )
        ).result,
        'committed',
      )
      await addItem(mealId)
      assert.deepEqual(await receipt(text), saved)
    },
  )

  await t.test(
    'a lower operation ID at the same timestamp cannot clear the last text',
    async () => {
      for (const clearFirst of [false, true]) {
        const mealId = id()
        const remove = await addItem(mealId)
        const text = command({
          ...memo(mealId, '  fixture\n '),
          op: clearFirst
            ? 'ffffffff-ffff-7fff-bfff-fffffffffffc'
            : 'ffffffff-ffff-7fff-bfff-fffffffffffd',
        })
        const clear = command(memo(mealId, null))
        assert.ok(clear.op < text.op)
        if (clearFirst) assert.equal((await receipt(clear)).result, 'committed')
        const saved = await receipt(text)
        assert.equal(saved.entry?.body, text.body)
        assert.equal((await receipt(remove)).result, 'committed')
        assert.equal((await receipt(clear)).result, 'committed')
        assert.deepEqual(await receipt(text), saved)
      }
    },
  )

  await t.test(
    'last removal skips an unreadable memo and purges valid raw text only for its owner',
    async () => {
      const mealId = id()
      const remove = await addItem(mealId)
      await addItem(mealId, b.account.id)
      const foreign = command({
        ...memo(mealId, 'other fixture'),
        owner: b.account.id,
      })
      assert.equal(
        (
          await post(
            routes['records-commit'].path,
            {
              owner: b.account.id,
              epoch,
              operations: [foreign],
            },
            b,
          )
        ).status,
        200,
      )
      const text = memo(mealId, 'fixture')
      const special = command(
        text,
        `${JSON.stringify(text).slice(0, -1)},"future":{"number":1e200000,"nested":${'['.repeat(12_000)}0${']'.repeat(12_000)}}}`,
      )
      assert.equal((await receipt(special)).result, 'committed')
      const unreadable = command(memo(mealId, 'unreadable fixture'))
      assert.equal((await receipt(unreadable)).result, 'committed')
      await db.query(
        `update record_changes set body=$3 where account_id=$1 and op=$2`,
        [owner, unreadable.op, Buffer.from([0xff])],
      )
      const clear = command({
        ...memo(mealId, null),
        changedAt: new Date(clock.now() + 1).toISOString(),
      })
      assert.equal((await receipt(clear)).result, 'committed')
      assert.equal((await receipt(remove)).result, 'committed')
      assert.equal((await receipt(special)).result, 'purged')
      const [other] = await db.query(
        "select kind,convert_from(body,'UTF8') as body,digest from record_changes where account_id=$1 and op=$2",
        [b.account.id, foreign.op],
      )
      assert.deepEqual(other, {
        kind: foreign.kind,
        body: foreign.body,
        digest: foreign.digest,
      })
    },
  )

  if (concurrent)
    await t.test(
      'concurrent memo acceptance and last removal leave no text after an existing clear',
      async () => {
        const mealId = id()
        const remove = await addItem(mealId)
        const text = command(memo(mealId, 'fixture'))
        const clear = command({
          ...memo(mealId, null),
          changedAt: new Date(clock.now() + 1).toISOString(),
        })
        assert.equal((await receipt(clear)).result, 'committed')
        const [memoResult, removal] = await Promise.all([
          receipt(text),
          receipt(remove),
        ])
        assert.equal(removal.result, 'committed')
        assert.ok(['committed', 'emptyMeal'].includes(memoResult.result))
        const retry = await receipt(text)
        assert.equal(
          retry.result,
          memoResult.result === 'committed' ? 'purged' : 'emptyMeal',
        )
      },
    )

  await t.test(
    'validates canonical text and counts the UTF-8 bytes of the whole body',
    async () => {
      const mealId = id()
      await addItem(mealId)
      for (const value of ['', 'a\rb', 'a\u2028b', '\u0000', '\ud800'])
        await expectProblem(
          await commit(command(memo(mealId, value))),
          'content_mismatch',
        )
      const empty = memo(mealId, '')
      const length = 65_536 - Buffer.byteLength(JSON.stringify(empty))
      const text = '文'.repeat(Math.floor(length / 3)) + ' '.repeat(length % 3)
      assert.equal(
        (await receipt(command({ ...empty, memo: { value: text } }))).result,
        'committed',
      )
      await expectProblem(
        await commit(command({ ...empty, memo: { value: `${text} ` } })),
        'payload_too_large',
      )
    },
  )
}
