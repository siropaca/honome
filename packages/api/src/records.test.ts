import assert from 'node:assert/strict'
import { test } from 'node:test'
import { examplesDirectory, readExamples } from './examples.ts'
import {
  apiJsonSchema,
  headers,
  matchesCommitResults,
  problem,
  readPhotosPrepareRequest,
  readPhotoTransferHeaders,
  readRecordBody,
  readRecordsCommitRequest,
  recordBodies,
  recordLimits,
  recordOperationProblem,
  routes,
  usageEvent,
} from './index.ts'

const owner = '00000000-0000-4000-8000-000000000001'
const epoch = '00000000-0000-4000-8000-000000000002'
const operation = '00000000-0000-7000-8000-000000000001'

const from = '00000000-0000-7000-8000-000000000002'
const to = '00000000-0000-7000-8000-000000000003'
const firstItem = '00000000-0000-7000-8000-000000000005'
const secondItem = '00000000-0000-7000-8000-000000000004'
const arrange = {
  owner,
  op: operation,
  kind: 'arrange',
  changedAt: '2026-12-31T10:00:00.000Z',
  from,
  itemId: firstItem,
}
const items = [firstItem, secondItem]
const arrangements = [
  { ...arrange, action: 'split', to, items: [firstItem], pending: null },
  { ...arrange, action: 'move', to, items: [firstItem] },
  { ...arrange, action: 'merge', other: to, earlier: to },
  { ...arrange, action: 'pair', items, nameOp: null, feelingOp: operation },
  { ...arrange, action: 'apart', items },
]
const arrangeEnvelope = (fields: object) => ({
  op: operation,
  kind: 'arrange',
  body: JSON.stringify(fields),
  digest: 'a'.repeat(64),
})

test('all five arrange actions retain their fields and commit alone', () => {
  for (const fields of arrangements) {
    const entry = arrangeEnvelope(fields)
    assert.deepEqual(readRecordBody(entry, owner), { ok: true, value: fields })
    const request = { owner, epoch, operations: [entry] }
    assert.ok(readRecordsCommitRequest(request).ok, fields.action)
    assert.equal(
      readRecordsCommitRequest({ ...request, recordFirst: true }).ok,
      false,
    )
    for (const companion of ['save', 'place', 'locate', 'arrange']) {
      const other = { ...entry, op: to, kind: companion }
      for (const operations of [
        [entry, other],
        [other, entry],
      ])
        assert.equal(
          routes['records-commit'].request.safeParse({ ...request, operations })
            .success,
          false,
        )
    }
  }
  const [split, , merge] = arrangements
  for (const fields of [
    { ...split, pending: operation },
    { ...merge, earlier: from },
  ]) {
    assert.ok(readRecordBody(arrangeEnvelope(fields), owner).ok)
  }
})

test('arrange checks canonical IDs, distinct meals, item minimums and the direct notice ID', () => {
  const [split, move, merge, pair, apart] = arrangements
  for (const fields of [
    { ...split, owner: operation },
    { ...split, op: owner },
    { ...split, from: owner },
    { ...split, to: owner },
    { ...split, pending: owner },
    { ...split, pending: undefined },
    { ...split, itemId: undefined },
    { ...split, to: from },
    { ...split, items: [] },
    { ...move, items: [] },
    { ...move, to: from },
    { ...move, items: [firstItem, owner] },
    { ...move, items: [firstItem, firstItem] },
    { ...move, itemId: secondItem },
    { ...merge, other: from },
    { ...merge, earlier: operation },
    { ...merge, itemId: owner },
    { ...pair, items: [firstItem] },
    { ...pair, nameOp: owner },
    { ...pair, feelingOp: owner },
    { ...pair, nameOp: undefined },
    { ...pair, feelingOp: undefined },
    { ...apart, itemId: secondItem },
    { ...apart, items: [firstItem] },
    { ...apart, items: [firstItem, firstItem] },
    { ...apart, action: 'future' },
  ]) {
    assert.deepEqual(
      readRecordBody(arrangeEnvelope(fields), owner),
      {
        ok: false,
        reason: 'invalid_body',
      },
      JSON.stringify(fields),
    )
  }
})

test('an edit can carry the pair operation while still requiring a changed field', () => {
  const fields = {
    owner,
    op: operation,
    kind: 'edit',
    changedAt: arrange.changedAt,
    itemId: firstItem,
    installId: owner,
    build: 1015,
    offsetMin: 0,
    memo: { value: null },
  }
  const read = (value: object) =>
    readRecordBody({ ...arrangeEnvelope(value), kind: 'edit' }, owner)
  assert.ok(read(fields).ok)
  assert.ok(read({ ...fields, pairOp: to }).ok)
  for (const value of [
    { ...fields, pairOp: owner },
    { ...fields, pairOp: null },
    { ...fields, pairOp: to, memo: undefined },
  ])
    assert.deepEqual(read(value), { ok: false, reason: 'invalid_body' })
})

test('arrangement usage accepts five names without contents', () => {
  for (const name of [
    'mealSplit',
    'dishMove',
    'mealMerge',
    'dishPair',
    'dishApart',
  ]) {
    const event = {
      eventId: operation,
      name,
      occurredAt: arrange.changedAt,
      detail: null,
      answer: null,
      build: 1015,
    }
    assert.ok(usageEvent.safeParse(event).success, name)
    assert.ok(
      routes['usage-events'].request.safeParse({
        owner,
        epoch,
        events: [event],
      }).success,
    )
    for (const fields of [
      { detail: 'shop' },
      { answer: 'allowed' },
      { itemId: firstItem },
    ])
      assert.equal(usageEvent.safeParse({ ...event, ...fields }).success, false)
  }
})

test('write usage accepts only the added detail or an explicit null', () => {
  const event = {
    eventId: operation,
    name: 'writeSave',
    occurredAt: arrange.changedAt,
    detail: 'added',
    answer: null,
    build: 1016,
  }
  for (const detail of ['added', null]) {
    const value = { ...event, detail }
    assert.ok(usageEvent.safeParse(value).success)
    assert.ok(
      routes['usage-events'].request.safeParse({
        owner,
        epoch,
        events: [value],
      }).success,
    )
  }
  for (const fields of [
    { name: 'save' },
    { detail: 'shop' },
    { answer: 'allowed' },
    { itemName: 'プリン' },
    { shopName: '店' },
    { savedAt: arrange.changedAt },
  ])
    assert.equal(usageEvent.safeParse({ ...event, ...fields }).success, false)
})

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
  assert.deepEqual(readRecordBody(envelope, owner), { ok: true, value: fields })
  const grouped = { ...fields, leadId: operation }
  assert.deepEqual(
    readRecordBody({ ...envelope, body: JSON.stringify(grouped) }, owner),
    { ok: true, value: grouped },
  )
  assert.deepEqual(
    readRecordBody(
      { ...envelope, body: JSON.stringify({ ...fields, leadId: 'invalid' }) },
      owner,
    ),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(readRecordBody(envelope, epoch), {
    ok: false,
    reason: 'owner_mismatch',
  })
  assert.deepEqual(
    readRecordBody(
      {
        ...envelope,
        body: body.replace('"photoId":', '"photoId":null,"photo\\u0049d":'),
      },
      owner,
    ),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(readRecordBody({ ...envelope, body: '{' }, owner), {
    ok: false,
    reason: 'invalid_body',
  })
  assert.deepEqual(readRecordBody({ ...envelope, kind: 'future' }, owner), {
    ok: false,
    reason: 'unknown_kind',
  })
})

test('removed receipts can refer to a different operation, and result kinds agree', () => {
  const oldOp = '00000000-0000-7000-8000-000000000099'
  const entry = {
    seq: 1,
    op: oldOp,
    kind: 'remove',
    body: '{}',
    digest: 'a'.repeat(64),
  }
  const response = (result: string, change: typeof entry) =>
    routes['records-commit'].response.safeParse({
      owner,
      epoch,
      high: 1,
      results: [{ op: operation, result, entry: change, photoId: null }],
    }).success
  assert.equal(response('removed', entry), true)
  assert.equal(response('removed', { ...entry, kind: 'save' }), false)
  assert.equal(response('purged', { ...entry, op: operation }), false)
})

test('an empty page cannot claim more entries', () => {
  assert.equal(
    routes['records-changes'].response.safeParse({
      owner,
      epoch,
      high: 4,
      entries: [],
      more: true,
    }).success,
    false,
  )
})

test('body failures distinguish unsafe text, owner, unknown kinds and size', () => {
  const at = '2026-12-25T10:00:00.000Z'
  const fields = {
    owner,
    op: operation,
    kind: 'voidRemove',
    changedAt: at,
    itemId: operation,
  }
  const envelope = {
    op: operation,
    kind: fields.kind,
    body: JSON.stringify(fields),
  }
  assert.deepEqual(readRecordBody(envelope, owner), { ok: true, value: fields })
  assert.deepEqual(readRecordBody(envelope, epoch), {
    ok: false,
    reason: 'owner_mismatch',
  })
  assert.deepEqual(readRecordBody({ ...envelope, kind: 'future' }, owner), {
    ok: false,
    reason: 'unknown_kind',
  })
  assert.deepEqual(
    readRecordBody({ ...envelope, body: ' '.repeat(65537) }, owner),
    { ok: false, reason: 'payload_too_large' },
  )
  for (const invalid of ['\u0000', '\ud800', '\udfff']) {
    assert.deepEqual(
      readRecordBody(
        {
          ...envelope,
          body: JSON.stringify({ ...fields, extra: { [invalid]: [invalid] } }),
        },
        owner,
      ),
      { ok: false, reason: 'invalid_body' },
    )
    assert.deepEqual(
      readRecordBody(
        {
          ...envelope,
          body: JSON.stringify({ ...fields, extra: [invalid] }),
        },
        owner,
      ),
      { ok: false, reason: 'invalid_body' },
    )
  }
})

test('edit accepts one to three canonical fields and keeps an unknown surface', () => {
  const changedAt = '2026-12-25T10:00:00.000Z'
  const base = {
    owner,
    op: operation,
    kind: 'edit',
    changedAt,
    itemId: operation,
    installId: epoch,
    build: 1,
    offsetMin: -840,
  }
  const read = (fields: object) => {
    const value = { ...base, ...fields }
    return readRecordBody({ ...base, body: JSON.stringify(value) }, owner)
  }
  const name = { value: 'か\u3099 ゆ🍵' }
  const memo = { value: ' \t\n ' }
  const feeling = { value: 'love', answeredAt: changedAt, surface: 'future' }
  for (const fields of [
    { name },
    { memo },
    { feeling },
    { name, memo },
    { name, memo, feeling, offsetMin: 840 },
    { name, memo, feeling: { ...feeling, value: null, declined: true } },
    {
      name: { value: null },
      memo: { value: null },
      feeling: { ...feeling, value: null },
    },
  ]) {
    assert.deepEqual(read(fields), { ok: true, value: { ...base, ...fields } })
  }
  const invalid = { ok: false, reason: 'invalid_body' }
  for (const fields of [
    {},
    { name: {} },
    { name: null },
    { memo: {} },
    { feeling: { answeredAt: changedAt, surface: 'card' } },
    { feeling: { value: 'like', surface: 'card' } },
    { feeling: { value: 'like', answeredAt: changedAt } },
    { feeling: { ...feeling, surface: '' } },
    { feeling: { ...feeling, value: 'unknown' } },
    { feeling: { ...feeling, value: 'declined' } },
    { feeling: { ...feeling, declined: true } },
    { feeling: { ...feeling, value: null, declined: false } },
    { feeling: { ...feeling, value: null, declined: null } },
    { feeling: { ...feeling, answeredAt: 'bad' } },
    { name, offsetMin: -841 },
    { name, offsetMin: 841 },
    { name, offsetMin: 0.5 },
    { name, offsetMin: null },
    { name, build: 0 },
    { name, installId: operation },
  ]) {
    assert.deepEqual(read(fields), invalid)
  }
  for (const value of [
    '',
    ' ',
    ' だし巻き',
    'だし巻き　',
    '名前なし',
    'a\nb',
    'a\rb',
    'a\u2028b',
    'a\u2029b',
  ]) {
    assert.deepEqual(read({ name: { value } }), invalid)
  }
  for (const value of ['', '\r\n', '\r', '\u2028', '\u2029']) {
    assert.deepEqual(read({ memo: { value } }), invalid)
  }
  for (const value of ['\u0000', '\ud800', '\udfff']) {
    assert.deepEqual(read({ name: { value } }), invalid)
    assert.deepEqual(read({ memo: { value } }), invalid)
    assert.deepEqual(read({ feeling: { ...feeling, surface: value } }), invalid)
  }

  const edit = {
    op: operation,
    kind: base.kind,
    body: JSON.stringify({ ...base, name }),
    digest: 'a'.repeat(64),
  }
  assert.ok(readRecordsCommitRequest({ owner, epoch, operations: [edit] }).ok)
  assert.deepEqual(
    readRecordsCommitRequest({
      owner,
      epoch,
      operations: [
        edit,
        { ...edit, kind: 'place', op: '00000000-0000-7000-8000-000000000002' },
      ],
    }),
    { ok: false, code: 'invalid_request' },
  )
})

test('sync fixtures cover every known payload and commit outcome', () => {
  const bodies = new Set<string>()
  const outcomes = new Set<string>()
  for (const sample of readExamples(examplesDirectory, 'records-commit')) {
    const request = readRecordsCommitRequest(sample.request)
    assert.ok(request.ok, sample.name)
    const response = routes['records-commit'].response.parse(sample.response)
    assert.ok(matchesCommitResults(request.value, response), sample.name)
    for (const result of response.results) {
      outcomes.add(result.result)
      if (result.entry && result.entry.body !== null) {
        assert.ok(readRecordBody(result.entry, response.owner).ok, sample.name)
        bodies.add(result.entry.kind)
      }
    }
  }
  for (const sample of readExamples(examplesDirectory, 'records-changes')) {
    const page = routes['records-changes'].response.parse(sample.response)
    for (const entry of page.entries) {
      if (!Object.hasOwn(recordBodies, entry.kind)) continue
      assert.ok(readRecordBody(entry, page.owner).ok, sample.name)
      bodies.add(entry.kind)
    }
  }
  assert.deepEqual([...bodies].sort(), Object.keys(recordBodies).sort())
  assert.deepEqual([...outcomes].sort(), [
    'alreadySaved',
    'committed',
    'emptyMeal',
    'needPhoto',
    'purged',
    'removed',
    'voidRemove',
  ])
})

test('recordFirst is optional, and true only accepts save with an optional place', () => {
  const samples = readExamples(examplesDirectory, 'records-commit')
  const paired = samples.find(
    ({ name }) => name === 'save and place commit together',
  )
  assert.ok(paired)
  const request = routes['records-commit'].request.parse(paired.request)
  const [save, place] = request.operations
  assert.ok(save && place)
  for (const operations of [[save], [save, place], [place, save]]) {
    const read = readRecordsCommitRequest({
      ...request,
      recordFirst: true,
      operations,
    })
    assert.ok(read.ok)
    assert.equal(read.value.recordFirst, true)
  }
  for (const operations of [
    [place],
    [{ ...save, kind: 'locate' }],
    [{ ...save, kind: 'locate' }, place],
  ]) {
    assert.deepEqual(
      readRecordsCommitRequest({ ...request, recordFirst: true, operations }),
      { ok: false, code: 'invalid_request' },
    )
  }
  const normal = readRecordsCommitRequest({
    ...request,
    recordFirst: false,
    operations: [place],
  })
  assert.ok(normal.ok)
  assert.equal(normal.value.recordFirst, false)
  assert.equal(
    routes['records-commit'].request.safeParse({
      ...request,
      recordFirst: 'true',
    }).success,
    false,
  )
})

test('the optional pending photo IDs are limited to missing IDs on the same page', () => {
  const schema = routes['records-head'].response
  const page = { owner, epoch, high: 0, needPhotoIds: [operation], more: false }
  assert.equal(schema.parse(page).pendingPhotoIds, undefined)
  for (const pendingPhotoIds of [[], [operation]]) {
    assert.deepEqual(
      schema.parse({ ...page, pendingPhotoIds }).pendingPhotoIds,
      pendingPhotoIds,
    )
  }
  for (const pendingPhotoIds of [
    null,
    [epoch],
    ['00000000-0000-7000-8000-000000000002'],
  ]) {
    assert.equal(schema.safeParse({ ...page, pendingPhotoIds }).success, false)
  }
})

test('paired commit checks operation identity, relationship and receipt order', () => {
  const sample = readExamples(examplesDirectory, 'records-commit').find(
    (candidate) => candidate.name === 'save and place commit together',
  )
  assert.ok(sample)
  const request = routes['records-commit'].request.parse(sample.request)
  const response = routes['records-commit'].response.parse(sample.response)
  const [first, second] = request.operations
  assert.ok(first && second)
  const parse = (operations: unknown[]) =>
    readRecordsCommitRequest({ ...request, operations })
  assert.deepEqual(parse([first, first]), {
    ok: false,
    code: 'invalid_request',
  })
  assert.deepEqual(parse([first, { ...second, kind: 'save' }]), {
    ok: false,
    code: 'invalid_request',
  })
  assert.equal(parse([first]).ok, true)
  assert.equal(parse([second]).ok, true)
  const body = JSON.parse(second.body)
  const differentSave = first.op === second.op ? request.owner : second.op
  const different = {
    ...second,
    body: JSON.stringify({
      ...body,
      saveId: differentSave,
      decision: { ...body.decision, saveId: differentSave },
    }),
  }
  assert.deepEqual(parse([first, different]), {
    ok: false,
    code: 'content_mismatch',
    op: first.op,
  })
  const wrongMeal = {
    ...second,
    body: JSON.stringify({
      ...body,
      decision: { ...body.decision, mealId: second.op },
    }),
  }
  assert.deepEqual(parse([first, wrongMeal]), {
    ok: false,
    code: 'content_mismatch',
    op: first.op,
  })
  const otherPlace = '00000000-0000-7000-8000-ffffffffffff'
  const wrongPair = {
    ...second,
    op: otherPlace,
    body: JSON.stringify({
      ...body,
      op: otherPlace,
      decision: { ...body.decision, decisionId: otherPlace },
    }),
  }
  assert.deepEqual(parse([first, wrongPair]), {
    ok: false,
    code: 'content_mismatch',
    op: first.op,
  })
  const save = JSON.parse(first.body)
  save.membership.dayKey = '0000-01-01'
  assert.deepEqual(parse([{ ...first, body: JSON.stringify(save) }]), {
    ok: false,
    code: 'content_mismatch',
    op: first.op,
  })
  assert.equal(
    matchesCommitResults(request, {
      ...response,
      results: [...response.results].reverse(),
    }),
    false,
  )
  assert.equal(
    matchesCommitResults(request, {
      ...response,
      results: response.results.slice(1),
    }),
    false,
  )
  assert.equal(
    routes['records-commit'].request.safeParse({
      ...request,
      operations: [{ ...first, kind: 'voidRemove' }],
    }).success,
    false,
  )
})

/** Opens the current example for written saves and its paired place. */
function writtenCommitFixture() {
  const sample = readExamples(examplesDirectory, 'records-changes').find(
    ({ name }) => name === 'written save and its paired place',
  )
  assert.ok(sample)
  const { owner, epoch, entries } = routes['records-changes'].response.parse(
    sample.response,
  )
  const request = routes['records-commit'].request.parse({
    owner,
    epoch,
    operations: entries.map(({ op, kind, body, digest }) => ({
      op,
      kind,
      body,
      digest,
    })),
  })
  const [write, place] = request.operations
  assert.ok(write && place)
  return {
    request,
    write,
    place,
    body: recordBodies.write.parse(JSON.parse(write.body)),
    placeBody: recordBodies.place.parse(JSON.parse(place.body)),
  }
}

test('written saves bind method, clock, membership and location without changing camera saves', () => {
  const { write, body } = writtenCommitFixture()
  const chosen = { ...body.membership, action: 'add', basis: 'chosen' }
  for (const fields of [
    body,
    { ...body, membership: chosen, location: null },
    {
      ...body,
      item: { ...body.item, clockSource: 'meal' },
      membership: chosen,
      location: null,
    },
  ])
    assert.deepEqual(
      readRecordBody({ ...write, body: JSON.stringify(fields) }, owner),
      {
        ok: true,
        value: fields,
      },
    )
  for (const fields of [
    { ...body, item: { ...body.item, method: 'camera' } },
    { ...body, item: { ...body.item, clockSource: 'capture' } },
    { ...body, item: { ...body.item, clockSource: 'meal' } },
    { ...body, item: { ...body.item, saveId: firstItem } },
    { ...body, membership: { ...body.membership, itemId: secondItem } },
    { ...body, membership: chosen },
    { ...body, location: null },
  ])
    assert.deepEqual(
      readRecordBody({ ...write, body: JSON.stringify(fields) }, owner),
      {
        ok: false,
        reason: 'invalid_body',
      },
    )

  const sample = readExamples(examplesDirectory, 'records-commit').find(
    ({ name }) => name === 'save and place commit together',
  )
  assert.ok(sample)
  const [wire] = routes['records-commit'].request.parse(
    sample.request,
  ).operations
  const save = recordBodies.save.parse(JSON.parse(wire.body))
  for (const fields of [
    { ...save, item: { ...save.item, method: 'written' } },
    { ...save, item: { ...save.item, clockSource: 'opened' } },
    { ...save, item: { ...save.item, clockSource: 'meal' } },
    { ...save, membership: { ...save.membership, basis: 'chosen' } },
  ])
    assert.deepEqual(
      readRecordBody({ ...wire, body: JSON.stringify(fields) }, owner),
      {
        ok: false,
        reason: 'invalid_body',
      },
    )
})

test('written saves preserve future names for a newer reader and enforce canonical text and byte limits', () => {
  const { request, write, body } = writtenCommitFixture()
  for (const name of [null, undefined, { value: null }]) {
    const wire = { ...write, body: JSON.stringify({ ...body, name }) }
    assert.deepEqual(readRecordBody(wire, owner), {
      ok: false,
      reason: 'unknown_kind',
    })
    assert.deepEqual(
      readRecordsCommitRequest({ ...request, operations: [wire] }),
      {
        ok: false,
        code: 'content_mismatch',
        op: wire.op,
      },
    )
  }
  for (const name of [
    {},
    { value: '' },
    { value: '　' },
    { value: ' 名前' },
    { value: '名前なし' },
    { value: '茶\n菓子' },
  ]) {
    const wire = { ...write, body: JSON.stringify({ ...body, name }) }
    assert.deepEqual(readRecordBody(wire, owner), {
      ok: false,
      reason: 'invalid_body',
    })
  }
  const overhead = Buffer.byteLength(
    JSON.stringify({ ...body, name: { value: '' } }),
  )
  const space = recordLimits.operationBytes - overhead
  const name = '茶'.repeat(Math.floor(space / 3)) + 'x'.repeat(space % 3)
  const exact = {
    ...write,
    body: JSON.stringify({ ...body, name: { value: name } }),
  }
  assert.equal(Buffer.byteLength(exact.body), recordLimits.operationBytes)
  assert.ok(readRecordBody(exact, owner).ok)
  const oversized = {
    ...write,
    body: JSON.stringify({ ...body, name: { value: `${name}x` } }),
  }
  assert.deepEqual(readRecordBody(oversized, owner), {
    ok: false,
    reason: 'payload_too_large',
  })
})

test('written commits contain only a write and its matching place, when specified', () => {
  const { request, write, place, body, placeBody } = writtenCommitFixture()
  const alone = {
    ...write,
    body: JSON.stringify({ ...body, pairedPlaceId: null }),
  }
  const sheetPlace = {
    ...place,
    body: JSON.stringify({
      ...placeBody,
      decision: { ...placeBody.decision, surface: 'sheet' },
    }),
  }
  for (const operations of [
    [alone],
    [write, place],
    [place, write],
    [write, sheetPlace],
  ])
    assert.ok(readRecordsCommitRequest({ ...request, operations }).ok)
  for (const operations of [
    [alone, { ...place, kind: 'save' }],
    [alone, alone],
  ])
    assert.deepEqual(readRecordsCommitRequest({ ...request, operations }), {
      ok: false,
      code: 'invalid_request',
    })
  assert.deepEqual(
    readRecordsCommitRequest({ ...request, recordFirst: true }),
    { ok: false, code: 'invalid_request' },
  )
  for (const operations of [
    [write],
    [alone, place],
    ...[
      { ...placeBody, decision: { ...placeBody.decision, mealId: firstItem } },
      {
        ...placeBody,
        saveId: firstItem,
        decision: { ...placeBody.decision, saveId: firstItem },
      },
      { ...placeBody, decision: { ...placeBody.decision, surface: 'camera' } },
      {
        ...placeBody,
        decision: { ...placeBody.decision, surface: 'location' },
      },
    ].map((fields) => [write, { ...place, body: JSON.stringify(fields) }]),
  ])
    assert.deepEqual(readRecordsCommitRequest({ ...request, operations }), {
      ok: false,
      code: 'content_mismatch',
      op: write.op,
    })
})

test('body validation rejects sequence numbers, bad wall dates and missing kept decisions', () => {
  const sample = readExamples(examplesDirectory, 'records-commit').find(
    (candidate) => candidate.name === 'save and place commit together',
  )
  assert.ok(sample)
  const request = routes['records-commit'].request.parse(sample.request)
  const [save, place] = request.operations
  assert.ok(save && place)
  const change = (entry: typeof save, body: unknown) =>
    readRecordBody({ ...entry, body: JSON.stringify(body) }, request.owner)
  const saved = readRecordBody(save, request.owner)
  const placed = readRecordBody(place, request.owner)
  assert.ok(
    saved.ok &&
      saved.value.kind === 'save' &&
      placed.ok &&
      placed.value.kind === 'place',
  )
  assert.deepEqual(
    change(place, {
      ...placed.value,
      decision: { ...placed.value.decision, seq: 7 },
    }),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(
    change(save, {
      ...saved.value,
      item: { ...saved.value.item, wallTime: '2026-02-29T01:02:03' },
    }),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(
    change(save, {
      ...saved.value,
      item: { ...saved.value.item, clockSource: 'future' },
    }),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(
    change(save, {
      ...saved.value,
      membership: {
        ...saved.value.membership,
        choice: 'kept',
        shownDecisionId: placed.value.op,
      },
    }),
    { ok: false, reason: 'invalid_body' },
  )
  assert.deepEqual(
    change(save, {
      ...saved.value,
      photo: { ...saved.value.photo, byteCount: 100_000_001 },
    }),
    { ok: false, reason: 'payload_too_large' },
  )
})

test('request validators distinguish 413 from malformed requests or headers', () => {
  const [prepare] = readExamples(examplesDirectory, 'photos-prepare')
  const request = routes['photos-prepare'].request.parse(prepare?.request)
  assert.equal(
    readPhotosPrepareRequest({ ...request, byteCount: 100_000_000 }).ok,
    true,
  )
  assert.deepEqual(
    readPhotosPrepareRequest({ ...request, byteCount: 100_000_001 }),
    { ok: false, code: 'payload_too_large' },
  )
  assert.deepEqual(readPhotosPrepareRequest({ ...request, byteCount: 'bad' }), {
    ok: false,
    code: 'invalid_request',
  })
  const [commit] = readExamples(examplesDirectory, 'records-commit')
  const cmd = routes['records-commit'].request.parse(commit?.request)
  assert.deepEqual(
    readRecordsCommitRequest({
      ...cmd,
      operations: cmd.operations.map((operation) => ({
        ...operation,
        body: '🐟'.repeat(16385),
      })),
    }),
    { ok: false, code: 'payload_too_large' },
  )
  const [upload] = readExamples(examplesDirectory, 'photos-content')
  const fields = new Headers(upload?.requestHeaders)
  assert.equal(readPhotoTransferHeaders(fields).ok, true)
  fields.set('content-length', '100000001')
  assert.deepEqual(readPhotoTransferHeaders(fields), {
    ok: false,
    code: 'payload_too_large',
  })
  fields.set('content-length', '4')
  fields.delete('x-honome-save-id')
  assert.deepEqual(readPhotoTransferHeaders(fields), {
    ok: false,
    code: 'invalid_request',
  })
})

test('reset needs a canonical epoch and an operation problem needs an operation ID', () => {
  const reset = {
    code: 'sync_reset',
    status: 409,
    title: 'sync reset',
    type: 'urn:honome:error:sync_reset',
  }
  assert.equal(problem.safeParse(reset).success, false)
  assert.equal(
    problem.safeParse({
      ...reset,
      epoch: 'abcdef01-0000-4000-8000-000000000002',
    }).success,
    true,
  )
  assert.equal(
    problem.safeParse({
      ...reset,
      epoch: 'ABCDEF01-0000-4000-8000-000000000002',
    }).success,
    false,
  )
  const conflict = {
    code: 'request_mismatch',
    status: 409,
    title: 'request mismatch',
    type: 'urn:honome:error:request_mismatch',
  }
  assert.equal(recordOperationProblem.safeParse(conflict).success, false)
  assert.equal(
    recordOperationProblem.safeParse({ ...conflict, op: operation }).success,
    true,
  )
  assert.equal(problem.safeParse(conflict).success, true)
})
