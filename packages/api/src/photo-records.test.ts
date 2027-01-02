import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { test } from 'node:test'
import { examplesDirectory, readExamples } from './examples.ts'
import {
  isPhotoRecordKind,
  photoRecord,
  type RecordOperationRequest,
  readRecordBody,
  readRecordsCommitRequest,
  recordBodies,
  routes,
  usageEvent,
} from './index.ts'

const pageExample = readExamples(examplesDirectory, 'records-changes').find(
  ({ name }) =>
    name === 'picked photos, paired place, attachments and pair names',
)
assert.ok(pageExample)
const page = routes['records-changes'].response.parse(pageExample.response)
const { owner, epoch } = page
const picks = page.entries
  .filter(({ kind }) => kind === 'pick')
  .map(({ body }) => recordBodies.pick.parse(JSON.parse(body ?? 'null')))
const attachments = page.entries
  .filter(({ kind }) => kind === 'attach')
  .map(({ body }) => recordBodies.attach.parse(JSON.parse(body ?? 'null')))
const pairedPlace = page.entries.find(({ kind }) => kind === 'place')
const place = recordBodies.place.parse(JSON.parse(pairedPlace?.body ?? 'null'))

/** Encodes an operation without changing its original fields. */
function command<
  T extends { op: string; kind: RecordOperationRequest['kind'] },
>(value: T) {
  const body = JSON.stringify(value)
  return {
    op: value.op,
    kind: value.kind,
    body,
    digest: createHash('sha256').update(body).digest('hex'),
  }
}

test('the shared reader exposes the photo, operation, item and producing install', () => {
  const sample = readExamples(examplesDirectory, 'records-commit').find(
    ({ name }) => name === 'save and place commit together',
  )
  const result = readRecordsCommitRequest(sample?.request)
  assert.ok(result.ok)
  const [save] = result.bodies
  const [pick] = picks
  const [attach] = attachments
  assert.ok(save?.kind === 'save' && pick && attach)
  for (const body of [save, pick, attach]) {
    assert.ok(isPhotoRecordKind(body.kind))
    assert.deepEqual(photoRecord(body), {
      op: body.op,
      saveId: body.op,
      itemId: body.kind === 'attach' ? body.itemId : body.item.itemId,
      installId:
        body.kind === 'save' ? body.item.installId : body.source.installId,
      photo: body.photo,
    })
  }
  assert.ok(!Object.hasOwn(save.photo, 'saveId'))
  assert.equal(
    recordBodies.save.safeParse({
      ...save,
      photo: { ...save.photo, mediaType: 'image/png' },
    }).success,
    false,
  )
  assert.equal(
    recordBodies.save.safeParse({
      ...save,
      link: { ...save.link, saveId: place.op },
    }).success,
    false,
  )
})

test('pick examples cover all six item and photo clock rows and each membership basis', () => {
  assert.deepEqual(
    picks.map(({ photo, item }) => [
      photo.clockSource,
      photo.at !== null,
      photo.offsetMin !== null,
      photo.wallTime !== null,
      item.clockSource,
      item.offsetMin !== null,
      item.wallTime !== null,
    ]),
    [
      ['exif', true, true, true, 'exif', true, true],
      ['exif', false, false, true, 'exif', false, true],
      ['unknown', false, false, false, 'opened', true, false],
      ['exif', true, true, true, 'opened', true, false],
      ['exif', true, true, true, 'meal', false, true],
      ['exif', false, false, true, 'opened', true, false],
      ['exif', true, true, true, 'exif', true, true],
    ],
  )
  assert.deepEqual(
    [...new Set(picks.map(({ membership }) => membership.basis))].sort(),
    ['automatic', 'chosen', 'merged', 'moved', 'split'],
  )
  const past = picks.filter(({ membership }) => !membership.countsAsLatest)
  assert.deepEqual(
    past.map(({ item }) => item.clockSource),
    ['meal', 'exif'],
  )
  assert.equal(past[0].location.state, 'fixed')
  assert.deepEqual(
    attachments.map(({ photo }) => [photo.clockSource, photo.at !== null]),
    [
      ['unknown', false],
      ['exif', true],
      ['exif', false],
    ],
  )
  for (const entry of page.entries)
    assert.equal(
      createHash('sha256')
        .update(entry.body ?? '')
        .digest('hex'),
      entry.digest,
    )
})

test('pick and attach reject substituted photo times and foreign photo operation IDs', () => {
  const dated = picks[0]
  const undated = picks[2]
  for (const body of [dated, undated, ...attachments]) {
    const schema = recordBodies[body.kind]
    const { photo } = body
    for (const fields of [
      { saveId: place.op },
      { at: undefined },
      { clockSource: 'capture' },
      {
        clockSource: 'unknown',
        at: dated.photo.at,
        offsetMin: null,
        wallTime: null,
      },
      { clockSource: 'unknown', at: null, offsetMin: 0, wallTime: null },
      {
        clockSource: 'unknown',
        at: null,
        offsetMin: null,
        wallTime: dated.photo.wallTime,
      },
      { clockSource: 'exif', wallTime: null },
      {
        clockSource: 'exif',
        at: null,
        offsetMin: 0,
        wallTime: dated.photo.wallTime,
      },
      {
        clockSource: 'exif',
        at: dated.photo.at,
        offsetMin: null,
        wallTime: dated.photo.wallTime,
      },
      {
        clockSource: 'exif',
        at: dated.photo.at,
        offsetMin: 0,
        wallTime: dated.photo.wallTime,
      },
    ]) {
      assert.equal(
        schema.safeParse({ ...body, photo: { ...photo, ...fields } }).success,
        false,
      )
    }
    assert.deepEqual(
      readRecordBody(
        command({ ...body, photo: { ...photo, byteCount: 100_000_001 } }),
        owner,
      ),
      { ok: false, reason: 'payload_too_large' },
    )
  }
  for (const shape of [
    { ...dated.item, at: null },
    { ...dated.item, at: undated.item.at },
    { ...dated.item, offsetMin: null },
    { ...dated.item, wallTime: null },
    { ...dated.item, clockSource: 'meal' },
    { ...dated.item, method: 'camera' },
    { ...undated.item, offsetMin: null },
    { ...undated.item, wallTime: dated.item.wallTime },
    { ...undated.item, clockSource: 'exif' },
  ]) {
    const record = shape.itemId === dated.item.itemId ? dated : undated
    assert.equal(
      recordBodies.pick.safeParse({ ...record, item: shape }).success,
      false,
    )
  }
})

test('the pick binds its related fields, and only photo positions and paired conversions are valid', () => {
  const [pick, converted, undated] = picks
  const [, locatedAttach] = attachments
  assert.ok(pick.location.position && locatedAttach.photoLocation.position)
  for (const body of [
    { ...pick, item: { ...pick.item, saveId: place.op } },
    { ...pick, name: undefined },
    { ...pick, name: { value: ' padded ' } },
    { ...pick, membership: { ...pick.membership, itemId: place.op } },
    { ...pick, membership: { ...pick.membership, op: place.op } },
    { ...pick, membership: { ...pick.membership, countsAsLatest: undefined } },
    { ...pick, membership: { ...pick.membership, basis: 'switchNew' } },
    { ...pick, location: { ...pick.location, saveId: place.op } },
    { ...pick, location: { ...pick.location, state: 'pending' } },
    { ...pick, location: { ...pick.location, state: 'unavailable' } },
    {
      ...pick,
      location: {
        ...pick.location,
        position: { ...pick.location.position, source: 'device' },
      },
    },
    { ...pick, source: { ...pick.source, localId: '' } },
    {
      ...converted,
      source: { ...converted.source, originalSha256: undefined },
    },
    { ...converted, source: { ...converted.source, originalType: undefined } },
    { ...undated, source: { ...undated.source, localId: undefined } },
  ]) {
    assert.equal(recordBodies.pick.safeParse(body).success, false)
  }
  assert.equal(
    recordBodies.attach.safeParse({
      ...locatedAttach,
      photoLocation: { ...locatedAttach.photoLocation, position: null },
    }).success,
    false,
  )
})

test('commit accepts solo photo records and only pairs picks with their own place', () => {
  const [paired, solo] = picks
  const [attach] = attachments
  for (const operations of [
    [command(solo)],
    [command(attach)],
    [command(paired), command(place)],
    [command(place), command(paired)],
  ]) {
    for (const recordFirst of [undefined, false, true])
      assert.ok(
        readRecordsCommitRequest({ owner, epoch, recordFirst, operations }).ok,
      )
  }
  for (const operations of [
    [command(paired)],
    [command({ ...paired, pairedPlaceId: null }), command(place)],
    [command({ ...paired, pairedPlaceId: solo.op }), command(place)],
    [
      command(paired),
      command({
        ...place,
        saveId: solo.op,
        decision: { ...place.decision, saveId: solo.op },
      }),
    ],
    [
      command(paired),
      command({
        ...place,
        decision: { ...place.decision, mealId: solo.item.itemId },
      }),
    ],
  ]) {
    assert.deepEqual(readRecordsCommitRequest({ owner, epoch, operations }), {
      ok: false,
      code: 'content_mismatch',
      op: paired.op,
    })
  }
  for (const operations of [
    [command(attach), command(place)],
    [command(attach), command(solo)],
    [command(paired), command(place), command(attach)],
  ]) {
    assert.deepEqual(
      readRecordsCommitRequest({ owner, epoch, recordFirst: true, operations }),
      { ok: false, code: 'invalid_request' },
    )
  }
})

test('pickSave carries only the three specified detail values and no record data', () => {
  const example = readExamples(examplesDirectory, 'usage-events').find(
    ({ name }) => name === 'photo selection usage without record contents',
  )
  const { events } = routes['usage-events'].request.parse(example?.request)
  assert.deepEqual(
    events.map(({ detail }) => detail),
    [null, 'added', 'attached'],
  )
  for (const event of events) {
    assert.ok(usageEvent.safeParse(event).success)
    for (const fields of [
      { detail: 'shop' },
      { detail: 2 },
      { answer: 'allowed' },
      { photoCount: 1 },
      { photoId: place.op },
      { itemName: 'fixture' },
      { name: 'save', detail: 'attached' },
    ]) {
      const invalid = { ...event, ...fields }
      assert.equal(usageEvent.safeParse(invalid).success, false)
      assert.equal(
        routes['usage-events'].request.safeParse({
          owner,
          epoch,
          events: [invalid],
        }).success,
        false,
      )
    }
  }
})
