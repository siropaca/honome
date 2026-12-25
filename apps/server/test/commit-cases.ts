import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import type { TestContext } from 'node:test'
import { headers, recordLimits, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import type { Db } from '../src/deps.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

const at = '2026-12-25T00:00:00.000Z'
const bytes = Buffer.from([10, 20, 30])
const sha256 = createHash('sha256').update(bytes).digest('hex')

/** Wraps an operation using the exact original JSON and its checksum. */
function command<T extends { op: string; kind: string }>(
  value: T,
  body = JSON.stringify(value),
) {
  return {
    op: value.op,
    kind: value.kind,
    body,
    digest: createHash('sha256').update(body).digest('hex'),
  }
}

/** Builds a save, optionally paired with a manual decision. */
function capture(owner: string, paired = false) {
  const saveId = id()
  const itemId = id()
  const mealId = id()
  const photoId = id()
  const pairedPlaceId = paired ? id() : null
  const capture = {
    at,
    offsetMin: 540,
    zone: 'Asia/Tokyo',
    clockSource: 'capture',
    wallTime: null,
  }
  return {
    owner,
    op: saveId,
    kind: 'save',
    changedAt: at,
    saveId,
    pairedPlaceId,
    item: {
      ...capture,
      itemId,
      saveId,
      savedAt: at,
      method: 'camera',
      platform: 'ios',
      appVersion: '1',
      build: 478,
      installId: crypto.randomUUID(),
    },
    photo: {
      ...capture,
      photoId,
      sha256,
      byteCount: bytes.length,
      mediaType: 'image/heic',
      pixelW: 1,
      pixelH: 1,
      orientation: 1,
    },
    link: { itemId, photoId, saveId, ordinal: 0 },
    membership: {
      itemId,
      op: saveId,
      mealId,
      saveId,
      action: 'new',
      basis: 'automatic',
      rule: 1,
      dayKey: '2026-12-25',
      shownDecisionId: null,
      choice: 'automatic',
      decidedAt: at,
    },
    location: {
      itemId,
      op: saveId,
      saveId,
      state: 'pending',
      position: null,
      region: null,
      resolvedAt: null,
    },
    shownDecision: null,
    shownShop: null,
  }
}

/** Builds a manual place choice with or without its parent already present. */
function place(
  owner: string,
  mealId: string,
  op = id(),
  saveId: string | null = null,
  previousId: string | null = null,
  depth = 1,
) {
  return {
    owner,
    op,
    kind: 'place',
    changedAt: at,
    saveId,
    decision: {
      decisionId: op,
      mealId,
      saveId,
      kind: 'home',
      shopId: null,
      region: null,
      origin: 'user',
      surface: saveId ? 'preview' : 'sheet',
      selectedAt: at,
      previousId,
      depth,
    },
    shop: null,
  }
}

/** Runs operation tests at the HTTP boundary on both databases. */
export async function commitCases(t: TestContext, db: Db, concurrent = false) {
  const store = memoryPhotoStore()
  let inFlight:
    | {
        entered: PromiseWithResolvers<void>
        release: PromiseWithResolvers<void>
      }
    | undefined
  let queries = 0
  let dropReceipt = false
  const wrapped: Db = {
    query: (statement, parameters) => {
      queries++
      return db.query(statement, parameters)
    },
    transaction: async (work) => {
      let wrote = false
      const value = await db.transaction((sql) =>
        work({
          query: (statement, parameters) => {
            queries++
            if (statement.startsWith('update sync_heads')) wrote = true
            return sql.query(statement, parameters)
          },
        }),
      )
      if (wrote && dropReceipt) {
        dropReceipt = false
        throw Object.assign(new Error('lost response'), { code: 'ECONNRESET' })
      }
      return value
    },
  }
  const { a, b, app, owner, post, head } = await recordClient(wrapped, {
    photos: {
      ...store,
      put: async (...args) => {
        if (inFlight) {
          inFlight.entered.resolve()
          await inFlight.release.promise
        }
        return store.put(...args)
      },
    },
  })
  const { epoch } = await head()
  /** Sends one commit envelope against the current generation. */
  function commit(...operations: ReturnType<typeof command>[]) {
    return post(routes['records-commit'].path, { owner, epoch, operations })
  }
  /** Parses a successful commit response. */
  async function result(res: Response) {
    assert.equal(res.status, 200, await res.clone().text())
    return routes['records-commit'].response.parse(await res.json())
  }
  /** Reserves and uploads an exact original. */
  async function upload(value: ReturnType<typeof capture>) {
    const { itemId } = value.item
    const { photoId, mediaType, byteCount } = value.photo
    const { saveId } = value
    const res = await post(routes['photos-prepare'].path, {
      owner,
      epoch,
      itemId,
      photoId,
      saveId,
      sha256,
      mediaType,
      byteCount,
    })
    assert.equal(res.status, 200, await res.clone().text())
    assert.equal(
      (
        await send(app, 'PUT', routes['photos-content'].path, {
          bearer: a.session.accessToken,
          raw: bytes,
          extraHeaders: {
            [headers.owner]: owner,
            [headers.epoch]: epoch,
            [headers.photoId]: photoId,
            [headers.saveId]: saveId,
            'Content-Length': String(byteCount),
            'Content-Type': mediaType,
          },
        })
      ).status,
      201,
    )
  }

  const saved = capture(owner, true)
  const manual = command(
    place(
      owner,
      saved.membership.mealId,
      saved.pairedPlaceId ?? undefined,
      saved.saveId,
    ),
  )
  await t.test(
    'pair is atomic, exact receipts survive a lost reply and capture IDs are immutable',
    async () => {
      const save = command(saved)
      const needed = await result(await commit(manual, save))
      assert.deepEqual(
        needed.results.map((entry) => entry.result),
        ['needPhoto', 'needPhoto'],
      )
      assert.equal(needed.high, 0)
      await upload(saved)
      const corruptedKey = `photos/${owner}/${saved.photo.photoId}`
      store.objects.set(corruptedKey, Buffer.from([9, 8, 7]))
      const mismatch = await expectProblem(
        await commit(save, manual),
        'content_mismatch',
      )
      assert.equal('op' in mismatch && mismatch.op, saved.op)
      assert.equal((await head()).high, 0)
      store.objects.set(corruptedKey, bytes)
      dropReceipt = true
      await expectProblem(await commit(manual, save), 'unavailable')
      const received = await result(await commit(manual, save))
      assert.deepEqual(
        received.results.map((entry) => [entry.result, entry.entry?.seq]),
        [
          ['committed', 2],
          ['committed', 1],
        ],
      )
      assert.equal(received.results[1].entry?.body, save.body)
      await expectProblem(
        await commit(
          command({ ...saved, changedAt: '2026-12-24T00:00:00.000Z' }),
          manual,
        ),
        'request_mismatch',
      )
      const other = capture(owner, true)
      other.item.itemId = saved.item.itemId
      other.membership.itemId = saved.item.itemId
      other.location.itemId = saved.item.itemId
      other.link.itemId = saved.item.itemId
      other.photo.photoId = saved.photo.photoId
      other.link.photoId = saved.photo.photoId
      const otherPlace = command(
        place(
          owner,
          other.membership.mealId,
          other.pairedPlaceId ?? undefined,
          other.saveId,
        ),
      )
      const duplicate = await result(await commit(command(other), otherPlace))
      assert.deepEqual(
        duplicate.results.map((entry) => entry.result),
        ['alreadySaved', 'alreadySaved'],
      )
      assert.equal(duplicate.high, 2)
      const read = await post(routes['photos-read'].path, {
        owner,
        epoch,
        photoId: saved.photo.photoId,
      })
      assert.equal(read.status, 200)
      assert.equal(read.headers.get('Cache-Control'), 'no-store')
      assert.deepEqual(Buffer.from(await read.arrayBuffer()), bytes)
      await expectProblem(
        await post(
          routes['photos-read'].path,
          { owner: b.account.id, epoch, photoId: saved.photo.photoId },
          b,
        ),
        'record_not_found',
      )
    },
  )
  await t.test(
    'a late parent can rerank decisions and a standalone place retains its save ID',
    async () => {
      const meal = saved.membership.mealId
      const parent = place(owner, meal)
      const child = place(owner, meal, id(), id(), parent.op, 2)
      assert.equal(
        (await result(await commit(command(child)))).results[0].result,
        'committed',
      )
      assert.equal(
        (await result(await commit(command(parent)))).results[0].result,
        'committed',
      )
      assert.equal(
        (
          await db.query<{ decision_id: string }>(
            'select decision_id from current_meal_places where account_id=$1 and meal_id=$2',
            [owner, meal],
          )
        )[0].decision_id,
        child.op,
      )
      const foreignParent = place(owner, meal)
      const inconsistent = place(owner, meal, id(), null, foreignParent.op, 5)
      await result(await commit(command(inconsistent)))
      await result(await commit(command(foreignParent)))
      assert.equal(
        (
          await db.query<{ decision_id: string }>(
            'select decision_id from current_meal_places where account_id=$1 and meal_id=$2',
            [owner, meal],
          )
        )[0].decision_id,
        child.op,
      )
    },
  )
  await t.test(
    'missing originals are advertised at the same high and accept the same save again',
    async () => {
      const key = `photos/${owner}/${saved.photo.photoId}`
      store.objects.delete(key)
      const before = await head()
      await expectProblem(
        await post(routes['photos-read'].path, {
          owner,
          epoch,
          photoId: saved.photo.photoId,
        }),
        'photo_missing',
      )
      const missing = await head()
      assert.equal(missing.high, before.high)
      assert.deepEqual(missing.needPhotoIds, [saved.photo.photoId])
      await upload(saved)
      const repaired = await result(await commit(command(saved)))
      assert.equal(repaired.results[0].result, 'committed')
      assert.equal(repaired.high, before.high)
      assert.deepEqual((await head()).needPhotoIds, [])
      assert.deepEqual(store.objects.get(key), bytes)
    },
  )
  await t.test(
    'shop copies fill missing coordinates without overwriting a registration',
    async () => {
      const location = {
        lat: 0,
        lon: 0,
        accuracyM: 6,
        measuredAt: at,
        source: 'device',
        reduced: false,
      }
      /** Chooses a new decision ID for each copy of the same shop. */
      const make = (shop: object) => {
        const choice = place(owner, saved.membership.mealId)
        return command({
          ...choice,
          decision: { ...choice.decision, kind: 'shop', shopId },
          shop,
        })
      }
      const shopId = id()
      const initial = {
        shopId,
        name: '架空の店',
        createdAt: at,
        createdOp: id(),
        saveId: id(),
        position: null,
      }
      await result(await commit(make(initial)))
      await result(await commit(make({ ...initial, position: location })))
      await result(
        await commit(make({ ...initial, position: { ...location, lat: 1 } })),
      )
      await result(await commit(make(initial)))
      await expectProblem(
        await commit(make({ ...initial, name: '別の名前' })),
        'content_mismatch',
      )
      const [shop] = await db.query<{ lat: number; name: string }>(
        'select (position).lat as lat, name from shops where account_id=$1 and shop_id=$2',
        [owner, shopId],
      )
      assert.deepEqual(shop, { lat: 0, name: initial.name })
    },
  )
  await t.test(
    'removal purges the body, preserves the anchor and preempts later saves',
    async () => {
      const remove = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: saved.item.itemId,
        removedAt: at,
        photoId: saved.photo.photoId,
      })
      assert.equal(
        (await result(await commit(remove))).results[0].result,
        'committed',
      )
      await expectProblem(
        await post(routes['photos-read'].path, {
          owner,
          epoch,
          photoId: saved.photo.photoId,
        }),
        'record_not_found',
      )
      const retry = await result(await commit(command(saved), manual))
      assert.equal(retry.results[0].result, 'removed')
      assert.equal(retry.results[0].entry?.op, remove.op)
      assert.equal(retry.results[1].result, 'purged')
      assert.equal(retry.results[1].entry?.op, manual.op)
      assert.equal(retry.results[1].entry?.body, null)
      assert.equal(retry.results[1].entry?.digest, null)
      const purged = await result(await commit(manual))
      assert.deepEqual(purged.results[0], retry.results[1])
      const foreign = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: id(),
        removedAt: at,
        photoId: null,
      })
      const acknowledged = await result(await commit(foreign))
      assert.equal(acknowledged.results[0].result, 'committed')
      assert.equal(
        (await result(await commit(foreign))).results[0].entry?.seq,
        acknowledged.high,
      )
    },
  )
  await t.test(
    'a paired place can apply after an earlier removal if another item remains',
    async () => {
      const live = capture(owner)
      await upload(live)
      assert.equal(
        (await result(await commit(command(live)))).results[0].result,
        'committed',
      )
      const delayed = capture(owner, true)
      delayed.membership.mealId = live.membership.mealId
      const removal = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: delayed.item.itemId,
        removedAt: at,
        photoId: delayed.photo.photoId,
      })
      assert.equal(
        (await result(await commit(removal))).results[0].result,
        'committed',
      )
      const paired = command(
        place(
          owner,
          live.membership.mealId,
          delayed.pairedPlaceId ?? undefined,
          delayed.saveId,
        ),
      )
      const reply = await result(await commit(command(delayed), paired))
      assert.deepEqual(
        reply.results.map(({ result }) => result),
        ['removed', 'committed'],
      )
      assert.equal(reply.results[0].entry?.op, removal.op)
      assert.equal(reply.results[1].entry?.op, paired.op)
      const empty = await result(
        await commit(command(place(owner, id(), id(), delayed.saveId))),
      )
      assert.equal(empty.results[0].result, 'emptyMeal')
      assert.equal(empty.high, reply.high)
    },
  )
  await t.test(
    'a late location and its place share a transaction',
    async () => {
      const save = capture(owner)
      await upload(save)
      const committed = await result(await commit(command(save)))
      const op = id()
      const pairedPlaceId = id()
      const locate = command({
        owner,
        op,
        kind: 'locate',
        changedAt: at,
        itemId: save.item.itemId,
        saveId: save.saveId,
        pairedPlaceId,
        location: { ...save.location, op, state: 'denied', resolvedAt: at },
      })
      const invalid = command(place(owner, id(), pairedPlaceId, save.saveId))
      const failure = await expectProblem(
        await commit(locate, invalid),
        'content_mismatch',
      )
      assert.equal('op' in failure && failure.op, op)
      assert.equal((await head()).high, committed.high)
      const correct = command(
        place(owner, save.membership.mealId, pairedPlaceId, save.saveId),
      )
      const response = await result(await commit(locate, correct))
      assert.deepEqual(
        response.results.map(({ entry }) => entry?.seq),
        [committed.high + 1, committed.high + 2],
      )
      assert.deepEqual(
        (await result(await commit(locate, correct))).results,
        response.results,
      )
    },
  )
  await t.test(
    'removal during the transfer rejects the reply and prevents publication',
    async () => {
      const save = capture(owner)
      const { itemId } = save.item
      const { photoId, byteCount, mediaType } = save.photo
      const { saveId } = save
      const reservation = {
        owner,
        epoch,
        itemId,
        photoId,
        saveId,
        sha256,
        byteCount,
        mediaType,
      }
      assert.equal(
        (await post(routes['photos-prepare'].path, reservation)).status,
        200,
      )
      const waiting = {
        entered: Promise.withResolvers<void>(),
        release: Promise.withResolvers<void>(),
      }
      inFlight = waiting
      const transfer = send(app, 'PUT', routes['photos-content'].path, {
        raw: bytes,
        bearer: a.session.accessToken,
        extraHeaders: {
          [headers.owner]: owner,
          [headers.epoch]: epoch,
          [headers.photoId]: photoId,
          [headers.saveId]: saveId,
          'Content-Length': String(byteCount),
          'Content-Type': mediaType,
        },
      })
      await Promise.race([
        waiting.entered.promise,
        transfer.then(() => assert.fail('PUT did not reach storage')),
      ])
      try {
        const removal = command({
          owner,
          op: id(),
          kind: 'remove',
          changedAt: at,
          itemId,
          removedAt: at,
          photoId,
        })
        await result(await commit(removal))
      } finally {
        waiting.release.resolve()
        inFlight = undefined
      }
      await expectProblem(await transfer, 'retired')
      assert.equal(
        (await result(await commit(command(save)))).results[0].result,
        'removed',
      )
      await expectProblem(
        await post(routes['photos-read'].path, { owner, epoch, photoId }),
        'record_not_found',
      )
    },
  )
  await t.test(
    'size bounds and query count stay independent of the account history',
    async () => {
      const remove = {
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: id(),
        removedAt: at,
        photoId: null,
      }
      const base = JSON.stringify({ ...remove, extension: '' })
      const body = base.replace(
        '""',
        `"${'x'.repeat(recordLimits.operationBytes - Buffer.byteLength(base))}"`,
      )
      assert.equal(
        (await result(await commit(command(remove, body)))).results[0].entry
          ?.body,
        body,
      )
      await expectProblem(
        await commit(command(remove, `${body} `)),
        'payload_too_large',
      )
      const fresh = () => command({ ...remove, op: id(), itemId: id() })
      queries = 0
      const first = await result(await commit(fresh()))
      const total = queries
      const requests = Array.from({ length: 12 }, fresh)
      const run = async (op: ReturnType<typeof command>) =>
        (await result(await commit(op))).results[0].entry?.seq
      const seqs = concurrent ? await Promise.all(requests.map(run)) : []
      if (!concurrent) for (const op of requests) seqs.push(await run(op))
      assert.deepEqual(
        seqs.sort((x, y) => Number(x) - Number(y)),
        requests.map((_, index) => first.high + index + 1),
      )
      queries = 0
      await result(await commit(fresh()))
      assert.equal(queries, total)
    },
  )
}
