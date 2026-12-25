import assert from 'node:assert/strict'
import { test } from 'node:test'
import { apiJsonSchema, headers, readRecordBody, routes } from './index.ts'

const owner = '00000000-0000-4000-8000-000000000001'
const epoch = '00000000-0000-4000-8000-000000000002'
const operation = '00000000-0000-7000-8000-000000000001'

test('the page keeps unknown operations and exact bodies among known ones', () => {
  assert.ok('records-changes' in routes)
  const raw = ' { "futureField" : [true] } '
  const result = routes['records-changes'].response.parse({
    owner,
    epoch,
    high: 4,
    more: false,
    future: 'page',
    entries: [
      {
        seq: 1,
        op: operation,
        kind: 'futureBefore',
        body: raw,
        digest: 'a'.repeat(64),
        extra: 4,
      },
      { seq: 2, op: operation, kind: 'purged', body: null, digest: null },
      {
        seq: 3,
        op: operation,
        kind: 'remove',
        body: 'not decoded by the envelope',
        digest: 'b'.repeat(64),
      },
      {
        seq: 4,
        op: operation,
        kind: 'futureAfter',
        body: raw,
        digest: 'a'.repeat(64),
      },
    ],
  })
  assert.equal(result.entries.length, 4)
  assert.equal(result.entries[0]?.body, raw)
  assert.equal(result.entries[0]?.extra, 4)
  assert.equal(result.entries[3]?.kind, 'futureAfter')
})

test('head allows only the initial request to omit an epoch, and cursor zero needs a null anchor', () => {
  assert.ok('records-head' in routes)
  const request = routes['records-head'].request
  assert.ok(request.safeParse({ owner, cursor: 0, anchor: null }).success)
  assert.ok(
    request.safeParse({ owner, epoch, cursor: 1, anchor: operation }).success,
  )
  assert.ok(!request.safeParse({ owner, cursor: 1, anchor: operation }).success)
  assert.ok(
    !request.safeParse({ owner, epoch, cursor: 0, anchor: operation }).success,
  )
})

test('record bodies stay in the request as UTF-8 text, with a byte limit', () => {
  assert.ok('records-commit' in routes)
  const request = routes['records-commit'].request
  const entry = {
    op: operation,
    kind: 'remove',
    body: '🐟'.repeat(16384),
    digest: 'a'.repeat(64),
  }
  assert.ok(request.safeParse({ owner, epoch, operations: [entry] }).success)
  assert.ok(
    !request.safeParse({
      owner,
      epoch,
      operations: [{ ...entry, body: `${entry.body}x` }],
    }).success,
  )
  assert.ok(
    !request.safeParse({ owner, epoch, operations: [entry, entry, entry] })
      .success,
  )
})

test('binary transfer has its own headers, media type, method and success statuses', () => {
  const exported = apiJsonSchema()
  assert.ok(
    'photos-content' in exported.routes && 'photos-read' in exported.routes,
  )
  assert.equal(exported.routes['photos-content'].method, 'PUT')
  assert.equal(exported.routes['photos-content'].status, 201)
  assert.deepEqual(exported.binaryTransfer.upload.alreadyPresentStatus, 412)
  assert.equal(headers.photoId, 'X-HONOME-Photo-Id')
})

test('one body validates identity and duplicate keys without rewriting unknown fields', () => {
  const at = '2026-12-25T10:00:00.000Z'
  const fields = {
    owner,
    op: operation,
    kind: 'remove',
    changedAt: at,
    itemId: operation,
    removedAt: at,
    photoId: null,
    future: { nested: ['}'] },
  }
  const body = JSON.stringify(fields)
  const envelope = { op: operation, kind: 'remove', body }
  assert.deepEqual(readRecordBody(envelope, owner), fields)
  assert.equal(readRecordBody(envelope, epoch), undefined)
  assert.equal(
    readRecordBody(
      {
        ...envelope,
        body: body.replace('"photoId":', '"photoId":null,"photo\\u0049d":'),
      },
      owner,
    ),
    undefined,
  )
  assert.equal(readRecordBody({ ...envelope, body: '{' }, owner), undefined)
  assert.equal(
    readRecordBody({ ...envelope, kind: 'future' }, owner),
    undefined,
  )
})
