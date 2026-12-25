import assert from 'node:assert/strict'
import { after, test } from 'node:test'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import type { Db } from '../../src/deps.ts'
import photoEraser from '../../src/photo-eraser-worker.ts'
import { erasureCases, erasureFixture, minute } from '../erasure-cases.ts'
import { expectProblem } from '../support.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
const pool = new pg.Pool({ connectionString: engine.connectionString, max: 8 })
const db = pgDb(pool)
after(async () => {
  await pool.end()
  await engine.close()
})

test('photo erasure', (t) => erasureCases(t, db))

/** Synchronizes two operations at a cloud or database boundary. */
function barrier() {
  const entered = Promise.withResolvers<void>()
  const released = Promise.withResolvers<void>()
  return {
    /** Pauses the operation until the competing request reaches the intended point. */
    pause: async () => {
      entered.resolve()
      await released.promise
    },
    /** Waits for the pause and fails if the operation completed without it. */
    wait: async (operation: Promise<unknown>) =>
      Promise.race([
        entered.promise,
        operation.then(() => assert.fail('Expected operation to pause')),
      ]),
    /** Releases the paused operation. */
    release: () => released.resolve(),
  }
}

test('overlapping runs reserve the object once; commit cannot publish while erasing', async () => {
  const { seed, sweep, bucket, state, clock, commit, storage, deleted } =
    await erasureFixture(db)
  const original = await seed('erasing', { expires: new Date(clock.now()) })
  const guard = await seed('live', { linked: true })
  const latch = barrier()
  const active = sweep({
    ...bucket,
    delete: async (key) => {
      if (key === original.key) await latch.pause()
      await bucket.delete(key)
    },
  })
  await latch.wait(active)
  try {
    await expectProblem(await commit(original.value), 'busy')
    assert.equal((await sweep()).erased, 0)
    assert.equal(await state(original.value), 'erasing')
    assert.equal(storage.objects.has(original.key), true)
  } finally {
    latch.release()
  }
  assert.equal((await active).erased, 1)
  assert.equal(deleted.filter((key) => key === original.key).length, 1)
  assert.equal(await state(guard.value), 'live')
  assert.equal(storage.objects.has(guard.key), true)
})

test('a corrupt claim blocks commits without deleting a verified healthy original', async () => {
  const { seed, sweep, bucket, commit, state, deleted, storage } =
    await erasureFixture(db)
  const photo = await seed('corrupt')
  const latch = barrier()
  const active = sweep({
    ...bucket,
    get: async (key) => {
      if (key === photo.key) await latch.pause()
      return bucket.get(key)
    },
  })
  await latch.wait(active)
  try {
    await expectProblem(await commit(photo.value), 'busy')
  } finally {
    latch.release()
  }
  assert.equal((await active).recovered, 1)
  assert.equal(await state(photo.value), 'live')
  assert.equal(storage.objects.has(photo.key), true)
  assert.ok(!deleted.includes(photo.key))
})

test('commit rejects a probe made before a concurrent repair changes the photo state', async () => {
  let pause = false
  const latch = barrier()
  const apiDb: Db = {
    transaction: db.transaction,
    query: async <Row extends object>(
      query: string,
      params?: readonly unknown[],
    ) => {
      const rows = await db.query<Row>(query, params)
      if (pause && query.startsWith('select p.account_id as owner')) {
        pause = false
        await latch.pause()
      }
      return rows
    },
  }
  const { seed, sweep, clock, commit, state, owner, deleted, storage } =
    await erasureFixture(db, apiDb)
  const photo = await seed('reserved', {
    expires: new Date(clock.now() + minute),
  })
  assert.equal((await commit(photo.value)).status, 200)
  await db.query(
    "update photo_objects set state='corrupt', expires_at=null where account_id=$1 and photo_id=$2",
    [owner, photo.value.photo.photoId],
  )
  pause = true
  const stale = commit(photo.value)
  await latch.wait(stale)
  try {
    assert.equal((await sweep()).recovered, 1)
  } finally {
    latch.release()
  }
  await expectProblem(await stale, 'busy')
  assert.equal(await state(photo.value), 'live')
  assert.ok(!deleted.includes(photo.key))
  assert.equal(storage.objects.has(photo.key), true)
})

test('expiry quarantines a PUT and reservation already in flight before object deletion', async () => {
  const { seed, sweep, clock, prepare, put, state, storage, deleted } =
    await erasureFixture(db)
  const original = await seed('reserved', {
    expires: new Date(clock.now() + minute),
    hasBytes: false,
  })
  const guard = await seed('live', { linked: true })
  const upload = barrier()
  const inspecting = barrier()
  const originalPut = storage.put
  const originalInspect = storage.inspect
  storage.put = async (...args) => {
    await upload.pause()
    return originalPut(...args)
  }
  storage.inspect = async (...args) => {
    await inspecting.pause()
    return originalInspect(...args)
  }
  const transferring = put(original.value)
  const renewing = prepare(original.value)
  await Promise.all([upload.wait(transferring), inspecting.wait(renewing)])
  try {
    clock.advance(2 * minute)
    assert.equal((await sweep()).waiting, 1)
    assert.equal(await state(original.value), 'erasing')
    assert.ok(!deleted.includes(original.key))
  } finally {
    upload.release()
    inspecting.release()
  }
  await expectProblem(await renewing, 'busy')
  await expectProblem(await transferring, 'busy')
  assert.equal(storage.objects.has(original.key), true)
  clock.advance(20 * minute)
  assert.equal((await sweep()).erased, 1)
  assert.equal(storage.objects.has(original.key), false)
  assert.equal(await state(guard.value), 'live')
  assert.equal(storage.objects.has(guard.key), true)
})

test('an in-flight commit holding the object lock can still publish its healthy original', async () => {
  const latch = barrier()
  let hold = false
  const apiDb: Db = {
    query: db.query,
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: async <Row extends object>(
            query: string,
            params?: readonly unknown[],
          ) => {
            const rows = await sql.query<Row>(query, params)
            if (hold && /set state='live', expires_at=null/.test(query)) {
              hold = false
              await latch.pause()
            }
            return rows
          },
        }),
      ),
  }
  const { seed, sweep, clock, commit, state, deleted, storage } =
    await erasureFixture(db, apiDb)
  const photo = await seed('reserved', {
    expires: new Date(clock.now() + minute),
  })
  hold = true
  const makingLive = commit(photo.value)
  await latch.wait(makingLive)
  try {
    clock.advance(2 * minute)
    await sweep()
    assert.equal(await state(photo.value), 'reserved')
  } finally {
    latch.release()
  }
  assert.equal((await makingLive).status, 200)
  clock.advance(20 * minute)
  await sweep()
  assert.equal(await state(photo.value), 'live')
  assert.ok(!deleted.includes(photo.key))
  assert.equal(storage.objects.has(photo.key), true)
})

test('the cron-only Worker records normal completion even when no originals are due', async (t) => {
  const empty = postgresTestDatabase()
  t.after(() => empty.close())
  await empty.start()
  const log = t.mock.method(console, 'log', () => {})
  await photoEraser.scheduled(
    {},
    {
      DATABASE: { connectionString: empty.connectionString },
      PHOTOS: {
        get: async () => {
          throw new Error('unexpected read')
        },
        head: async () => {
          throw new Error('unexpected head')
        },
        delete: async () => {
          throw new Error('unexpected delete')
        },
      },
    },
  )
  assert.equal('fetch' in photoEraser, false)
  assert.equal(log.mock.callCount(), 1)
  const entry = JSON.parse(String(log.mock.calls[0].arguments[0]))
  assert.equal(entry.event, 'photo_erasure')
  assert.equal(entry.completed, 1)
  assert.equal(entry.erased, 0)
  assert.equal(entry.waiting, 0)
  assert.ok(
    Object.entries(entry).every(
      ([key, value]) => key === 'event' || typeof value === 'number',
    ),
  )
})
