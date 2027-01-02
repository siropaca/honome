import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { test } from 'node:test'
import { headers, routes } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { startPGlite } from '../scripts/pglite.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import type { Db, LogEntry, Sql } from '../src/deps.ts'
import { writeLog } from '../src/log.ts'
import photoWorker from '../src/photo-worker.ts'
import { capture, command } from './commit-cases.ts'
import { id, recordClient } from './record-cases.ts'
import { send } from './support.ts'

test('record, photo and usage routes keep private data out of logs and error responses', async (t) => {
  const engine = await startPGlite()
  t.after(engine.close)
  await migrate(engine.db)
  await registerDocuments(engine.db)
  const originals = memoryPhotoStore()
  const photo = addPhotoFixtureSignature(Buffer.from('fixture-original-bytes'))
  const shopName = '試験専用の店名'
  const regionName = '試験専用の地域名'
  let failure: Error | undefined
  /** Injects an exception after authentication, at the record snapshot read. */
  function guarded(sql: Sql): Sql {
    return {
      query: async (statement, parameters) => {
        if (failure && statement.includes('from restore_state')) throw failure
        return sql.query(statement, parameters)
      },
    }
  }
  const db: Db = {
    ...guarded(engine.db),
    transaction: (work) => {
      return engine.db.transaction((sql) => work(guarded(sql)))
    },
  }
  const consoleLog = t.mock.method(console, 'log', () => {})
  const consoleError = t.mock.method(console, 'error', () => {})
  const consoleWarn = t.mock.method(console, 'warn', () => {})
  const { app, a, owner, head, logs } = await recordClient(db, {
    photos: originals,
  })
  const { epoch } = await head()
  const value = capture(owner, true)
  value.photo.sha256 = createHash('sha256').update(photo).digest('hex')
  value.photo.byteCount = photo.length
  const { photoId, mediaType, byteCount, sha256 } = value.photo
  const target = { owner, epoch }
  const photoURL = `https://photos.internal/${owner}/${photoId}`
  const position = {
    lat: 12.345678,
    lon: -98.765432,
    accuracyM: 10,
    source: 'device',
    reduced: false,
    measuredAt: value.changedAt,
  }
  const located = {
    ...value,
    location: {
      ...value.location,
      state: 'fixed',
      position,
      resolvedAt: value.changedAt,
      region: {
        datasetYear: 2026,
        areaCode: '1234',
        level: 'town',
        originalName: regionName,
        label: regionName,
        dictionaryVersion: 'fixture',
      },
    },
  }
  const shopId = id()
  const decision = {
    owner,
    op: value.pairedPlaceId ?? id(),
    kind: 'place',
    changedAt: value.changedAt,
    saveId: value.saveId,
    decision: {
      decisionId: value.pairedPlaceId,
      mealId: value.membership.mealId,
      saveId: value.saveId,
      kind: 'shop',
      shopId,
      region: null,
      origin: 'user',
      surface: 'preview',
      selectedAt: value.changedAt,
      previousId: null,
      depth: 1,
    },
    shop: {
      shopId,
      name: shopName,
      saveId: value.saveId,
      createdAt: value.changedAt,
      createdOp: value.pairedPlaceId,
      position,
    },
  }
  const bearer = a.session.accessToken
  const sensitive = [
    owner,
    photoId,
    photoURL,
    String(position.lat),
    String(position.lon),
    'fixture-original-bytes',
    sha256,
    shopName,
    regionName,
    bearer,
  ]
  const transfer = {
    [headers.owner]: owner,
    [headers.epoch]: epoch,
    [headers.photoId]: photoId,
    [headers.saveId]: value.saveId,
    'Content-Type': mediaType,
    'Content-Length': String(byteCount),
  }
  const calls = [
    ['records-head', { ...target, cursor: 0, anchor: null }, 200],
    [
      'photos-prepare',
      {
        ...target,
        photoId,
        mediaType,
        byteCount,
        sha256,
        itemId: value.item.itemId,
        saveId: value.saveId,
      },
      200,
    ],
    ['photos-content', undefined, 201],
    [
      'records-commit',
      { ...target, operations: [command(located), command(decision)] },
      200,
    ],
    ['records-changes', { ...target, after: 0, anchor: null, through: 2 }, 200],
    ['photos-read', { ...target, photoId }, 200],
    [
      'usage-events',
      {
        ...target,
        events: [
          {
            eventId: id(),
            name: 'save',
            photoURL,
            shopName,
            regionName,
            position,
            rawBytes: photo.toString(),
          },
        ],
      },
      200,
    ],
  ] as const

  /** Checks every sentinel, including caller-supplied IDs that could otherwise be logged. */
  function privateFieldsAbsent(value: string) {
    for (const field of sensitive)
      assert.ok(!value.includes(field), 'private fixture leaked')
  }

  /** Sends the usual request with an owner masquerading as a correlation ID. */
  function invoke(name: (typeof calls)[number][0], body: unknown) {
    const route = routes[name]
    return send(
      app,
      route.method,
      `${route.path}?private=${encodeURIComponent(photoURL)}`,
      {
        bearer,
        body,
        ...(name === 'photos-content' ? { raw: Uint8Array.from(photo) } : {}),
        extraHeaders: {
          [headers.requestId]: owner,
          ...(name === 'photos-content' ? transfer : {}),
        },
      },
    )
  }
  for (const [name, body, status] of calls) {
    const response = await invoke(name, body)
    assert.equal(response.status, status, await response.clone().text())
    if (name === 'records-changes') {
      const text = await response.text()
      assert.ok(text.includes(shopName) && text.includes(regionName))
    }
    if (name === 'photos-read')
      assert.deepEqual(Buffer.from(await response.arrayBuffer()), photo)
    assert.equal(logs.at(-1)?.route, routes[name].path)
  }
  privateFieldsAbsent(JSON.stringify(logs))

  for (const [name, body] of [
    ['records-commit', { ...target, operations: [] }],
    ['photos-prepare', { ...target, photoURL }],
    ['photos-content', undefined],
  ] as const) {
    const route = routes[name]
    const response =
      name === 'photos-content'
        ? await send(app, route.method, route.path, {
            bearer,
            extraHeaders: { [headers.requestId]: owner },
          })
        : await invoke(name, body)
    assert.ok(
      response.status >= 400 &&
        response.status < 500 &&
        response.status !== 412,
    )
    const entry = logs.at(-1)
    assert.equal(entry?.event, 'record_rejection')
    assert.equal(entry?.route, route.path)
    assert.ok(entry?.code)
    assert.notEqual(entry.requestId, owner)
    assert.equal(entry.requestId, response.headers.get(headers.requestId))
    assert.equal(typeof entry.build, 'number')
    assert.ok(entry.channel)
    assert.deepEqual(Object.keys(entry).sort(), [
      'build',
      'channel',
      'code',
      'durationMs',
      'event',
      'requestId',
      'route',
      'status',
      'time',
    ])
    privateFieldsAbsent(JSON.stringify(entry))
  }

  const unmatched = await send(app, 'GET', `/v1/photos/${owner}/${photoId}`, {
    extraHeaders: { [headers.requestId]: owner },
  })
  assert.equal(unmatched.status, 404)
  assert.equal(logs.at(-1)?.route, 'unmatched')
  privateFieldsAbsent(JSON.stringify(logs.at(-1)))

  failure = new Error(sensitive.join(' '))
  for (const [name, body] of calls) {
    const response = await invoke(name, body)
    assert.equal(response.status, 500)
    privateFieldsAbsent(await response.text())
    privateFieldsAbsent(JSON.stringify([...response.headers]))
    assert.equal(logs.at(-1)?.code, 'server_error')
  }
  privateFieldsAbsent(JSON.stringify(logs))

  const existingStream = Object.getOwnPropertyDescriptor(
    globalThis,
    'FixedLengthStream',
  )
  Object.defineProperty(globalThis, 'FixedLengthStream', {
    configurable: true,
    value: TransformStream,
  })
  t.after(() => {
    if (existingStream)
      Object.defineProperty(globalThis, 'FixedLengthStream', existingStream)
    else Reflect.deleteProperty(globalThis, 'FixedLengthStream')
  })
  const bucket = {
    get: async () => {
      throw failure
    },
    head: async () => {
      throw failure
    },
    put: async () => {
      throw failure
    },
  }
  for (const method of ['GET', 'HEAD', 'PUT']) {
    const response = await photoWorker.fetch(
      new Request(photoURL, {
        method,
        ...(method === 'PUT'
          ? {
              body: Uint8Array.from(photo),
              headers: {
                'Content-Length': String(byteCount),
                'X-Checksum-Sha256': sha256,
              },
            }
          : {}),
      }),
      { PHOTOS: bucket },
    )
    assert.ok(response.status >= 500)
    privateFieldsAbsent(await response.text())
  }
  for (const mock of [consoleLog, consoleError, consoleWarn])
    assert.equal(mock.mock.callCount(), 0)
})

test('the log sink drops an explicit account ID on private routes', () => {
  const accountId = crypto.randomUUID()
  const entries: LogEntry[] = []
  const entry = {
    time: new Date(0).toISOString(),
    status: 200,
    durationMs: 1,
    accountId,
  }
  const paths = [
    routes['records-head'].path,
    routes['photos-content'].path,
    routes['usage-events'].path,
  ]
  for (const route of [...paths, routes.me.path]) {
    writeLog({ logger: (entry) => entries.push(entry) }, { ...entry, route })
  }
  assert.deepEqual(
    entries.map(({ accountId }) => accountId),
    [undefined, undefined, undefined, accountId],
  )
})
