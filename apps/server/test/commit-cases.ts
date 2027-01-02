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
export function command<T extends { op: string; kind: string }>(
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

/** Builds an edit for an existing or not-yet-synced item. */
export function editItem(owner: string, itemId: string) {
  return {
    owner,
    itemId,
    kind: 'edit' as const,
    op: id(),
    changedAt: at,
    installId: crypto.randomUUID(),
    build: 479,
    offsetMin: 540,
    name: { value: 'だし巻き' },
  }
}

/** Builds a save, optionally paired with a manual decision. */
export function capture(owner: string, paired = false) {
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
export function place(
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
  const probeCalls: { photoId: string; reread?: boolean }[] = []
  let withoutPhotoChecksum: string | undefined
  const { a, b, app, owner, post, head } = await recordClient(wrapped, {
    photos: {
      ...store,
      inspect: async (target, reread, beforeReread) => {
        if (target.photoId === withoutPhotoChecksum && !reread) {
          beforeReread?.()
        }
        probeCalls.push({ photoId: target.photoId, reread })
        return store.inspect(target)
      },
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

  await t.test(
    'new photo records are rejected before any stream entry is saved',
    async () => {
      const saved = capture(owner)
      const { op, item, membership, location } = saved
      const photo = {
        ...saved.photo,
        saveId: op,
        at: null,
        offsetMin: null,
        clockSource: 'unknown',
        mediaType: 'image/png',
      }
      const source = { installId: item.installId, localId: null }
      const photoLocation = {
        state: 'unavailable',
        position: null,
        region: null,
        resolvedAt: null,
      }
      const pick = {
        owner,
        op,
        kind: 'pick',
        changedAt: at,
        item: { ...item, method: 'library', clockSource: 'opened' },
        name: null,
        photo,
        source,
        pairedPlaceId: null,
        location: { ...location, ...photoLocation },
        membership: { ...membership, countsAsLatest: true },
      }
      const attachOp = id()
      const attach = {
        owner,
        op: attachOp,
        kind: 'attach',
        changedAt: at,
        itemId: item.itemId,
        photo: { ...photo, photoId: id(), saveId: attachOp },
        source,
        photoLocation,
      }
      const before = await head()
      for (const body of [pick, attach]) {
        const problem = await expectProblem(
          await commit(command(body)),
          'content_mismatch',
        )
        assert.equal('op' in problem && problem.op, body.op)
      }
      assert.deepEqual(await head(), before)
    },
  )

  await t.test(
    'build 963 still needs a verified original before its first commit',
    async () => {
      const missing = capture(owner)
      const operations = [command(missing)]
      const response = await result(
        await send(app, 'POST', routes['records-commit'].path, {
          bearer: a.session.accessToken,
          build: 963,
          body: { owner, epoch, operations },
        }),
      )
      const normal = await result(await commit(...operations))
      assert.deepEqual(response, normal)
      assert.deepEqual(response.results, [
        {
          op: missing.op,
          entry: null,
          result: 'needPhoto',
          photoId: missing.photo.photoId,
        },
      ])
    },
  )

  await t.test(
    'edits are stored exactly and retries do not advance the stream',
    async () => {
      const saved = capture(owner)
      const edit = editItem(owner, saved.item.itemId)
      const newer = {
        ...edit,
        changedAt: '2026-12-26T00:00:00.000Z',
        feeling: { value: 'like', answeredAt: at, surface: 'futureQuestion' },
      }
      const wire = command(newer, JSON.stringify(newer, null, 1))
      await expectProblem(await commit(wire), 'record_not_found')
      await upload(saved)
      const savedReply = await result(await commit(command(saved)))
      await expectProblem(
        await post(
          routes['records-commit'].path,
          { owner, epoch, operations: [wire] },
          b,
        ),
        'owner_mismatch',
      )
      const otherOwner = b.account.id
      const other = command({ ...newer, owner: otherOwner })
      await expectProblem(
        await post(
          routes['records-commit'].path,
          { owner: otherOwner, epoch, operations: [other] },
          b,
        ),
        'record_not_found',
      )

      dropReceipt = true
      await expectProblem(await commit(wire), 'unavailable')
      const retry = await result(await commit(wire))
      assert.equal(retry.high, savedReply.high + 1)
      assert.deepEqual(retry.results[0], {
        op: wire.op,
        result: 'committed',
        photoId: null,
        entry: { ...wire, seq: retry.high },
      })
      const conflict = await expectProblem(
        await commit(command({ ...newer, name: { value: '別の名前' } })),
        'request_mismatch',
      )
      assert.equal('op' in conflict && conflict.op, wire.op)

      const older = { ...edit, op: id(), name: { value: null } }
      const base = { ...edit, op: id(), memo: { value: '' } }
      const remaining =
        recordLimits.operationBytes - Buffer.byteLength(JSON.stringify(base))
      const memo =
        '🍵'.repeat(Math.floor(remaining / 4)) + 'x'.repeat(remaining % 4)
      const boundary = command({ ...base, memo: { value: memo } })
      assert.equal(Buffer.byteLength(boundary.body), 65_536)
      const oversized = command({ ...base, memo: { value: `${memo}x` } })
      await expectProblem(await commit(oversized), 'payload_too_large')
      const edits = [command(older), boundary]
      const run = async (op: ReturnType<typeof command>) =>
        (await result(await commit(op))).results[0].entry
      const accepted = concurrent
        ? await Promise.all(edits.map(run))
        : [await run(edits[0]), await run(edits[1])]
      assert.deepEqual(
        accepted.map((entry) => entry?.seq ?? 0).sort((a, b) => a - b),
        [retry.high + 1, retry.high + 2],
      )
      const high = (await head()).high
      const page = await post(routes['records-changes'].path, {
        owner,
        epoch,
        after: savedReply.high,
        anchor: saved.op,
        through: high,
      })
      assert.equal(page.status, 200)
      const changes = routes['records-changes'].response.parse(
        await page.json(),
      )
      assert.deepEqual(
        changes.entries
          .map(({ seq: _seq, ...entry }) => entry)
          .sort((a, b) => a.op.localeCompare(b.op)),
        [wire, ...edits].sort((a, b) => a.op.localeCompare(b.op)),
      )
      const indexes = await db.query(
        "select item_id, meal_id, save_id, photo_id from record_changes where account_id=$1 and kind='edit'",
        [owner],
      )
      assert.deepEqual(
        indexes,
        Array.from({ length: 3 }, () => ({
          item_id: edit.itemId,
          meal_id: null,
          save_id: null,
          photo_id: null,
        })),
      )
    },
  )

  await t.test('removal wins both before and after an edit', async () => {
    for (const removeFirst of [true, false]) {
      const saved = capture(owner)
      await upload(saved)
      await result(await commit(command(saved)))
      const edit = command(editItem(owner, saved.item.itemId))
      const remove = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: saved.item.itemId,
        removedAt: at,
        photoId: saved.photo.photoId,
      })
      const accepted = removeFirst
        ? null
        : (await result(await commit(edit))).results[0].entry
      if (!removeFirst) assert.ok(accepted)
      const removed = await result(await commit(remove))
      const retry = await result(await commit(edit))
      assert.equal(retry.high, removed.high)
      assert.equal(retry.results[0].result, 'removed')
      assert.deepEqual(retry.results[0].entry, removed.results[0].entry)
      assert.deepEqual(
        await db.query(
          'select kind, body, digest from record_changes where account_id=$1 and op=$2',
          [owner, edit.op],
        ),
        removeFirst ? [] : [{ kind: 'purged', body: null, digest: null }],
      )
    }
  })

  await t.test(
    'the original competing choice and its viewed copy work in either order',
    async () => {
      for (const placeFirst of [true, false]) {
        const first = capture(owner)
        await upload(first)
        await result(await commit(command(first)))

        const later = capture(owner, true)
        later.item.itemId =
          later.link.itemId =
          later.membership.itemId =
          later.location.itemId =
            first.item.itemId
        later.photo.photoId = later.link.photoId = first.photo.photoId
        later.membership.mealId = first.membership.mealId
        const selected = place(
          owner,
          later.membership.mealId,
          later.pairedPlaceId ?? undefined,
          later.saveId,
        )
        const wire = command(selected)
        const superseded = await result(await commit(command(later), wire))
        assert.deepEqual(
          superseded.results.map(({ result }) => result),
          ['alreadySaved', 'alreadySaved'],
        )

        for (const different of [
          { sha256: '0'.repeat(64) },
          { byteCount: later.photo.byteCount + 1 },
          { mediaType: 'image/jpeg' },
        ]) {
          const mismatch = await expectProblem(
            await commit(
              command({ ...later, photo: { ...later.photo, ...different } }),
              wire,
            ),
            'content_mismatch',
          )
          assert.equal('op' in mismatch && mismatch.op, later.op)
        }

        const next = capture(owner)
        const viewed = {
          ...next,
          shownDecision: selected.decision,
          membership: {
            ...next.membership,
            mealId: later.membership.mealId,
            choice: 'kept',
            shownDecisionId: selected.op,
          },
        }
        await upload(next)
        const order = placeFirst
          ? [wire, command(viewed)]
          : [command(viewed), wire]
        assert.equal(
          (await result(await commit(order[0]))).results[0].result,
          'committed',
        )
        if (!placeFirst) {
          const different = command({
            ...selected,
            decision: { ...selected.decision, kind: 'none' },
          })
          await expectProblem(await commit(different), 'content_mismatch')
        }
        const reply = await result(await commit(order[1]))
        assert.equal(reply.results[0].result, 'committed')
        const [recorded] = await db.query<{ save_id: string; seq: string }>(
          'select save_id, seq from place_decisions where account_id=$1 and decision_id=$2',
          [owner, selected.op],
        )
        assert.equal(recorded.save_id, later.saveId)
        assert.ok(recorded.seq)
      }
    },
  )
  await t.test(
    'unknown zone names are kept and year zero is rejected as content',
    async () => {
      const value = capture(owner)
      value.item.zone = value.photo.zone = 'Future/Unlisted_Zone'
      await upload(value)
      const invalid = command({
        ...value,
        membership: { ...value.membership, dayKey: '0000-01-01' },
      })
      await expectProblem(await commit(invalid), 'content_mismatch')
      await expectProblem(
        await commit(
          command({ ...value, item: { ...value.item, zone: 'Invalid Zone' } }),
        ),
        'content_mismatch',
      )
      assert.equal(
        (await result(await commit(command(value)))).results[0].result,
        'committed',
      )
    },
  )
  await t.test(
    'digests, reservation identity and expiry cannot publish invalid records',
    async () => {
      const value = capture(owner)
      const wire = command(value)
      await upload(value)
      await expectProblem(
        await commit({ ...wire, digest: '0'.repeat(64) }),
        'content_mismatch',
      )
      await expectProblem(
        await commit(
          command({
            ...value,
            photo: { ...value.photo, mediaType: 'image/jpeg' },
          }),
        ),
        'content_mismatch',
      )
      const other = id()
      await expectProblem(
        await commit(
          command({
            ...value,
            op: other,
            saveId: other,
            item: { ...value.item, saveId: other },
            membership: { ...value.membership, op: other, saveId: other },
            link: { ...value.link, saveId: other },
            location: { ...value.location, op: other, saveId: other },
          }),
        ),
        'busy',
      )
      await db.query(
        "update photo_objects set expires_at='2000-01-01' where account_id=$1 and photo_id=$2",
        [owner, value.photo.photoId],
      )
      assert.equal(
        (await result(await commit(wire))).results[0].result,
        'needPhoto',
      )
      const [object] = await db.query<{ state: string }>(
        'select state from photo_objects where account_id=$1 and photo_id=$2',
        [owner, value.photo.photoId],
      )
      assert.equal(object.state, 'reserved')
    },
  )
  await t.test(
    'removing one item preserves its meal choice and shared original while purging its body',
    async () => {
      const first = capture(owner, true)
      const other = capture(owner)
      other.membership.mealId = first.membership.mealId
      await upload(first)
      await upload(other)
      const choice = command(
        place(
          owner,
          first.membership.mealId,
          first.pairedPlaceId ?? undefined,
          first.saveId,
        ),
      )
      const original = command(first)
      await result(await commit(original, choice))
      await result(await commit(command(other)))
      // Sharing one original across items is represented by two links in the restored data.
      await db.query(
        'update item_photos set photo_id=$3 where account_id=$1 and item_id=$2',
        [owner, other.item.itemId, first.photo.photoId],
      )
      const removal = command({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        itemId: first.item.itemId,
        removedAt: at,
        photoId: first.photo.photoId,
      })
      await result(await commit(removal))
      const [purged] = await db.query<{
        kind: string
        body: Buffer | null
        digest: string | null
      }>(
        'select kind, body, digest from record_changes where account_id=$1 and op=$2',
        [owner, original.op],
      )
      assert.deepEqual(purged, { kind: 'purged', body: null, digest: null })
      const [kept] = await db.query<{ decision_id: string }>(
        'select decision_id from current_meal_places where account_id=$1 and meal_id=$2',
        [owner, first.membership.mealId],
      )
      assert.equal(kept.decision_id, choice.op)
      assert.equal(
        (
          await post(routes['photos-read'].path, {
            owner,
            epoch,
            photoId: first.photo.photoId,
          })
        ).status,
        200,
      )
    },
  )
  await t.test(
    'the server requires a pair for new work and allows later lone retries',
    async () => {
      const value = capture(owner, true)
      await upload(value)
      const save = command(value)
      const choice = command(
        place(
          owner,
          value.membership.mealId,
          value.pairedPlaceId ?? undefined,
          value.saveId,
        ),
      )
      const missingPair = await expectProblem(
        await commit(save),
        'content_mismatch',
      )
      assert.equal('op' in missingPair && missingPair.op, save.op)
      const accepted = await result(await commit(save, choice))
      assert.deepEqual((await result(await commit(save))).results, [
        accepted.results[0],
      ])
      const late = id()
      const position = command({
        owner,
        op: late,
        kind: 'locate',
        changedAt: at,
        itemId: value.item.itemId,
        saveId: value.saveId,
        pairedPlaceId: null,
        location: {
          ...value.location,
          op: late,
          state: 'denied',
          resolvedAt: at,
        },
      })
      await result(await commit(position))
      const duplicate = id()
      const decoded = JSON.parse(position.body)
      const again = command({
        ...decoded,
        op: duplicate,
        location: { ...decoded.location, op: duplicate },
      })
      const failed = await expectProblem(
        await commit(again),
        'content_mismatch',
      )
      assert.equal('op' in failed && failed.op, duplicate)
    },
  )

  const initialHigh = (await head()).high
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
      assert.equal(needed.high, initialHigh)
      await upload(saved)
      const corruptedKey = `photos/${owner}/${saved.photo.photoId}`
      store.objects.set(corruptedKey, Buffer.from([9, 8, 7]))
      const mismatch = await expectProblem(
        await commit(save, manual),
        'content_mismatch',
      )
      assert.equal('op' in mismatch && mismatch.op, saved.op)
      assert.equal((await head()).high, initialHigh)
      store.objects.set(corruptedKey, bytes)
      dropReceipt = true
      await expectProblem(await commit(manual, save), 'unavailable')
      const received = await result(await commit(manual, save))
      assert.deepEqual(
        received.results.map((entry) => [entry.result, entry.entry?.seq]),
        [
          ['committed', initialHigh + 2],
          ['committed', initialHigh + 1],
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
      assert.equal(duplicate.high, initialHigh + 2)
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
      assert.deepEqual(
        await db.query('select 1 from shops where account_id=$1 and name=$2', [
          owner,
          '架空の店',
        ]),
        [],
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
  await t.test(
    'photo read refuses different bytes of the same length',
    async () => {
      const value = capture(owner)
      await upload(value)
      assert.equal(
        (await result(await commit(command(value)))).results[0].result,
        'committed',
      )
      store.objects.set(
        `photos/${owner}/${value.photo.photoId}`,
        Buffer.alloc(bytes.length),
      )
      await expectProblem(
        await post(routes['photos-read'].path, {
          owner,
          epoch,
          photoId: value.photo.photoId,
        }),
        'photo_corrupt',
      )
    },
  )
  await t.test(
    'prepare only certifies a linked live original after a full reread',
    async () => {
      const value = capture(owner)
      await upload(value)
      /** Probes the same capture without relying on a commit receipt. */
      async function prepare() {
        const response = await post(routes['photos-prepare'].path, {
          owner,
          epoch,
          itemId: value.item.itemId,
          saveId: value.saveId,
          photoId: value.photo.photoId,
          sha256,
          mediaType: value.photo.mediaType,
          byteCount: value.photo.byteCount,
        })
        assert.equal(response.status, 200)
        return response.json()
      }
      const reserved = await prepare()
      assert.equal(reserved.state, 'ready')
      assert.notEqual(reserved.verifiedLive, true)
      assert.equal(
        (await result(await commit(command(value)))).results[0].result,
        'committed',
      )
      probeCalls.length = 0
      const live = await prepare()
      assert.equal(live.state, 'ready')
      assert.equal(live.verifiedLive, true)
      assert.deepEqual(probeCalls, [
        { photoId: value.photo.photoId, reread: true },
      ])
    },
  )
  await t.test(
    'prepare reads a corrupt linked object without metadata only once',
    async () => {
      const value = capture(owner)
      const { photoId, byteCount, mediaType } = value.photo
      await upload(value)
      assert.equal(
        (await result(await commit(command(value)))).results[0].result,
        'committed',
      )
      await db.query(
        "update photo_objects set state='missing' where account_id=$1 and photo_id=$2",
        [owner, photoId],
      )
      store.objects.set(
        `photos/${owner}/${photoId}`,
        Buffer.alloc(bytes.length),
      )
      withoutPhotoChecksum = photoId
      probeCalls.length = 0
      await expectProblem(
        await post(routes['photos-prepare'].path, {
          owner,
          epoch,
          itemId: value.item.itemId,
          saveId: value.saveId,
          photoId,
          sha256,
          mediaType,
          byteCount,
        }),
        'busy',
      )
      assert.deepEqual(
        probeCalls.map((probe) => probe.photoId),
        [photoId],
      )
    },
  )

  await t.test(
    'decline is accepted with null only and changes returns the same edit',
    async () => {
      const saved = capture(owner)
      await upload(saved)
      const { high: after } = await result(await commit(command(saved)))
      const edit = {
        ...editItem(owner, saved.item.itemId),
        memo: { value: 'fixture memo' },
      }
      const feeling = {
        value: null,
        declined: true,
        answeredAt: at,
        surface: 'card',
      }
      for (const invalid of [
        { ...feeling, value: 'like' },
        { ...feeling, declined: false },
        { ...feeling, declined: null },
      ]) {
        const operation = command({ ...edit, feeling: invalid })
        const rejected = await expectProblem(
          await commit(operation),
          'content_mismatch',
        )
        assert.equal('op' in rejected && rejected.op, operation.op)
      }
      const operation = command({ ...edit, feeling })
      const receipt = await result(await commit(operation))
      assert.equal(receipt.high, after + 1)
      assert.deepEqual(receipt.results[0].entry, {
        ...operation,
        seq: receipt.high,
      })
      const response = await send(app, 'POST', routes['records-changes'].path, {
        build: 861,
        bearer: a.session.accessToken,
        body: { owner, epoch, after, anchor: saved.op, through: receipt.high },
      })
      assert.equal(response.status, 200)
      assert.deepEqual(
        routes['records-changes'].response.parse(await response.json()).entries,
        [receipt.results[0].entry],
      )
    },
  )
}
