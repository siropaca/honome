import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { routes } from '@honome/api'
import { countsAsLatestFromClockSource, latestMealItem } from '@honome/domain'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import type { Db } from '../src/deps.ts'
import { arrangeMove } from './arrange-cases.ts'
import { capture, command, editItem, place } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

/** Builds a written item with pending location and no photo metadata. */
export function writtenItem(
  owner: string,
  mealId: string,
  paired = false,
  itemId = id(),
) {
  const { photo: _photo, link: _link, ...saved } = capture(owner, paired)
  return {
    ...saved,
    kind: 'write',
    item: { ...saved.item, itemId, method: 'written', clockSource: 'opened' },
    membership: { ...saved.membership, itemId, mealId, action: 'add' },
    location: { ...saved.location, itemId },
    name: { value: `Fixture written dish ${itemId}` },
  }
}

/** Verifies written items through the commit and changes routes on both databases. */
export async function writtenItemCases(t: TestContext, db: Db) {
  const photos = memoryPhotoStore()
  let inspections = 0
  const { a, app, owner, post, head } = await recordClient(db, {
    photos: {
      ...photos,
      inspect: async (target) => {
        inspections++
        return photos.inspect(target)
      },
    },
  })
  const { epoch } = await head()
  const route = routes['records-commit']

  /** Requests record-first only for seed photos. */
  function sendCommit(...operations: ReturnType<typeof command>[]) {
    return send(app, 'POST', route.path, {
      bearer: a.session.accessToken,
      build: 1129,
      body: {
        owner,
        epoch,
        operations,
        ...(operations.some(({ kind }) => kind === 'save') && {
          recordFirst: true,
        }),
      },
    })
  }

  /** Reads a successful commit response. */
  async function commit(...operations: ReturnType<typeof command>[]) {
    const response = await sendCommit(...operations)
    assert.equal(response.status, 200, await response.clone().text())
    return route.response.parse(await response.json())
  }

  /** Checks that the server retained the submitted operation. */
  async function accept(operation: ReturnType<typeof command>) {
    const [result] = (await commit(operation)).results
    assert.equal(result.result, 'committed')
    assert.deepEqual(result.entry, { ...operation, seq: result.entry?.seq })
  }

  /** Creates a meal containing a camera item. */
  async function seedMeal() {
    const saved = capture(owner)
    assert.equal((await commit(command(saved))).results[0].result, 'committed')
    return saved
  }

  /** Builds the removal for a camera or written item. */
  function removal(
    saved: ReturnType<typeof capture> | ReturnType<typeof writtenItem>,
  ) {
    return command({
      owner,
      kind: 'remove',
      op: id(),
      itemId: saved.item.itemId,
      photoId: 'photo' in saved ? saved.photo.photoId : null,
      changedAt: saved.changedAt,
      removedAt: saved.changedAt,
    })
  }

  /** Builds a meal memo or its later clear receipt. */
  function memo(mealId: string, value: string | null) {
    return command({
      owner,
      mealId,
      kind: 'mealMemo',
      op: id(),
      installId: crypto.randomUUID(),
      build: 1129,
      changedAt: value
        ? '2026-12-31T10:01:00.000Z'
        : '2026-12-31T10:02:00.000Z',
      offsetMin: 540,
      memo: { value },
    })
  }

  /** Confirms the affected sequence anchors no longer carry original text or digests. */
  async function assertPurged(...operations: ReturnType<typeof command>[]) {
    const ops = operations.map(({ op }) => op)
    assert.deepEqual(
      await db.query(
        'select op, kind, body, digest from record_changes where account_id=$1 and op=any($2::uuid[]) order by seq',
        [owner, ops],
      ),
      ops.map((op) => ({ op, kind: 'purged', body: null, digest: null })),
    )
  }

  await t.test(
    'a written addition keeps the shown place and needs no location row or photo',
    async () => {
      const camera = await seedMeal()
      const { mealId } = camera.membership
      const saved = writtenItem(owner, mealId)
      const shown = place(owner, mealId)
      const shop = {
        shopId: id(),
        name: 'Fixture shop',
        createdAt: shown.changedAt,
        createdOp: shown.op,
        saveId: null,
        position: null,
      }
      const write = command({
        ...saved,
        item: { ...saved.item, clockSource: 'meal' },
        membership: {
          ...saved.membership,
          basis: 'chosen',
          choice: 'kept',
          shownDecisionId: shown.op,
        },
        location: null,
        shownDecision: { ...shown.decision, kind: 'shop', shopId: shop.shopId },
        shownShop: shop,
      })
      const probes = inspections
      const reply = await commit(write)
      assert.deepEqual(reply.results, [
        {
          op: write.op,
          result: 'committed',
          photoId: null,
          entry: { ...write, seq: reply.high },
        },
      ])
      assert.deepEqual(await commit(write), reply)
      assert.equal(inspections, probes)
      assert.deepEqual(
        await db.query(
          `select i.method, i.clock_source, m.meal_id, m.basis, d.shop_id, d.seq,
        exists(select 1 from item_locations l where (l.account_id,l.item_id)=(i.account_id,i.item_id)) as located,
        exists(select 1 from item_photos p where (p.account_id,p.item_id)=(i.account_id,i.item_id)) as linked,
        exists(select 1 from photo_objects o where (o.account_id,o.item_id)=(i.account_id,i.item_id)) as reserved
       from items i join memberships m using (account_id,item_id,save_id)
       join place_decisions d on d.account_id=m.account_id and d.decision_id=m.shown_decision_id
       join shops s on s.account_id=d.account_id and s.shop_id=d.shop_id
       where i.account_id=$1 and i.item_id=$2`,
          [owner, saved.item.itemId],
        ),
        [
          {
            method: 'written',
            clock_source: 'meal',
            meal_id: mealId,
            basis: 'chosen',
            shop_id: shop.shopId,
            seq: null,
            located: false,
            linked: false,
            reserved: false,
          },
        ],
      )
      const members = await db.query<{
        item_id: string
        clock_source: string
        at_ms: number | string
      }>(
        `select i.item_id, i.clock_source, (extract(epoch from i.at) * 1000)::bigint as at_ms
         from items i
         join memberships m using (account_id,item_id,save_id)
         where i.account_id=$1 and m.meal_id=$2`,
        [owner, mealId],
      )
      const latest = latestMealItem(
        members.map(({ item_id, clock_source, at_ms }) => ({
          id: item_id,
          mealId,
          atMs: Number(at_ms),
          countsAsLatest: countsAsLatestFromClockSource(clock_source),
        })),
      )
      assert.equal(latest?.id, camera.item.itemId)
    },
  )

  await t.test(
    'a paired write commits once, accepts a late fix and loses its original on removal',
    async () => {
      const before = await seedMeal()
      const { mealId } = before.membership
      const saved = writtenItem(owner, mealId, true)
      assert.ok(saved.pairedPlaceId)
      const write = command(saved, JSON.stringify(saved, null, 2))
      const choice = command(
        place(owner, mealId, saved.pairedPlaceId, saved.saveId),
      )
      const probes = inspections
      const headBefore = (await head()).high
      await expectProblem(await sendCommit(write), 'content_mismatch')
      const [first, second] = await Promise.all([
        commit(choice, write),
        commit(choice, write),
      ])
      assert.deepEqual(first, second)
      assert.deepEqual(await commit(choice, write), first)
      assert.equal(first.high, headBefore + 2)
      assert.deepEqual(first.results, [
        {
          op: choice.op,
          result: 'committed',
          photoId: null,
          entry: { ...choice, seq: headBefore + 2 },
        },
        {
          op: write.op,
          result: 'committed',
          photoId: null,
          entry: { ...write, seq: headBefore + 1 },
        },
      ])
      const changes = routes['records-changes']
      const response = await post(changes.path, {
        owner,
        epoch,
        after: headBefore,
        anchor: before.op,
        through: first.high,
      })
      assert.equal(response.status, 200, await response.clone().text())
      assert.deepEqual(changes.response.parse(await response.json()).entries, [
        first.results[1].entry,
        first.results[0].entry,
      ])

      const competingWrite = writtenItem(
        owner,
        mealId,
        false,
        saved.item.itemId,
      )
      const changedWrite = command({
        ...saved,
        name: { value: 'Different fixture dish' },
      })
      for (const operations of [
        [command(competingWrite)],
        [changedWrite, choice],
      ]) {
        const rejected = await expectProblem(
          await sendCommit(...operations),
          'content_mismatch',
        )
        assert.equal(rejected.op, operations[0].op)
      }
      assert.equal((await head()).high, first.high)

      const op = id()
      const locate = command({
        owner,
        op,
        kind: 'locate',
        itemId: saved.item.itemId,
        saveId: saved.saveId,
        changedAt: saved.changedAt,
        pairedPlaceId: null,
        location: {
          ...saved.location,
          op,
          state: 'fixed',
          position: {
            lat: 0,
            lon: 0,
            accuracyM: 5,
            measuredAt: saved.changedAt,
            source: 'device',
            reduced: false,
          },
          resolvedAt: saved.changedAt,
        },
      })
      const located = await commit(locate)
      assert.equal(located.results[0].result, 'committed')
      assert.deepEqual(await commit(locate), located)
      assert.deepEqual(
        await db.query(
          'select op, state, (position).lat as lat from item_locations where account_id=$1 and item_id=$2 order by state desc',
          [owner, saved.item.itemId],
        ),
        [
          { op: saved.op, state: 'pending', lat: null },
          { op, state: 'fixed', lat: 0 },
        ],
      )

      const edit = command(editItem(owner, saved.item.itemId))
      assert.equal((await commit(edit)).results[0].result, 'committed')
      const removed = await commit(removal(saved))
      assert.equal(removed.results[0].result, 'committed')
      const retry = await commit(choice, write)
      assert.equal(retry.high, removed.high)
      assert.equal(retry.results[0].result, 'committed')
      assert.equal(retry.results[1].result, 'removed')
      assert.deepEqual(retry.results[1].entry, removed.results[0].entry)
      assert.equal(inspections, probes)
      await assertPurged(write, locate, edit)
      assert.deepEqual(
        await db.query(
          `select item_id from items where account_id=$1 and item_id=$2
       union all select item_id from memberships where account_id=$1 and item_id=$2
       union all select item_id from item_locations where account_id=$1 and item_id=$2`,
          [owner, saved.item.itemId],
        ),
        [],
      )
      assert.deepEqual(
        await db.query(
          "select op from record_changes where account_id=$1 and strpos(convert_from(body, 'UTF8'), $2)>0",
          [owner, saved.name.value],
        ),
        [],
      )
    },
  )

  await t.test(
    'a write that first arrives after removal only returns the tombstone',
    async () => {
      const {
        membership: { mealId },
      } = await seedMeal()
      const saved = writtenItem(owner, mealId)
      const removed = await commit(removal(saved))
      const write = command(saved)
      const late = await commit(write)
      assert.equal(late.high, removed.high)
      assert.deepEqual(late.results, [
        {
          op: write.op,
          result: 'removed',
          photoId: null,
          entry: removed.results[0].entry,
        },
      ])
      assert.deepEqual(await commit(write), late)
      assert.deepEqual(
        await db.query(
          'select 1 from items where account_id=$1 and item_id=$2',
          [owner, saved.item.itemId],
        ),
        [],
      )
    },
  )

  await t.test(
    'a moved written item keeps its destination meal until its removal',
    async () => {
      const saved = writtenItem(owner, id())
      const write = command(saved)
      const move = arrangeMove(
        owner,
        saved.item.itemId,
        saved.membership.mealId,
      )
      await accept(write)
      await accept(command(move))
      const choice = command(place(owner, move.to))
      const note = memo(move.to, 'Fixture destination memo')
      await accept(choice)
      await accept(note)
      await accept(removal(saved))
      await accept(memo(move.to, null))
      await assertPurged(write, choice, note)
      assert.deepEqual(
        await db.query(
          'select meal_id from meals where account_id=$1 and meal_id=any($2::uuid[])',
          [owner, [move.from, move.to]],
        ),
        [],
      )
    },
  )

  for (const firstMethod of ['camera', 'written'] as const) {
    for (const removeWrittenFirst of [false, true]) {
      await t.test(
        `a ${firstMethod} and written pair retains its place and memo after removing the ${removeWrittenFirst ? 'second' : 'first'} original`,
        async () => {
          const mealId = id()
          const camera = capture(owner)
          camera.membership.mealId = mealId
          const first =
            firstMethod === 'camera' ? camera : writtenItem(owner, mealId)
          const second = writtenItem(owner, mealId)
          const firstSave = command(first)
          const secondSave = command(second)
          await accept(firstSave)
          await accept(secondSave)
          const { to: _to, ...move } = arrangeMove(
            owner,
            first.item.itemId,
            mealId,
          )
          await accept(
            command({
              ...move,
              action: 'pair',
              items: [first.item.itemId, second.item.itemId],
              nameOp: null,
              feelingOp: null,
            }),
          )
          const choice = command(place(owner, mealId))
          const note = memo(mealId, 'Fixture pair memo')
          await accept(choice)
          await accept(note)
          const [removed, remaining] = removeWrittenFirst
            ? [second, first]
            : [first, second]
          await accept(removal(removed))
          await assertPurged(removeWrittenFirst ? secondSave : firstSave)
          assert.deepEqual(
            await db.query(
              'select item_id from memberships where account_id=$1 and meal_id=$2',
              [owner, mealId],
            ),
            [{ item_id: remaining.item.itemId }],
          )
          assert.deepEqual(
            await db.query(
              'select decision_id from place_decisions where account_id=$1 and meal_id=$2',
              [owner, mealId],
            ),
            [{ decision_id: choice.op }],
          )
          const readNote = `select op, kind, convert_from(body, 'UTF8') as body, digest
            from record_changes where account_id=$1 and op=$2`
          assert.deepEqual(await db.query(readNote, [owner, note.op]), [note])
          await accept(memo(mealId, null))
          assert.deepEqual(await db.query(readNote, [owner, note.op]), [note])
          await accept(removal(remaining))
          await assertPurged(firstSave, secondSave, choice, note)
          assert.deepEqual(
            await db.query(
              'select decision_id from place_decisions where account_id=$1 and meal_id=$2',
              [owner, mealId],
            ),
            [],
          )
        },
      )
    }
  }

  await t.test(
    'a write that arrives after a move keeps the now empty source meal place until removal',
    async () => {
      const original = await seedMeal()
      const destination = await seedMeal()
      const { mealId } = original.membership
      const saved = writtenItem(owner, mealId, true)
      assert.ok(saved.pairedPlaceId)
      assert.equal(
        (await commit(removal(original))).results[0].result,
        'committed',
      )
      const move = command({
        ...arrangeMove(owner, saved.item.itemId, mealId),
        to: destination.membership.mealId,
      })
      assert.equal((await commit(move)).results[0].result, 'committed')
      const write = command(saved)
      const choice = command(
        place(owner, mealId, saved.pairedPlaceId, saved.saveId),
      )
      const reply = await commit(write, choice)
      assert.deepEqual(
        reply.results.map(({ result }) => result),
        ['committed', 'committed'],
      )
      assert.deepEqual(await commit(write, choice), reply)
      const decision =
        'select decision_id, meal_id from place_decisions where account_id=$1 and decision_id=$2'
      assert.deepEqual(await db.query(decision, [owner, choice.op]), [
        { decision_id: choice.op, meal_id: mealId },
      ])
      assert.equal(
        (await commit(removal(saved))).results[0].result,
        'committed',
      )
      await assertPurged(write, choice)
      assert.deepEqual(await db.query(decision, [owner, choice.op]), [])
    },
  )
}
