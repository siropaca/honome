import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import type { Db } from '../src/deps.ts'
import { arrangeMove } from './arrange-cases.ts'
import { capture, command, place } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { send } from './support.ts'

/** Exercises membership checks and writes through the real commit endpoint. */
export async function arrangeMealWriteCases(t: TestContext, db: Db) {
  const { a, app, owner, head } = await recordClient(db, {
    photos: memoryPhotoStore(),
  })
  const { epoch } = await head()
  const route = routes['records-commit']

  async function commit(wire: ReturnType<typeof command>, build = 1016) {
    const response = await send(app, 'POST', route.path, {
      bearer: a.session.accessToken,
      build,
      body: {
        owner,
        epoch,
        operations: [wire],
        ...(wire.kind === 'save' && { recordFirst: true }),
      },
    })
    assert.equal(response.status, 200, await response.clone().text())
    const [result] = route.response.parse(await response.json()).results
    assert.ok(result)
    return result
  }

  async function accept(wire: ReturnType<typeof command>, build?: number) {
    const result = await commit(wire, build)
    assert.equal(result.result, 'committed')
    assert.ok(result.entry)
    assert.deepEqual(result.entry, { seq: result.entry.seq, ...wire })
    return { ...result, entry: result.entry }
  }

  const at = '2026-12-31T10:00:00.001Z'
  const sampleMemo = 'fixture meal memo' // check-literals: allow test input
  function memo(mealId: string, value: string | null = sampleMemo) {
    const body = {
      owner,
      op: id(),
      kind: 'mealMemo',
      mealId,
      installId: crypto.randomUUID(),
      build: 1015,
      changedAt: at,
      offsetMin: 540,
      memo: { value },
    }
    return command(body, JSON.stringify(body, null, 2))
  }

  function remove(saved: ReturnType<typeof capture>) {
    return command({
      owner,
      op: id(),
      kind: 'remove',
      changedAt: at,
      removedAt: at,
      itemId: saved.item.itemId,
      photoId: saved.photo.photoId,
    })
  }

  await t.test(
    'a copied shop keeps its registration under a new decision',
    async () => {
      const original = capture(owner)
      const destination = capture(owner)
      const originalPlace = place(
        owner,
        original.membership.mealId,
        id(),
        original.saveId,
      )
      const shop = {
        shopId: id(),
        name: 'Fixture shop', // check-literals: allow test input
        createdAt: at,
        createdOp: originalPlace.op,
        saveId: original.saveId,
        position: {
          lat: 35,
          lon: 139,
          accuracyM: 6,
          measuredAt: at,
          source: 'device',
          reduced: false,
        },
      }
      await accept(command(original))
      await accept(command(destination))
      await accept(
        command({
          ...originalPlace,
          decision: {
            ...originalPlace.decision,
            kind: 'shop',
            shopId: shop.shopId,
          },
          shop,
        }),
      )

      const copyTo = (mealId: string) => {
        const choice = place(owner, mealId)
        return command({
          ...choice,
          decision: { ...choice.decision, kind: 'shop', shopId: shop.shopId },
          shop,
        })
      }
      await accept(copyTo(destination.membership.mealId))

      const split = {
        ...arrangeMove(owner, original.item.itemId, original.membership.mealId),
        action: 'split',
        pending: null,
      }
      await accept(command(split))
      const transferred = copyTo(split.to)
      const first = await accept(transferred)
      assert.deepEqual(await commit(transferred), first)
      assert.deepEqual(
        await db.query(
          `select created_op, save_id, (position).lat as lat, (position).lon as lon
         from shops where account_id=$1 and shop_id=$2`,
          [owner, shop.shopId],
        ),
        [
          {
            created_op: shop.createdOp,
            save_id: shop.saveId,
            lat: 35,
            lon: 139,
          },
        ],
      )
      assert.deepEqual(
        await db.query(
          `select meal_id, save_id, shop_id from place_decisions
         where account_id=$1 and decision_id=$2`,
          [owner, transferred.op],
        ),
        [{ meal_id: split.to, save_id: null, shop_id: shop.shopId }],
      )
    },
  )

  await t.test(
    'an early place and memo can be retried after a split and its late save',
    async () => {
      const saved = capture(owner)
      const { mealId: from } = saved.membership
      const split = {
        ...arrangeMove(owner, saved.item.itemId, from),
        action: 'split',
        pending: null,
      }
      const wire = command(split)
      const { to } = split
      const choice = command(place(owner, to))
      const text = memo(to)
      assert.equal((await commit(choice)).result, 'emptyMeal')
      const arranged = await accept(wire)
      assert.equal((await commit(choice)).result, 'emptyMeal')
      assert.equal((await commit(text)).result, 'emptyMeal')
      assert.equal((await head()).high, arranged.entry.seq)
      assert.deepEqual(
        await db.query(
          'select 1 from meals where account_id=$1 and meal_id=$2',
          [owner, to],
        ),
        [],
      )

      const receipt = await accept(command(saved))
      assert.deepEqual(await commit(command(saved)), receipt)
      assert.deepEqual(await commit(wire), arranged)
      assert.equal(
        (await commit(command(place(owner, from)))).result,
        'emptyMeal',
      )
      assert.equal((await commit(memo(from))).result, 'emptyMeal')
      const acceptedMemo = await accept(text)
      const acceptedPlace = await accept(choice)
      assert.deepEqual(await commit(text), acceptedMemo)
      assert.deepEqual(await commit(choice), acceptedPlace)
      assert.equal(acceptedPlace.entry.seq, receipt.entry.seq + 2)
    },
  )

  await t.test(
    'a move into a meal with no stored membership accepts writes until removal',
    async () => {
      const saved = capture(owner)
      await accept(command(saved))
      const move = arrangeMove(
        owner,
        saved.item.itemId,
        saved.membership.mealId,
      )
      await accept(command(move))
      await accept(command(place(owner, move.to)))
      await accept(memo(move.to))
      await accept(remove(saved))
      const before = (await head()).high
      assert.equal(
        (await commit(command(place(owner, move.to)))).result,
        'emptyMeal',
      )
      assert.equal((await commit(memo(move.to))).result, 'emptyMeal')
      assert.equal((await head()).high, before)
      await accept(memo(move.to, null))
    },
  )

  await t.test(
    '1015 writes keep the original meal ID through a chain of merges and a late save',
    async () => {
      const late = capture(owner)
      const old = late.membership.mealId
      const middle = id()
      const target = id()
      const merge = (from: string, other: string, changedAt: string) =>
        command({
          owner,
          op: id(),
          kind: 'arrange',
          action: 'merge',
          from,
          other,
          earlier: other,
          itemId: late.item.itemId,
          changedAt,
        })
      // Delivery order is the reverse of the client's change order.
      const second = merge(target, middle, '2026-12-31T10:00:00.002Z')
      const first = merge(middle, old, at)
      await accept(second)
      await accept(first)
      const oldChoice = command(place(owner, old))
      const oldMemo = memo(old)
      assert.equal((await commit(oldChoice, 1015)).result, 'emptyMeal')
      assert.equal((await commit(oldMemo, 1015)).result, 'emptyMeal')
      await accept(command(late))
      const choice = await accept(oldChoice, 1015)
      const text = await accept(oldMemo, 1015)
      assert.deepEqual(await commit(oldChoice, 1015), choice)
      assert.deepEqual(await commit(oldMemo, 1015), text)
      await accept(command(place(owner, middle)), 1015)
      await accept(memo(target), 1015)
      await accept(command(place(owner, target)))
      assert.deepEqual(
        await db.query(
          'select meal_id from record_changes where account_id=$1 and op=any($2::uuid[]) order by seq',
          [owner, [oldChoice.op, oldMemo.op]],
        ),
        [{ meal_id: old }, { meal_id: old }],
      )
      assert.deepEqual(
        await db.query(
          'select meal_id from memberships where account_id=$1 and item_id=$2',
          [owner, late.item.itemId],
        ),
        [{ meal_id: old }],
      )
    },
  )
}
