import assert from 'node:assert/strict'
import type { TestContext } from 'node:test'
import { headers, meResponse, routes, usageEventsResponse } from '@honome/api'
import { legalDocuments } from '@honome/copy'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { day } from '../src/auth/tokens.ts'
import type { Db } from '../src/deps.ts'
import { expireUsage } from '../src/usage/expiry.ts'
import { capture, captureFixtureBytes, command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, send } from './support.ts'

const route = routes['usage-events'].path

/** Makes one event in the published client format. */
function event(now: number): {
  eventId: string
  name: string
  occurredAt: string
  detail: string | null
  answer: string | null
  build: number
} {
  return {
    eventId: id(),
    name: 'save',
    occurredAt: new Date(now).toISOString(),
    detail: null,
    answer: null,
    build: 478,
  }
}

/** Exercises ingestion and expiry using either supported Postgres adapter. */
export async function usageCases(t: TestContext, db: Db) {
  const store = memoryPhotoStore()
  let rate: 'allow' | 'deny' | 'fail' = 'allow'
  let failInsert = false
  const overloaded: Db = {
    query: db.query,
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: (query, params) => {
            if (failInsert && query.includes('insert into usage_events'))
              throw Object.assign(new Error('private database details'), {
                code: '57014',
              })
            return sql.query(query, params)
          },
        }),
      ),
  }
  const charges: string[] = []
  const { owner, a, b, app, head, post, clock } = await recordClient(
    overloaded,
    {
      photos: store,
      rateLimiter: {
        allow: async (bucket, key) => {
          if (bucket !== 'usage') return true
          charges.push(key)
          if (rate === 'fail') throw new Error('private limiter details')
          return rate !== 'deny'
        },
      },
    },
  )
  const { epoch } = await head()
  const now = clock.now()

  /** Posts an envelope under the fixture account. */
  const submit = (events: unknown[]) => post(route, { owner, epoch, events })
  /** Reads only validated response fields. */
  async function result(response: Response) {
    assert.equal(response.status, 200)
    return usageEventsResponse.parse(await response.json())
  }

  await t.test(
    'accepts each allowed name, and rejects extra data and invalid combinations per row',
    async () => {
      const edits = ['nameSet', 'feelingSet', 'feelingCleared']
      const good = [
        'appOpen',
        'cameraOpen',
        'shutter',
        'save',
        'retake',
        'remove',
        'download',
        ...edits,
      ].map((name) => ({ ...event(now), name }))
      good.push(
        ...['shop', 'home', 'region', null].map((detail) => ({
          ...event(now),
          name: 'placeChange',
          detail,
        })),
        {
          ...event(now),
          name: 'permission',
          detail: 'location',
          answer: 'reduced',
        },
        {
          ...event(now),
          name: 'permission',
          detail: 'photoLibraryAdd',
          answer: 'allowed',
        },
        {
          ...event(now),
          name: 'permission',
          detail: 'camera',
          answer: 'denied',
        },
      )
      const bad = [
        ...edits.flatMap((name) => [
          { ...event(now), name, answer: 'allowed' },
          { ...event(now), name, detail: 'shop' },
          ...['itemId', 'surface', 'memo', 'value'].map((key) => ({
            ...event(now),
            name,
            [key]: 'private fixture',
          })),
        ]),
        ...[
          'text',
          'coordinates',
          'photo',
          'itemId',
          'shopId',
          'url',
          'owner',
          'region',
        ].map((key) => ({ ...event(now), [key]: 'private fixture' })),
        { ...event(now), name: 'search' },
        {
          ...event(now),
          name: 'permission',
          detail: 'camera',
          answer: 'reduced',
        },
        { ...event(now), detail: 'shop' },
        { ...event(now), name: 'download', answer: 'allowed' },
        { ...event(now), occurredAt: '0000-01-01T00:00:00.000Z' },
      ]
      const response = await result(
        await submit([...good, ...bad, null, { eventId: 'invalid-id' }]),
      )
      assert.deepEqual(
        response.accepted,
        good.map(({ eventId }) => eventId),
      )
      assert.deepEqual(
        response.rejected,
        bad.map(({ eventId }) => eventId),
      )
      const rows = await db.query(
        'select * from usage_events where account_id=$1',
        [owner],
      )
      assert.equal(rows.length, good.length)
      assert.doesNotMatch(JSON.stringify(rows), /private fixture/)
    },
  )
  await t.test('accepts history events alongside an older event', async () => {
    const names = ['mealReview', 'monthJump']
    const good = [event(now), ...names.map((name) => ({ ...event(now), name }))]
    const bad = names.flatMap((name) => [
      { ...event(now), name, detail: 'shop' },
      { ...event(now), name, answer: 'allowed' },
      { ...event(now), name, month: '2026-12' },
    ])
    const response = await result(await submit([...good, ...bad]))
    assert.deepEqual(
      response.accepted,
      good.map(({ eventId }) => eventId),
    )
    assert.deepEqual(
      response.rejected,
      bad.map(({ eventId }) => eventId),
    )
  })

  await t.test(
    'accepts memo and question events and only the allowed preference surfaces',
    async () => {
      const questionNames = ['askShown', 'askOpened', 'askAnswered']
      const good = [
        ...['mealMemoSet', 'mealMemoCleared'].map((name) => ({
          ...event(now),
          name,
        })),
        ...questionNames.map((name) => ({ ...event(now), name })),
        ...['feelingSet', 'feelingCleared'].flatMap((name) =>
          [
            null,
            'card',
            'underPhoto',
            'reviewPhoto',
            'askedPhoto',
            'askedCard',
          ].map((detail) => ({
            ...event(now),
            name,
            detail,
          })),
        ),
      ]
      const bad = [
        ...questionNames.flatMap((name) => [
          { ...event(now), name, detail: 'askedCard' },
          { ...event(now), name, answer: 'allowed' },
          { ...event(now), name, mealId: id() },
          { ...event(now), name, itemId: id() },
          { ...event(now), name, value: 'fixture' },
        ]),
        { ...event(now), name: 'mealMemoSet', memo: 'fixture' },
        { ...event(now), name: 'mealMemoCleared', mealId: id() },
        { ...event(now), name: 'mealMemoSet', detail: 'reviewPhoto' },
        { ...event(now), name: 'feelingSet', detail: 'preview' },
        {
          ...event(now),
          name: 'feelingCleared',
          detail: 'card',
          answer: 'allowed',
        },
      ]
      const response = await result(await submit([...good, ...bad]))
      assert.deepEqual(
        response.accepted,
        good.map(({ eventId }) => eventId),
      )
      assert.deepEqual(
        response.rejected,
        bad.map(({ eventId }) => eventId),
      )
    },
  )

  await t.test(
    'rejects a prototype field without dropping neighboring events',
    async () => {
      const clean = event(now)
      const tainted = { ...event(now), ['__proto__']: { fixture: true } }
      const response = await result(await submit([clean, tainted]))
      assert.deepEqual(response.accepted, [clean.eventId])
      assert.deepEqual(response.rejected, [tainted.eventId])
      assert.deepEqual(
        await db.query('select 1 from usage_events where event_id=$1', [
          tainted.eventId,
        ]),
        [],
      )
    },
  )

  await t.test(
    'the same event ID can be recorded once for each account',
    async () => {
      const shared = event(now)
      await result(await submit([shared]))
      const other = await result(
        await post(
          route,
          {
            owner: b.account.id,
            epoch,
            events: [{ ...shared, name: 'download' }],
          },
          b,
        ),
      )
      assert.deepEqual(other.accepted, [shared.eventId])
      const rows = await db.query<{ name: string }>(
        'select name from usage_events where event_id=$1 order by name',
        [shared.eventId],
      )
      assert.deepEqual(rows, [{ name: 'download' }, { name: 'save' }])
    },
  )

  await t.test(
    'consent respects settings and the first version describing usage',
    async () => {
      await db.query(`insert into legal_documents (doc, version, ordinal, sha256, body)
      values ('privacy', 'before-usage-fixture', 0, 'fixture','{}'),
             ('privacy', 'first-usage-fixture', 1, 'fixture','{}')
      on conflict (doc, ordinal) do nothing`)
      const [{ ordinal: newerOrdinal }] = await db.query<{ ordinal: number }>(`
        insert into legal_documents (doc, version, ordinal, sha256, body)
        select 'privacy', 'newer-fixture', max(ordinal) + 1, 'fixture', '{}'
        from legal_documents where doc='privacy'
        returning ordinal`)
      const [{ version: firstVersion }] = await db.query<{ version: string }>(
        "select version from legal_documents where doc='privacy' and ordinal=1",
      )
      const cases = [
        {
          history: [],
          allowed: false,
          privacy: { allowed: false, confirmedOrdinal: null },
        },
        {
          history: [
            ['withdraw', 'settings', null],
            ['agree', 'welcome', 'newer-fixture'],
          ],
          allowed: false,
          privacy: { allowed: false, confirmedOrdinal: newerOrdinal },
        },
        {
          history: [
            ['withdraw', 'settings', null],
            ['resume', 'settings', null],
          ],
          allowed: true,
          privacy: {
            allowed: true,
            confirmedOrdinal: legalDocuments.privacy.ordinal,
          },
        },
        {
          history: [['agree', 'welcome', 'before-usage-fixture']],
          allowed: false,
          privacy: { allowed: true, confirmedOrdinal: 0 },
        },
        {
          history: [['agree', 'welcome', 'newer-fixture']],
          allowed: true,
          privacy: { allowed: true, confirmedOrdinal: newerOrdinal },
        },
        {
          history: [['agree', 'welcome', firstVersion]],
          allowed: true,
          privacy: { allowed: true, confirmedOrdinal: 1 },
        },
      ] as const
      for (const { history, allowed, privacy } of cases) {
        const fixture = await recordClient(db)
        for (const [index, [action, source, version]] of history.entries()) {
          await db.query(
            `insert into consent_events
          (id, account_id, seq, purpose, action, source, bundle_id, doc, version, request_id, device_time)
          select $2, account_id, $3, purpose, $4, $5,
            case when $5 = 'welcome' then bundle_id end, doc, coalesce($6, version), $7, device_time
          from consent_events where account_id=$1 and purpose='privacy' order by seq limit 1`,
            [fixture.owner, id(), index + 1000, action, source, version, id()],
          )
        }
        if (history.length <= 1) {
          await db.query(
            "delete from consent_events where account_id=$1 and purpose='privacy' and seq < 1000",
            [fixture.owner],
          )
        }
        const me = await send(fixture.app, 'GET', routes.me.path, {
          bearer: fixture.a.session.accessToken,
        })
        assert.equal(me.status, 200)
        assert.deepEqual(meResponse.parse(await me.json()).consents, {
          privacy,
        })
        const value = { ...event(now), name: 'feelingSet' }
        const receipt = await result(
          await fixture.post(route, {
            owner: fixture.owner,
            epoch,
            events: [value],
          }),
        )
        assert.deepEqual(receipt.accepted, allowed ? [value.eventId] : [])
        assert.deepEqual(receipt.rejected, allowed ? [] : [value.eventId])
      }
    },
  )

  await t.test(
    'checks the owner, epoch, consent, request limit and per-account budget',
    async () => {
      charges.length = 0
      const value = event(now)
      await expectProblem(
        await send(app, 'POST', route, {
          body: { owner, epoch, events: [value] },
        }),
        'access_token_invalid',
      )
      await expectProblem(
        await post(route, { owner, epoch, events: [value] }, b),
        'owner_mismatch',
      )
      await expectProblem(
        await post(route, {
          owner,
          epoch: crypto.randomUUID(),
          events: [value],
        }),
        'sync_reset',
      )
      const full = Array.from({ length: 50 }, () => event(now))
      assert.equal((await result(await submit(full))).accepted.length, 50)
      await expectProblem(
        await submit([...full, event(now)]),
        'invalid_request',
      )
      rate = 'deny'
      try {
        const denied = await submit([value])
        assert.equal(denied.headers.get('Retry-After'), '60')
        await expectProblem(denied, 'rate_limited')
      } finally {
        rate = 'allow'
      }
      assert.ok(charges.length > 0 && charges.every((key) => key === owner))
      await db.query(
        `insert into consent_events
      (id, account_id, seq, purpose, action, source, doc, version, request_id, device_time)
      select $2, account_id, seq + 1000, purpose, 'withdraw', 'settings', doc, version, $3, device_time
      from consent_events where account_id=$1 and purpose='privacy'`,
        [b.account.id, id(), id()],
      )
      const memoEvent = { ...event(now), name: 'mealMemoSet' }
      const refused = await result(
        await post(
          route,
          { owner: b.account.id, epoch, events: [value, memoEvent] },
          b,
        ),
      )
      assert.deepEqual(refused.rejected, [value.eventId, memoEvent.eventId])
      assert.deepEqual(refused.accepted, [])
      await db.query(
        "delete from consent_events where account_id=$1 and purpose='privacy'",
        [b.account.id],
      )
      assert.deepEqual(
        (
          await result(
            await post(
              route,
              { owner: b.account.id, epoch, events: [value] },
              b,
            ),
          )
        ).rejected,
        [value.eventId],
      )
      assert.deepEqual(
        await db.query(
          'select 1 from usage_events where account_id=$1 and event_id=$2',
          [b.account.id, value.eventId],
        ),
        [],
      )
    },
  )

  await t.test(
    'duplicate IDs keep the first row and stale arrivals cannot return after expiry',
    async () => {
      const cutoff = now - 365 * day
      const first = event(cutoff + 1)
      const future = event(now + day)
      const stale = event(cutoff)
      const mixed = await result(await submit([first, first, future, stale]))
      assert.deepEqual(mixed.accepted, [first.eventId, future.eventId])
      assert.deepEqual(mixed.rejected, [stale.eventId])
      const different = { ...first, name: 'download' }
      assert.deepEqual((await result(await submit([different]))).accepted, [
        first.eventId,
      ])
      const [published] = await db.query<{ name: string }>(
        'select name from usage_events where event_id=$1',
        [first.eventId],
      )
      assert.equal(published.name, 'save')
      const [expiry] = await db.query<{ expiresAt: Date }>(
        'select expires_at as "expiresAt" from usage_events where event_id=$1',
        [future.eventId],
      )
      assert.equal(expiry.expiresAt.getTime(), now + 365 * day)
      assert.equal((await expireUsage(db, clock)).deleted, 0)
      clock.advance(1)
      assert.equal((await expireUsage(db, clock)).deleted, 1)
      assert.deepEqual((await result(await submit([first]))).rejected, [
        first.eventId,
      ])
      const empty = await expireUsage(db, clock)
      assert.equal(empty.deleted, 0)
      assert.equal(empty.completed, 1)
    },
  )

  await t.test(
    'a usage insert or rate-limit failure cannot stop photo transfer and commit',
    async () => {
      const value = capture(owner)
      const { photoId, mediaType, byteCount, sha256 } = value.photo
      const usage = [event(clock.now())]
      failInsert = true
      try {
        await expectProblem(await submit(usage), 'unavailable')
        rate = 'fail'
        assert.equal((await submit(usage)).status, 500)
        assert.equal(
          (
            await post(routes['photos-prepare'].path, {
              owner,
              epoch,
              photoId,
              saveId: value.saveId,
              itemId: value.item.itemId,
              mediaType,
              byteCount,
              sha256,
            })
          ).status,
          200,
        )
        assert.equal(
          (
            await send(app, 'PUT', routes['photos-content'].path, {
              bearer: a.session.accessToken,
              raw: captureFixtureBytes,
              extraHeaders: {
                [headers.owner]: owner,
                [headers.epoch]: epoch,
                [headers.photoId]: photoId,
                [headers.saveId]: value.saveId,
                'Content-Type': mediaType,
                'Content-Length': String(byteCount),
              },
            })
          ).status,
          201,
        )
        const saved = await post(routes['records-commit'].path, {
          owner,
          epoch,
          operations: [command(value)],
        })
        assert.equal(saved.status, 200)
        assert.equal(
          routes['records-commit'].response.parse(await saved.json()).results[0]
            .result,
          'committed',
        )
      } finally {
        failInsert = false
        rate = 'allow'
      }
    },
  )
}
