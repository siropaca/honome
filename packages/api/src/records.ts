import * as z from 'zod'
import { buildNumber } from './errors.ts'

/** Transport limits shared by the endpoint and its clients. */
export const recordLimits = {
  operationBytes: 64 * 1024,
  pageBytes: 512 * 1024,
  photosPerHead: 64,
  operationsPerCommit: 2,
  photoBytes: 100_000_000,
  usageEventsPerRequest: 50,
} as const

// Keep canonical wire IDs as strings on Swift too, since UUID encodes in uppercase.
const uuid4 = z
  .string()
  .regex(
    /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
  )
const uuid7 = z
  .string()
  .regex(
    /^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
  )
const sequence = z.int().nonnegative()
const digest = z.string().regex(/^[0-9a-f]{64}$/)
const bytes = z.int().min(1).max(recordLimits.photoBytes)
const mediaType = z.enum(['image/heic', 'image/jpeg'])
const instant = z.iso
  .datetime({ precision: 3 })
  .refine((value) => !value.startsWith('0000-'))
const offset = z.int().min(-840).max(840).nullable()
const common = { owner: uuid4, epoch: uuid4 }
const snapshot = { ...common, high: sequence }
const photoKey = { photoId: uuid7, saveId: uuid7 }

export const recordsHeadRequest = z
  .strictObject({
    owner: uuid4,
    epoch: uuid4.optional(),
    cursor: sequence,
    anchor: uuid7.nullable(),
    afterPhotoId: uuid7.optional(),
  })
  .refine(
    (value) =>
      (value.cursor === 0) === (value.anchor === null) &&
      (value.epoch !== undefined ||
        (value.cursor === 0 && value.afterPhotoId === undefined)),
  )
export const recordsHeadResponse = z.looseObject({
  ...snapshot,
  needPhotoIds: z.array(uuid7).max(recordLimits.photosPerHead),
  more: z.boolean(),
})

export const recordsChangesRequest = z
  .strictObject({
    ...common,
    after: sequence,
    anchor: uuid7.nullable(),
    through: sequence,
  })
  .refine(
    (value) =>
      (value.after === 0) === (value.anchor === null) &&
      value.through >= value.after,
  )

/** The receiving envelope stays readable even when its body has a newer operation type. */
export const recordEntry = z
  .looseObject({
    seq: sequence.min(1),
    op: uuid7,
    kind: z.string().min(1),
    body: z.string().nullable(),
    digest: digest.nullable(),
  })
  .refine((value) =>
    value.kind === 'purged'
      ? value.body === null && value.digest === null
      : value.body !== null && value.digest !== null,
  )
export const recordsChangesResponse = z.looseObject({
  ...snapshot,
  entries: z.array(recordEntry),
  more: z.boolean(),
})

const kinds = ['save', 'place', 'locate', 'roll', 'remove'] as const
/** A command with the exact UTF-8 body that must also appear in the change log. */
export const recordOperationRequest = z.strictObject({
  op: uuid7,
  kind: z.enum(kinds),
  body: z
    .string()
    .min(1)
    .refine(
      (value) =>
        new TextEncoder().encode(value).length <= recordLimits.operationBytes,
    ),
  digest,
})
export const recordsCommitRequest = z.strictObject({
  ...common,
  operations: z
    .array(recordOperationRequest)
    .min(1)
    .max(recordLimits.operationsPerCommit),
})

/** Receipt for one operation, including recoverable outcomes that consume no sequence. */
export const recordCommitResult = z
  .looseObject({
    op: uuid7,
    result: z.enum([
      'committed',
      'purged',
      'voidRemove',
      'alreadySaved',
      'needPhoto',
      'emptyMeal',
    ]),
    entry: recordEntry.nullable(),
    photoId: uuid7.nullable(),
  })
  .refine((value) => {
    switch (value.result) {
      case 'needPhoto':
        return value.entry === null && value.photoId !== null
      case 'emptyMeal':
        return value.entry === null && value.photoId === null
      case 'alreadySaved':
        return value.entry?.kind === 'save' && value.photoId === null
      default:
        return (
          value.entry !== null &&
          value.entry.op === value.op &&
          value.photoId === null
        )
    }
  })
export const recordsCommitResponse = z.looseObject({
  ...snapshot,
  results: z
    .array(recordCommitResult)
    .min(1)
    .max(recordLimits.operationsPerCommit),
})

export const photosPrepareRequest = z.strictObject({
  ...common,
  ...photoKey,
  itemId: uuid7,
  sha256: digest,
  byteCount: bytes,
  mediaType,
})
export const photosPrepareResponse = z.looseObject({
  ...snapshot,
  state: z.enum(['ready', 'upload']),
})
export const photosReadRequest = z.strictObject({ ...common, photoId: uuid7 })

const usageEventShape = {
  eventId: uuid7,
  name: z.enum([
    'appOpen',
    'cameraOpen',
    'shutter',
    'save',
    'retake',
    'placeChange',
    'remove',
    'download',
    'permission',
  ]),
  occurredAt: instant,
  detail: z
    .enum(['shop', 'home', 'region', 'camera', 'location', 'photoLibraryAdd'])
    .nullable(),
  answer: z.enum(['allowed', 'denied', 'restricted', 'reduced']).nullable(),
  build: buildNumber,
}
export const usageEvent = z.strictObject(usageEventShape).refine((value) => {
  if (value.name === 'permission') {
    return (
      value.answer !== null &&
      (value.detail === 'camera' ||
        value.detail === 'location' ||
        value.detail === 'photoLibraryAdd') &&
      (value.answer !== 'reduced' || value.detail === 'location')
    )
  }
  return (
    value.answer === null &&
    (value.detail === null ||
      (value.name === 'placeChange' &&
        (value.detail === 'shop' ||
          value.detail === 'home' ||
          value.detail === 'region')))
  )
})
export const usageEventsRequest = z.strictObject({
  ...common,
  events: z
    .array(z.strictObject(usageEventShape))
    .min(1)
    .max(recordLimits.usageEventsPerRequest),
})
/** Server-side envelope lets each event be accepted or rejected independently. */
export const usageEventsEnvelope = z.strictObject({
  ...common,
  events: z.array(z.json()).min(1).max(recordLimits.usageEventsPerRequest),
})
export const usageEventsResponse = z.looseObject({
  ...snapshot,
  accepted: z.array(uuid7).max(recordLimits.usageEventsPerRequest),
  rejected: z.array(uuid7).max(recordLimits.usageEventsPerRequest),
})

const capture = {
  at: instant,
  offsetMin: offset,
  zone: z.string().min(1).nullable(),
  clockSource: z.enum(['capture', 'exif', 'file']),
  wallTime: z
    .string()
    .regex(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?$/)
    .nullable(),
}
const position = z
  .looseObject({
    lat: z.number().min(-90).max(90),
    lon: z.number().min(-180).max(180),
    accuracyM: z.number().nonnegative().nullable(),
    measuredAt: instant.nullable(),
    source: z.enum(['device', 'photo']),
    reduced: z.boolean(),
  })
  .refine((value) => value.source !== 'device' || value.measuredAt !== null)
const region = z.looseObject({
  datasetYear: z.int().min(1).max(9999),
  areaCode: z.string().regex(/^[0-9]+$/),
  level: z.enum(['town', 'group', 'municipality']),
  originalName: z.string().min(1),
  label: z.string().min(1),
  dictionaryVersion: z.string().min(1),
})
const item = z.looseObject({
  ...capture,
  itemId: uuid7,
  saveId: uuid7,
  savedAt: instant,
  method: z.literal('camera'),
  platform: z.literal('ios'),
  appVersion: z.string().min(1),
  build: buildNumber,
  installId: uuid4,
})
const photo = z.looseObject({
  ...capture,
  photoId: uuid7,
  sha256: digest,
  byteCount: bytes,
  mediaType,
  pixelW: z.int().min(1),
  pixelH: z.int().min(1),
  orientation: z.int().min(1).max(8),
})
const link = z.looseObject({
  itemId: uuid7,
  photoId: uuid7,
  saveId: uuid7,
  ordinal: z.int().nonnegative(),
})
const membership = z.looseObject({
  itemId: uuid7,
  op: uuid7,
  mealId: uuid7,
  saveId: uuid7,
  action: z.enum(['new', 'add']),
  basis: z.enum(['automatic', 'switchNew', 'switchJoin', 'otherPlace']),
  rule: z.int().min(1),
  dayKey: z.iso.date().nullable(),
  shownDecisionId: uuid7.nullable(),
  choice: z.enum(['selected', 'automatic', 'kept']),
  decidedAt: instant,
})
const location = z
  .looseObject({
    itemId: uuid7,
    op: uuid7,
    saveId: uuid7,
    state: z.enum(['pending', 'fixed', 'denied', 'unavailable']),
    position: position.nullable(),
    region: region.nullable(),
    resolvedAt: instant.nullable(),
  })
  .refine((value) => value.state !== 'fixed' || value.position !== null)
const shop = z.looseObject({
  shopId: uuid7,
  name: z
    .string()
    .min(1)
    .max(256)
    .refine(
      (value) =>
        value === value.trim() &&
        !value.includes(String.fromCharCode(0)) &&
        !/[\n\r\u2028\u2029]/u.test(value),
    ),
  createdAt: instant,
  createdOp: uuid7,
  saveId: uuid7.nullable(),
  position: position.nullable(),
})
const decision = z
  .looseObject({
    decisionId: uuid7,
    mealId: uuid7,
    saveId: uuid7.nullable(),
    kind: z.enum(['shop', 'home', 'region', 'none']),
    shopId: uuid7.nullable(),
    region: region.nullable(),
    origin: z.enum(['user', 'auto']),
    surface: z.enum(['camera', 'preview', 'sheet', 'location']),
    selectedAt: instant,
    previousId: uuid7.nullable(),
    depth: z.int().nonnegative(),
    seq: sequence.min(1).nullable(),
  })
  .refine(
    (value) =>
      (value.kind === 'shop') === (value.shopId !== null) &&
      (value.kind === 'region') === (value.region !== null) &&
      (value.origin === 'auto'
        ? value.kind === 'region' &&
          value.depth === 0 &&
          value.previousId === null
        : value.previousId === null
          ? value.depth === 1
          : value.depth >= 1),
  )
const recordBody = { owner: uuid4, op: uuid7, changedAt: instant }

export const saveRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('save'),
    saveId: uuid7,
    item,
    photo,
    link,
    membership,
    location,
    pairedPlaceId: uuid7.nullable(),
    shownDecision: decision.nullable(),
    shownShop: shop.nullable(),
  })
  .refine(
    (value) =>
      value.op === value.saveId &&
      [
        value.item.saveId,
        value.link.saveId,
        value.membership.saveId,
        value.location.saveId,
      ].every((id) => id === value.saveId) &&
      [value.link.itemId, value.membership.itemId, value.location.itemId].every(
        (id) => id === value.item.itemId,
      ) &&
      value.location.op === value.op &&
      value.membership.op === value.op &&
      value.link.photoId === value.photo.photoId &&
      (value.shownDecision === null
        ? value.shownShop === null
        : value.shownDecision.mealId === value.membership.mealId &&
          value.shownDecision.decisionId === value.membership.shownDecisionId &&
          value.shownDecision.shopId === (value.shownShop?.shopId ?? null)),
  )
export const placeRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('place'),
    saveId: uuid7.nullable(),
    decision,
    shop: shop.nullable(),
  })
  .refine(
    (value) =>
      value.op === value.decision.decisionId &&
      value.saveId === value.decision.saveId &&
      value.decision.shopId === (value.shop?.shopId ?? null),
  )
export const locateRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('locate'),
    itemId: uuid7,
    saveId: uuid7,
    location,
    pairedPlaceId: uuid7.nullable(),
  })
  .refine(
    (value) =>
      value.itemId === value.location.itemId &&
      value.saveId === value.location.saveId &&
      value.op === value.location.op &&
      value.location.state !== 'pending',
  )
export const rollRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('roll'),
    ...photoKey,
    installId: uuid4,
    state: z.enum(['written', 'denied', 'failed']),
    localId: z.string().min(1).nullable(),
    cloudId: z.string().min(1).nullable(),
    finishedAt: instant,
  })
  .refine(
    (value) =>
      (value.state === 'written') === (value.localId !== null) &&
      value.cloudId === null,
  )
export const removeRecordBody = z.looseObject({
  ...recordBody,
  kind: z.literal('remove'),
  itemId: uuid7,
  removedAt: instant,
  photoId: uuid7.nullable(),
})

/** Decoders for individual known changes, independently from the surrounding page. */
export const recordBodies = {
  save: saveRecordBody,
  place: placeRecordBody,
  locate: locateRecordBody,
  roll: rollRecordBody,
  remove: removeRecordBody,
} as const
export type RecordEntry = z.infer<typeof recordEntry>
export type RecordOperationRequest = z.infer<typeof recordOperationRequest>
export type RecordBody = z.infer<
  (typeof recordBodies)[keyof typeof recordBodies]
>

/** Rejects repeated object keys, including escaped spellings of the same name. */
function uniqueKeys(text: string): boolean {
  const stack: Array<Set<string> | null> = []
  const tokens = text.matchAll(/"(?:[^"\\]|\\.)*"\s*:?|[{}[\]]/gs)
  for (const [token] of tokens) {
    if (token === '{') stack.push(new Set())
    else if (token === '[') stack.push(null)
    else if (token === '}' || token === ']') stack.pop()
    else if (token.endsWith(':')) {
      const key: string = JSON.parse(token.slice(0, -1))
      const keys = stack.at(-1)
      if (!keys || keys.has(key)) return false
      keys.add(key)
    }
  }
  return true
}

/** Reads one operation without rewriting its original bytes. Undefined means it stays pending. */
export function readRecordBody(
  envelope: Pick<RecordEntry, 'op' | 'kind' | 'body'>,
  owner: string,
): RecordBody | undefined {
  const { kind, body } = envelope
  if (
    body === null ||
    !Object.hasOwn(recordBodies, kind) ||
    new TextEncoder().encode(body).length > recordLimits.operationBytes
  )
    return undefined
  try {
    const value: unknown = JSON.parse(body)
    if (!uniqueKeys(body)) return undefined
    const decoded =
      recordBodies[kind as keyof typeof recordBodies].safeParse(value)
    if (
      !decoded.success ||
      decoded.data.op !== envelope.op ||
      decoded.data.owner !== owner
    )
      return undefined
    return decoded.data
  } catch (error) {
    if (error instanceof SyntaxError) return undefined
    throw error
  }
}
