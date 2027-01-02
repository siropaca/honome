import * as z from 'zod'
import { buildNumber } from './errors.ts'
import { recordUUID4 as uuid4, recordUUID7 as uuid7 } from './recordIds.ts'

/** Transport limits shared by the endpoint and its clients. */
export const recordLimits = {
  operationBytes: 64 * 1024,
  pageBytes: 512 * 1024,
  photosPerHead: 64,
  operationsPerCommit: 2,
  photoBytes: 100_000_000,
  usageEventsPerRequest: 50,
} as const

const sequence = z.int().nonnegative()
const digest = z.string().regex(/^[0-9a-f]{64}$/)
const bytes = z.int().min(1).max(recordLimits.photoBytes)
const cameraPhotoMediaType = z.enum(['image/heic', 'image/jpeg'])
export const photoMediaType = z.enum([
  ...cameraPhotoMediaType.options,
  'image/png',
])
const instant = z.iso
  .datetime({ precision: 3 })
  .refine((value) => !value.startsWith('0000-'))
const offsetMinutes = z.int().min(-840).max(840)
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
export const recordsHeadResponse = z
  .looseObject({
    ...snapshot,
    needPhotoIds: z.array(uuid7).max(recordLimits.photosPerHead),
    pendingPhotoIds: z.array(uuid7).max(recordLimits.photosPerHead).optional(),
    more: z.boolean(),
  })
  .refine(
    ({ needPhotoIds, pendingPhotoIds }) =>
      pendingPhotoIds?.every((id) => needPhotoIds.includes(id)) ?? true,
  )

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
export const recordsChangesResponse = z
  .looseObject({
    ...snapshot,
    entries: z.array(recordEntry),
    more: z.boolean(),
  })
  .refine(({ entries, more }) => !more || entries.length > 0)

/** Operations that carry one original photo. */
export const photoRecordKinds = ['save', 'pick', 'attach'] as const
type PhotoRecordKind = (typeof photoRecordKinds)[number]

/** Identifies photo operations in an envelope before reading the body. */
export function isPhotoRecordKind(kind: string): kind is PhotoRecordKind {
  return photoRecordKinds.some((photoKind) => photoKind === kind)
}

export const outboundRecordKinds = [
  ...photoRecordKinds,
  'write',
  'place',
  'locate',
  'roll',
  'remove',
  'edit',
  'mealMemo',
  'arrange',
] as const
const encoder = new TextEncoder()
/** A command with the exact UTF-8 body that must also appear in the change log. */
export const recordOperationRequest = z.strictObject({
  op: uuid7,
  kind: z.enum(outboundRecordKinds),
  body: z
    .string()
    .min(1)
    .refine(
      (value) => encoder.encode(value).length <= recordLimits.operationBytes,
    ),
  digest,
})

const pairedPlaceKinds = ['save', 'write', 'locate', 'pick'] as const

/** Identifies the operations that can commit with a paired place. */
function canPairPlace<T extends { kind: string }>(
  operation: T,
): operation is T & { kind: (typeof pairedPlaceKinds)[number] } {
  return pairedPlaceKinds.some((kind) => kind === operation.kind)
}

export const recordsCommitRequest = z
  .strictObject({
    ...common,
    recordFirst: z.boolean().optional(),
    operations: z
      .array(recordOperationRequest)
      .min(1)
      .max(recordLimits.operationsPerCommit),
  })
  .refine(({ recordFirst, operations }) => {
    if (recordFirst && !operations.some(({ kind }) => isPhotoRecordKind(kind)))
      return false
    const [first, second] = operations
    return (
      !first ||
      !second ||
      (first.op !== second.op &&
        ((first.kind === 'place' && canPairPlace(second)) ||
          (second.kind === 'place' && canPairPlace(first))))
    )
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
      'removed',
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
      case 'removed':
        return value.entry?.kind === 'remove' && value.photoId === null
      case 'purged':
      case 'voidRemove':
        return (
          value.entry?.kind === value.result &&
          value.entry.op === value.op &&
          value.photoId === null
        )
      case 'committed':
        return (
          value.entry !== null &&
          value.entry.op === value.op &&
          value.photoId === null &&
          outboundRecordKinds.some((kind) => kind === value.entry?.kind)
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
  mediaType: photoMediaType,
})
export const photosPrepareResponse = z.looseObject({
  ...snapshot,
  state: z.enum(['ready', 'upload']),
  verifiedLive: z.boolean().optional(),
})
const mealQuestionStateFields = {
  askedAt: instant,
  offsetMin: offsetMinutes,
  endedAt: instant.nullable(),
  reason: z.enum(['opened', 'answered', 'dayChanged']).nullable(),
}
const hasPairedQuestionEnd = ({
  endedAt,
  reason,
}: {
  endedAt: string | null
  reason: string | null
}) => (endedAt === null) === (reason === null)
const mealsPerQuestionRequest = 32
const questionMeals = <Entry extends z.ZodType<{ mealId: string }>>(
  entry: Entry,
) =>
  z
    .array(entry)
    .min(1)
    .max(mealsPerQuestionRequest)
    .refine(
      (meals) =>
        new Set(meals.map(({ mealId }) => mealId)).size === meals.length,
    )

export const recordsQuestionsRequest = z.strictObject({
  ...common,
  meals: questionMeals(
    z.strictObject({
      mealId: uuid7,
      state: z
        .strictObject(mealQuestionStateFields)
        .refine(hasPairedQuestionEnd)
        .optional(),
    }),
  ),
})
export const recordsQuestionsResponse = z.looseObject({
  ...common,
  meals: questionMeals(
    z.looseObject({
      mealId: uuid7,
      state: z
        .looseObject(mealQuestionStateFields)
        .refine(hasPairedQuestionEnd)
        .nullable(),
    }),
  ),
})
export const photoPreviewSize = 512
export const photosReadRequest = z.strictObject({
  ...common,
  photoId: uuid7,
  size: z.int().min(photoPreviewSize).max(photoPreviewSize).optional(),
})

const usageEventShape = {
  eventId: uuid7,
  name: z.enum([
    'appOpen',
    'cameraOpen',
    'shutter',
    'save',
    'writeSave',
    'pickSave',
    'retake',
    'placeChange',
    'remove',
    'download',
    'permission',
    'nameSet',
    'feelingSet',
    'feelingCleared',
    'mealReview',
    'monthJump',
    'mealMemoSet',
    'mealMemoCleared',
    'mealSplit',
    'dishMove',
    'mealMerge',
    'dishPair',
    'dishApart',
    'askShown',
    'askOpened',
    'askAnswered',
  ]),
  occurredAt: instant,
  detail: z
    .enum([
      'added',
      'attached',
      'shop',
      'home',
      'region',
      'camera',
      'location',
      'photoLibraryAdd',
      'card',
      'underPhoto',
      'reviewPhoto',
      'askedPhoto',
      'askedCard',
    ])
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
      (value.name === 'writeSave' && value.detail === 'added') ||
      (value.name === 'pickSave' &&
        (value.detail === 'added' || value.detail === 'attached')) ||
      (value.name === 'placeChange' &&
        (value.detail === 'shop' ||
          value.detail === 'home' ||
          value.detail === 'region')) ||
      ((value.name === 'feelingSet' || value.name === 'feelingCleared') &&
        (value.detail === 'card' ||
          value.detail === 'underPhoto' ||
          value.detail === 'reviewPhoto' ||
          value.detail === 'askedPhoto' ||
          value.detail === 'askedCard')))
  )
})
export const usageEventsRequest = z.strictObject({
  ...common,
  events: z.array(usageEvent).min(1).max(recordLimits.usageEventsPerRequest),
})
/** Keeps each raw event intact for independent validation, including reserved keys. */
export const usageEventsEnvelope = z.strictObject({
  ...common,
  events: z.array(z.unknown()).min(1).max(recordLimits.usageEventsPerRequest),
})
export const usageEventsResponse = z.looseObject({
  ...snapshot,
  accepted: z.array(uuid7).max(recordLimits.usageEventsPerRequest),
  rejected: z.array(uuid7).max(recordLimits.usageEventsPerRequest),
})

const localTime = z.iso.datetime({ local: true })
const capture = {
  at: instant,
  offsetMin: offsetMinutes.nullable(),
  zone: z
    .string()
    .min(1)
    .refine((name) =>
      /^[A-Za-z][A-Za-z0-9._+-]*(?:\/[A-Za-z0-9_+-][A-Za-z0-9._+-]*)*$/.test(
        name,
      ),
    )
    .nullable(),
  clockSource: z.enum(['capture', 'exif', 'file']),
  wallTime: z
    .string()
    .regex(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?$/)
    .refine(
      (value) =>
        !value.startsWith('0000-') && localTime.safeParse(value).success,
    )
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
  mediaType: cameraPhotoMediaType,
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
const membershipBases = [
  'automatic',
  'switchNew',
  'switchJoin',
  'otherPlace',
] as const
const membership = z.looseObject({
  itemId: uuid7,
  op: uuid7,
  mealId: uuid7,
  saveId: uuid7,
  action: z.enum(['new', 'add']),
  basis: z.enum(membershipBases),
  rule: z.int().min(1),
  dayKey: z.iso
    .date()
    .refine((value) => !value.startsWith('0000-'))
    .nullable(),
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
  })
  .refine(
    (value) =>
      !Object.hasOwn(value, 'seq') &&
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
const savePlaceFields = {
  pairedPlaceId: uuid7.nullable(),
  shownDecision: decision.nullable(),
  shownShop: shop.nullable(),
}

type CreationRelations = {
  op: string
  saveId: string
  item: Pick<z.infer<typeof item>, 'itemId' | 'saveId'>
  membership: Pick<z.infer<typeof membership>, 'itemId' | 'op' | 'saveId'>
  location: Pick<z.infer<typeof location>, 'itemId' | 'op' | 'saveId'> | null
}

/** Binds a new item, membership and location to one operation. */
function validCreationRelations({
  op,
  saveId,
  item,
  membership,
  location,
}: CreationRelations): boolean {
  return (
    [op, item.saveId, membership.saveId, membership.op].every(
      (id) => id === saveId,
    ) &&
    membership.itemId === item.itemId &&
    (location === null ||
      (location.itemId === item.itemId &&
        location.op === op &&
        location.saveId === saveId))
  )
}

type SaveRelations = CreationRelations &
  z.infer<z.ZodObject<typeof savePlaceFields>> & {
    membership: Pick<
      z.infer<typeof membership>,
      'mealId' | 'choice' | 'shownDecisionId'
    >
  }

/** Keeps the shown place bound to the save's membership. */
function validSaveRelations(value: SaveRelations): boolean {
  const { membership, shownDecision, shownShop } = value
  return (
    validCreationRelations(value) &&
    (shownDecision === null
      ? shownShop === null &&
        (membership.choice !== 'kept' || membership.shownDecisionId === null)
      : shownDecision.mealId === membership.mealId &&
        shownDecision.decisionId === membership.shownDecisionId &&
        shownDecision.shopId === (shownShop?.shopId ?? null))
  )
}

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
    ...savePlaceFields,
  })
  .refine(
    (value) =>
      validSaveRelations(value) &&
      photoRecord(value).saveId === value.op &&
      value.link.itemId === value.item.itemId &&
      value.link.photoId === value.photo.photoId,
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
  leadId: uuid7.optional(),
})

/** Rejects characters that cannot be kept as the same UTF-8 text. */
function validString(value: string): boolean {
  return (
    !value.includes(String.fromCharCode(0)) && !/\p{Surrogate}/u.test(value)
  )
}

const editText = z.string().min(1).refine(validString)
const recordName = z.looseObject({
  value: editText
    .refine(
      (value) =>
        value === value.trim() &&
        value !== '名前なし' &&
        !/[\n\r\u2028\u2029]/u.test(value),
    )
    .nullable(),
})
const memoValue = editText
  .refine((value) => !/[\r\u2028\u2029]/u.test(value))
  .nullable()

/** Describes a written item, including the nullable name reserved for future clients. */
export const writeRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('write'),
    saveId: uuid7,
    item: item.extend({
      method: z.literal('written'),
      clockSource: z.enum(['opened', 'meal']),
    }),
    name: recordName.nullable(),
    membership: membership.extend({
      basis: z.enum([...membershipBases, 'chosen']),
    }),
    location: location.nullable(),
    ...savePlaceFields,
  })
  .refine((value) => {
    const chosen = value.membership.basis === 'chosen'
    return (
      chosen === (value.location === null) &&
      (value.item.clockSource !== 'meal' || chosen) &&
      validSaveRelations(value)
    )
  })

const selectedPhoto = photo
  .extend({
    saveId: uuid7,
    at: instant.nullable(),
    mediaType: photoMediaType,
    clockSource: z.enum(['exif', 'unknown']),
  })
  .refine(({ at, offsetMin, clockSource, wallTime }) => {
    if (clockSource === 'unknown')
      return at === null && offsetMin === null && wallTime === null
    if (wallTime === null) return false
    if (offsetMin === null) return at === null
    return (
      at !== null &&
      Date.parse(at) === Date.parse(`${wallTime}Z`) - offsetMin * 60_000
    )
  })

const photoSource = z
  .looseObject({
    installId: uuid4,
    localId: z.string().min(1).nullable(),
    originalSha256: digest.optional(),
    originalType: z.string().min(1).optional(),
  })
  .refine(
    ({ originalSha256, originalType }) =>
      (originalSha256 === undefined) === (originalType === undefined),
  )

const photoLocation = z
  .looseObject({
    state: z.enum(['fixed', 'unavailable']),
    position: position.safeExtend({ source: z.literal('photo') }).nullable(),
    region: region.nullable(),
    resolvedAt: instant.nullable(),
  })
  .refine(({ state, position, region }) =>
    state === 'fixed'
      ? position !== null
      : position === null && region === null,
  )

const pickedItem = item.extend({
  method: z.literal('library'),
  clockSource: z.enum(['exif', 'opened', 'meal']),
})
const pickedMembership = membership.extend({
  basis: z.enum(['automatic', 'chosen', 'split', 'moved', 'merged']),
  countsAsLatest: z.boolean(),
})

/** Checks the item clock without substituting inferred values into the photo. */
function validPickClock(
  item: z.infer<typeof pickedItem>,
  photo: z.infer<typeof selectedPhoto>,
  membership: z.infer<typeof pickedMembership>,
): boolean {
  switch (item.clockSource) {
    case 'opened':
      return item.offsetMin !== null && item.wallTime === null
    case 'meal':
      return membership.basis === 'chosen' && !membership.countsAsLatest
    case 'exif':
      return (
        photo.clockSource === 'exif' &&
        item.offsetMin === photo.offsetMin &&
        item.wallTime !== null &&
        photo.wallTime !== null &&
        Date.parse(`${item.wallTime}Z`) === Date.parse(`${photo.wallTime}Z`) &&
        (photo.at === null || item.at === photo.at)
      )
  }
}

/** Creates a library item and its first photo in one operation. */
export const pickRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('pick'),
    item: pickedItem,
    name: recordName.nullable(),
    photo: selectedPhoto,
    source: photoSource,
    pairedPlaceId: uuid7.nullable(),
    location: photoLocation.safeExtend({
      itemId: uuid7,
      op: uuid7,
      saveId: uuid7,
    }),
    membership: pickedMembership,
  })
  .refine(
    (value) =>
      validCreationRelations({ ...value, saveId: photoRecord(value).saveId }) &&
      validPickClock(value.item, value.photo, value.membership),
  )

/** Adds a photo to an existing item while keeping its location distinct. */
export const attachRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('attach'),
    itemId: uuid7,
    photo: selectedPhoto,
    source: photoSource,
    photoLocation,
  })
  .refine((value) => photoRecord(value).saveId === value.op)

type SelectedPhoto = z.infer<typeof selectedPhoto>
type SavedPhoto = z.infer<typeof photo>
type PhotoOperation =
  | {
      kind: 'save'
      op: string
      item: { itemId: string; installId: string }
      link: { saveId: string }
      photo: SavedPhoto
    }
  | {
      kind: 'pick'
      op: string
      item: { itemId: string }
      source: { installId: string }
      photo: SelectedPhoto
    }
  | {
      kind: 'attach'
      op: string
      itemId: string
      source: { installId: string }
      photo: SelectedPhoto
    }

export type PhotoRecord = {
  op: string
  saveId: string
  itemId: string
  installId: string
  photo: SavedPhoto | SelectedPhoto
}

/** Reads the operation and photo identities in the same form for all photo records. */
export function photoRecord(body: PhotoOperation): PhotoRecord {
  const { op, photo } = body
  if (body.kind === 'save')
    return {
      op,
      saveId: body.link.saveId,
      itemId: body.item.itemId,
      installId: body.item.installId,
      photo,
    }
  return {
    op,
    saveId: body.photo.saveId,
    itemId: body.kind === 'pick' ? body.item.itemId : body.itemId,
    installId: body.source.installId,
    photo,
  }
}

/** Accepts the client's canonical text without altering the synchronized bytes. */
export const editRecordBody = z
  .looseObject({
    ...recordBody,
    kind: z.literal('edit'),
    itemId: uuid7,
    pairOp: uuid7.optional(),
    installId: uuid4,
    build: buildNumber,
    offsetMin: offsetMinutes,
    name: recordName.optional(),
    memo: z
      .looseObject({
        value: memoValue,
      })
      .optional(),
    feeling: z
      .looseObject({
        value: z.enum(['love', 'like', 'okay', 'notForMe']).nullable(),
        answeredAt: instant,
        surface: editText,
        declined: z.boolean().optional(),
      })
      .refine(
        ({ value, declined }) =>
          declined === undefined || (value === null && declined === true),
      )
      .optional(),
  })
  .refine(
    ({ name, memo, feeling }) =>
      name !== undefined || memo !== undefined || feeling !== undefined,
  )

/** Stores the exact body of one meal-wide memo change, including a clear. */
export const mealMemoRecordBody = z.looseObject({
  ...recordBody,
  kind: z.literal('mealMemo'),
  mealId: uuid7,
  installId: uuid4,
  build: buildNumber,
  offsetMin: offsetMinutes,
  memo: z.looseObject({ value: memoValue }),
})

const arrangement = {
  ...recordBody,
  kind: z.literal('arrange'),
  from: uuid7,
  // The 1015 notice reads this field; it is not a removal relationship.
  itemId: uuid7,
}
const movedItems = z.array(uuid7).min(1)
const pairedItems = z.array(uuid7).min(2)

export const arrangeRecordBody = z
  .discriminatedUnion('action', [
    z.looseObject({
      ...arrangement,
      action: z.literal('split'),
      to: uuid7,
      items: movedItems,
      pending: uuid7.nullable(),
    }),
    z.looseObject({
      ...arrangement,
      action: z.literal('move'),
      to: uuid7,
      items: movedItems,
    }),
    z.looseObject({
      ...arrangement,
      action: z.literal('merge'),
      other: uuid7,
      earlier: uuid7,
    }),
    z.looseObject({
      ...arrangement,
      action: z.literal('pair'),
      items: pairedItems,
      nameOp: uuid7.nullable(),
      feelingOp: uuid7.nullable(),
    }),
    z.looseObject({
      ...arrangement,
      action: z.literal('apart'),
      items: pairedItems,
    }),
  ])
  .refine((value) => {
    if (value.action === 'merge')
      return (
        value.from !== value.other &&
        (value.earlier === value.from || value.earlier === value.other)
      )
    if (
      (value.action === 'split' || value.action === 'move') &&
      value.from === value.to
    )
      return false
    // Capture order and the first item of a merge are determined when the client creates it.
    return (
      value.itemId === value.items[0] &&
      new Set(value.items).size === value.items.length
    )
  })

/** Server-authored correction. It is intentionally absent from outboundRecordKinds. */
export const voidRemoveRecordBody = z.looseObject({
  ...recordBody,
  kind: z.literal('voidRemove'),
  itemId: uuid7,
})

/** Decoders for individual known changes, independently from the surrounding page. */
export const recordBodies = {
  save: saveRecordBody,
  pick: pickRecordBody,
  attach: attachRecordBody,
  write: writeRecordBody,
  place: placeRecordBody,
  locate: locateRecordBody,
  roll: rollRecordBody,
  remove: removeRecordBody,
  edit: editRecordBody,
  mealMemo: mealMemoRecordBody,
  arrange: arrangeRecordBody,
  voidRemove: voidRemoveRecordBody,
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

/** Checks every decoded key and string, including future fields retained as raw JSON. */
function validText(value: unknown): boolean {
  const pending: unknown[] = [value]
  while (pending.length > 0) {
    const item = pending.pop()
    if (typeof item === 'string') {
      if (!validString(item)) return false
    } else if (Array.isArray(item)) {
      for (const child of item) pending.push(child)
    } else if (item !== null && typeof item === 'object') {
      for (const [key, child] of Object.entries(item)) pending.push(key, child)
    }
  }
  return true
}

export type RecordBodyFailure =
  | 'unknown_kind'
  | 'invalid_body'
  | 'owner_mismatch'
  | 'payload_too_large'
export type RecordBodyRead =
  | { readonly ok: true; readonly value: RecordBody }
  | { readonly ok: false; readonly reason: RecordBodyFailure }

const recordPhotoSize = z.object({
  photo: z.object({ byteCount: z.int().min(1) }),
})

/** Reads one operation without rewriting its original bytes, giving a reason for each hold. */
export function readRecordBody(
  envelope: Pick<RecordEntry, 'op' | 'kind' | 'body'>,
  owner: string,
): RecordBodyRead {
  const { kind, body } = envelope
  if (
    body !== null &&
    encoder.encode(body).length > recordLimits.operationBytes
  )
    return { ok: false, reason: 'payload_too_large' }
  if (!Object.hasOwn(recordBodies, kind))
    return { ok: false, reason: 'unknown_kind' }
  if (body === null) return { ok: false, reason: 'invalid_body' }
  try {
    const value: unknown = JSON.parse(body)
    if (!uniqueKeys(body) || !validText(value))
      return { ok: false, reason: 'invalid_body' }
    if (isPhotoRecordKind(kind)) {
      const size = recordPhotoSize.safeParse(value)
      if (size.success && size.data.photo.byteCount > recordLimits.photoBytes)
        return { ok: false, reason: 'payload_too_large' }
    }
    const decoded = recordBodies[kind as keyof typeof recordBodies].safeParse(
      // A missing name has the same compatibility meaning as null.
      kind === 'write' &&
        typeof value === 'object' &&
        value !== null &&
        !Object.hasOwn(value, 'name')
        ? { ...value, name: null }
        : value,
    )
    if (!decoded.success || decoded.data.op !== envelope.op)
      return { ok: false, reason: 'invalid_body' }
    if (decoded.data.owner !== owner)
      return { ok: false, reason: 'owner_mismatch' }
    if (decoded.data.kind === 'write' && decoded.data.name?.value == null)
      return { ok: false, reason: 'unknown_kind' }
    return { ok: true, value: decoded.data }
  } catch (error) {
    if (error instanceof SyntaxError)
      return { ok: false, reason: 'invalid_body' }
    throw error
  }
}

type RequestRead<T, Parsed = object> =
  | ({ readonly ok: true; readonly value: T } & Parsed)
  | {
      readonly ok: false
      readonly code: 'invalid_request' | 'owner_mismatch' | 'payload_too_large'
    }
  | {
      readonly ok: false
      readonly code: 'content_mismatch'
      readonly op: string
    }

const commitEnvelope = z.object({
  operations: z
    .array(z.object({ body: z.string() }))
    .max(recordLimits.operationsPerCommit),
})

/** Reads a commit request, distinguishing size failures from malformed or unrelated operations. */
export function readRecordsCommitRequest(input: unknown): RequestRead<
  z.infer<typeof recordsCommitRequest>,
  {
    readonly bodies: Exclude<RecordBody, { kind: 'voidRemove' }>[]
  }
> {
  const envelope = commitEnvelope.safeParse(input)
  if (
    envelope.success &&
    envelope.data.operations.some(
      ({ body }) => encoder.encode(body).length > recordLimits.operationBytes,
    )
  )
    return { ok: false, code: 'payload_too_large' }
  const parsed = recordsCommitRequest.safeParse(input)
  if (!parsed.success) return { ok: false, code: 'invalid_request' }
  const bodies: Exclude<RecordBody, { kind: 'voidRemove' }>[] = []
  for (const command of parsed.data.operations) {
    const body = readRecordBody(command, parsed.data.owner)
    if (!body.ok) {
      if (
        body.reason === 'owner_mismatch' ||
        body.reason === 'payload_too_large'
      )
        return { ok: false, code: body.reason }
      return { ok: false, code: 'content_mismatch', op: command.op }
    }
    if (body.value.kind === 'voidRemove')
      return { ok: false, code: 'content_mismatch', op: command.op }
    bodies.push(body.value)
  }
  const anchor = bodies.find(canPairPlace)
  const place = bodies.find((body) => body.kind === 'place')
  // A photo record may come alone: the commit accepts that only to send its original again.
  if (anchor?.kind === 'write' && !place && anchor.pairedPlaceId !== null)
    return { ok: false, code: 'content_mismatch', op: anchor.op }
  if (
    anchor &&
    place &&
    (anchor.pairedPlaceId !== place.op ||
      place.saveId !==
        (anchor.kind === 'pick' ? photoRecord(anchor).saveId : anchor.saveId) ||
      (anchor.kind !== 'locate' &&
        place.decision.mealId !== anchor.membership.mealId) ||
      (anchor.kind === 'write' &&
        place.decision.surface !== 'preview' &&
        place.decision.surface !== 'sheet'))
  )
    return { ok: false, code: 'content_mismatch', op: anchor.op }
  return { ok: true, value: parsed.data, bodies }
}

/** Checks one result per request operation, in request order. */
export function matchesCommitResults(
  request: z.infer<typeof recordsCommitRequest>,
  response: z.infer<typeof recordsCommitResponse>,
): boolean {
  return (
    request.operations.length === response.results.length &&
    request.operations.every((operation, index) => {
      const result = response.results[index]
      return (
        result?.op === operation.op &&
        (result.result !== 'committed' || result.entry?.kind === operation.kind)
      )
    })
  )
}

const prepareSize = z.object({ byteCount: z.int().min(1) })

/** Classifies a photo size violation before ordinary validation of its metadata. */
export function readPhotosPrepareRequest(
  input: unknown,
): RequestRead<z.infer<typeof photosPrepareRequest>> {
  const size = prepareSize.safeParse(input)
  if (size.success && size.data.byteCount > recordLimits.photoBytes)
    return { ok: false, code: 'payload_too_large' }
  const parsed = photosPrepareRequest.safeParse(input)
  return parsed.success
    ? { ok: true, value: parsed.data }
    : { ok: false, code: 'invalid_request' }
}
