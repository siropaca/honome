import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import type { TestContext } from 'node:test'
import { recordBodies, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import type { Db } from '../src/deps.ts'
import { command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem } from './support.ts'

/** Exercises the shared stage 8 examples against the real commit route. */
export async function pickedPhotoCases(t: TestContext, db: Db) {
  const examples: { name: string; response: unknown }[] = JSON.parse(
    await readFile(
      new URL(
        '../../../packages/api/examples/records-changes.json',
        import.meta.url,
      ),
      'utf8',
    ),
  )
  const { entries } = routes['records-changes'].response.parse(
    examples.find(
      ({ name }) =>
        name === 'picked photos, paired place, attachments and pair names',
    )?.response,
  )
  const { owner, head, post } = await recordClient(db, {
    photos: memoryPhotoStore(),
  })
  const { epoch } = await head()
  const picks = entries
    .filter(({ kind }) => kind === 'pick')
    .map(({ body }) => ({
      ...recordBodies.pick.parse(JSON.parse(body ?? 'null')),
      owner,
    }))
  const [paired, converted, undated, , added] = picks
  const place = {
    ...recordBodies.place.parse(
      JSON.parse(entries.find(({ kind }) => kind === 'place')?.body ?? 'null'),
    ),
    owner,
  }
  /** Sends the exact operations and optionally defers the original bytes. */
  function commit(
    operations: ReturnType<typeof command>[],
    recordFirst = true,
  ) {
    return post(routes['records-commit'].path, {
      owner,
      epoch,
      operations,
      recordFirst,
    })
  }

  /** Checks successful commit responses against the shared contract. */
  async function accepted(response: Response) {
    assert.equal(response.status, 200, await response.clone().text())
    return routes['records-commit'].response.parse(await response.json())
  }

  await t.test(
    'rejects unpaired picks, places for other meals and foreign photo save IDs',
    async () => {
      for (const operations of [
        [command(paired)],
        [
          command(paired),
          command({ ...place, decision: { ...place.decision, mealId: id() } }),
        ],
        [
          command({
            ...converted,
            photo: { ...converted.photo, saveId: id() },
          }),
        ],
      ])
        await expectProblem(await commit(operations), 'content_mismatch')
      assert.equal((await head()).high, 0)
    },
  )

  await t.test(
    'commits and retries a paired pick with the original bytes and sequence',
    async () => {
      const wire = command(paired, JSON.stringify(paired, null, 1))
      const operations = [command(place), wire]
      const waiting = await accepted(await commit(operations, false))
      assert.equal(waiting.high, 0)
      assert.deepEqual(
        waiting.results.map(({ result, photoId }) => [result, photoId]),
        [
          ['needPhoto', paired.photo.photoId],
          ['needPhoto', paired.photo.photoId],
        ],
      )
      const attempts = await Promise.all([
        commit(operations),
        commit(operations),
      ])
      const [first, retry] = await Promise.all(attempts.map(accepted))
      assert.deepEqual(retry, first)
      assert.deepEqual(
        first.results.map(({ entry }) => [
          entry?.kind,
          entry?.seq,
          entry?.body,
        ]),
        [
          ['place', 2, operations[0].body],
          ['pick', 1, wire.body],
        ],
      )
      // Its original can follow alone, because the place may have been erased since then.
      for (const [recordFirst, result] of [
        [false, 'needPhoto'],
        [true, 'committed'],
      ] as const) {
        const alone = await accepted(await commit([wire], recordFirst))
        assert.deepEqual(
          alone.results.map((receipt) => receipt.result),
          [result],
        )
        assert.equal(alone.high, 2)
      }
      assert.deepEqual((await head()).pendingPhotoIds, [paired.photo.photoId])
    },
  )

  await t.test(
    'preserves null photo times, conversion metadata and the separate item clock',
    async () => {
      for (const picked of [converted, undated, added]) {
        const saved = await accepted(await commit([command(picked)]))
        assert.equal(saved.results[0].result, 'committed')
        const [row] = await db.query(
          `select i.method, i.at as item_at, p.at as photo_at, p.clock_source, p.wall_time,
          p.media_type, m.counts_as_latest, m.basis, s.install_id, s.local_id,
          s.original_sha256, s.original_type, o.state, c.save_id,
          l.save_id as link_save_id, o.save_id as object_save_id, l.ordinal::int
          from photos p join photo_objects o using(account_id,photo_id)
          join photo_sources s using(account_id,photo_id)
          join item_photos l using(account_id,photo_id)
          join items i on (i.account_id,i.item_id)=(l.account_id,l.item_id)
          join memberships m on (m.account_id,m.item_id)=(l.account_id,l.item_id)
          join record_changes c on (c.account_id,c.op)=(l.account_id,l.save_id)
          where p.account_id=$1 and p.photo_id=$2`,
          [owner, picked.photo.photoId],
        )
        assert.deepEqual(row, {
          method: 'library',
          item_at: new Date(picked.item.at),
          photo_at: picked.photo.at === null ? null : new Date(picked.photo.at),
          clock_source: picked.photo.clockSource,
          wall_time: picked.photo.wallTime,
          media_type: picked.photo.mediaType,
          counts_as_latest: picked.membership.countsAsLatest,
          basis: picked.membership.basis,
          install_id: picked.source.installId,
          local_id: picked.source.localId,
          original_sha256: picked.source.originalSha256 ?? null,
          original_type: picked.source.originalType ?? null,
          state: 'missing',
          save_id: picked.op,
          link_save_id: picked.op,
          object_save_id: picked.op,
          ordinal: 0,
        })
      }
      const page = await post(routes['records-changes'].path, {
        owner,
        epoch,
        after: 0,
        anchor: null,
        through: (await head()).high,
      })
      assert.equal(page.status, 200)
      const stream = routes['records-changes'].response.parse(await page.json())
      assert.equal(
        stream.entries.find(({ op }) => op === undated.op)?.body,
        command(undated).body,
      )
      assert.deepEqual(
        (await head()).pendingPhotoIds,
        [paired, converted, undated, added]
          .map(({ photo }) => photo.photoId)
          .sort(),
      )
    },
  )

  await t.test(
    'uses the photo operation ID for roll and purges the pick and its photo source on removal',
    async () => {
      const roll = {
        owner,
        op: id(),
        kind: 'roll',
        saveId: converted.op,
        photoId: converted.photo.photoId,
        installId: converted.source.installId,
        changedAt: converted.changedAt,
        finishedAt: converted.changedAt,
        state: 'written',
        localId: 'fixture-photo/1',
        cloudId: null,
      }
      assert.equal(
        (await accepted(await commit([command(roll)], false))).results[0]
          .result,
        'committed',
      )
      const removal = command({
        owner,
        op: id(),
        kind: 'remove',
        itemId: converted.item.itemId,
        photoId: converted.photo.photoId,
        changedAt: converted.changedAt,
        removedAt: converted.changedAt,
      })
      assert.equal(
        (await accepted(await commit([removal], false))).results[0].result,
        'committed',
      )
      assert.deepEqual(
        await db.query(
          'select kind, body, digest from record_changes where account_id=$1 and op=$2',
          [owner, converted.op],
        ),
        [{ kind: 'purged', body: null, digest: null }],
      )
      assert.deepEqual(
        await db.query(
          'select 1 from photo_sources where account_id=$1 and photo_id=$2',
          [owner, converted.photo.photoId],
        ),
        [],
      )
      assert.equal(
        (await accepted(await commit([command(converted)]))).results[0].result,
        'removed',
      )
    },
  )
}
