import { photoRecord, type RecordBody } from '@honome/api'
import type { Sql } from '../deps.ts'
import { failRecordOperation } from '../errors.ts'

export type Save = Extract<RecordBody, { kind: 'save' }>
type Picked = Extract<RecordBody, { kind: 'pick' }>
type Attachment = Extract<RecordBody, { kind: 'attach' }>
type Write = Extract<RecordBody, { kind: 'write' }>
export type Locate = Extract<RecordBody, { kind: 'locate' }>
export type Place = Extract<RecordBody, { kind: 'place' }>
export type Shop = NonNullable<Place['shop']>

const captureColumns = 'at offsetMin zone clockSource wallTime'
const positionColumns = 'lat lon accuracyM measuredAt source reduced'
const regionColumns =
  'datasetYear areaCode level originalName label dictionaryVersion'
const shopColumns = 'shopId name createdAt createdOp saveId position'
const decisionColumns =
  'decisionId mealId saveId kind shopId region origin surface selectedAt previousId depth'
const locationDetails = 'state position region resolvedAt'
const locationColumns = `itemId op saveId ${locationDetails}`
const photoLocationColumns = `photoId ${locationDetails}`
const membershipColumns =
  'itemId op mealId saveId action basis rule dayKey shownDecisionId choice decidedAt'

/** Projects known wire fields to DB columns, retaining extras only in the original change. */
function dbFields(value: Record<string, unknown>, fields: string) {
  return Object.fromEntries(
    fields.split(' ').map((field) => {
      let stored = value[field]
      if (
        stored &&
        typeof stored === 'object' &&
        (field === 'position' || field === 'region')
      )
        stored = dbFields(
          stored as Record<string, unknown>,
          field === 'position' ? positionColumns : regionColumns,
        )
      return [
        field.replace(/[A-Z]/g, (letter) => `_${letter.toLowerCase()}`),
        stored,
      ]
    }),
  )
}

type Table =
  | 'items'
  | 'photos'
  | 'photo_sources'
  | 'photo_locations'
  | 'item_photos'
  | 'memberships'
  | 'item_locations'
  | 'shops'
  | 'place_decisions'
  | 'roll_results'

/** Inserts known fields using the table's concrete PostgreSQL types. */
async function insert(
  sql: Sql,
  table: Table,
  owner: string,
  row: Record<string, unknown>,
  fields: string,
  seq?: number,
) {
  await sql.query(
    `insert into ${table} select * from jsonb_populate_record(null::${table}, $1::jsonb)`,
    [{ account_id: owner, ...dbFields(row, fields), seq }],
  )
}

/** Stores a recorded item and the optional place the client had already seen. */
export async function saveItem(sql: Sql, body: Save | Write | Picked) {
  const { owner, item, membership, location } = body
  await sql.query('insert into meals values ($1,$2) on conflict do nothing', [
    owner,
    membership.mealId,
  ])
  await insert(
    sql,
    'items',
    owner,
    item,
    `itemId saveId ${captureColumns} savedAt method platform appVersion build installId`,
  )
  await insert(
    sql,
    'memberships',
    owner,
    membership,
    body.kind === 'pick'
      ? `${membershipColumns} countsAsLatest`
      : membershipColumns,
  )
  if (location)
    await insert(sql, 'item_locations', owner, location, locationColumns)
  if (body.kind !== 'pick' && body.shownDecision) {
    await storeShop(sql, owner, body.shownShop, body.op)
    await storeDecision(sql, owner, body.shownDecision, body.op)
  }
}

/** Stores a new item with its original photo and association. */
export async function saveCapture(sql: Sql, body: Save | Picked) {
  await saveItem(sql, body)
  await storePhoto(sql, body, body.kind === 'save' ? body.link.ordinal : 0)
}

/** Appends an attachment in the order serialized by the account lock. */
export async function saveAttachment(sql: Sql, body: Attachment) {
  const [{ ordinal }] = await sql.query<{ ordinal: number }>(
    `select coalesce(max(ordinal) + 1, 0)::float8 as ordinal from item_photos
     where account_id=$1 and item_id=$2`,
    [body.owner, body.itemId],
  )
  await storePhoto(sql, body, ordinal)
  await insert(
    sql,
    'photo_locations',
    body.owner,
    { ...body.photoLocation, photoId: body.photo.photoId },
    photoLocationColumns,
  )
}

/** Stores the photo and its association with the operation that carried it. */
async function storePhoto(
  sql: Sql,
  body: Save | Picked | Attachment,
  ordinal: number,
) {
  const { owner } = body
  const { itemId, saveId, photo } = photoRecord(body)
  const { photoId } = photo
  await insert(
    sql,
    'photos',
    owner,
    photo,
    `photoId ${captureColumns} sha256 byteCount mediaType pixelW pixelH orientation`,
  )
  await insert(
    sql,
    'item_photos',
    owner,
    { itemId, photoId, ordinal, saveId },
    'itemId photoId ordinal saveId',
  )
  if (body.kind !== 'save')
    await insert(
      sql,
      'photo_sources',
      owner,
      { ...body.source, photoId },
      'photoId installId localId originalSha256 originalType',
    )
}

/** Records the single late measurement of an item that started pending. */
export async function saveLocation(sql: Sql, body: Locate) {
  const rows = await sql.query<{ state: string; op: string }>(
    'select state, op from item_locations where account_id=$1 and item_id=$2 and save_id=$3',
    [body.owner, body.itemId, body.saveId],
  )
  if (
    rows.length !== 1 ||
    rows[0].state !== 'pending' ||
    rows[0].op !== body.saveId
  )
    failRecordOperation('content_mismatch', body.op)
  await insert(
    sql,
    'item_locations',
    body.owner,
    body.location,
    locationColumns,
  )
}

/** Stores a camera-roll result for an existing photo association. */
export async function saveRoll(
  sql: Sql,
  body: Extract<RecordBody, { kind: 'roll' }>,
) {
  await insert(
    sql,
    'roll_results',
    body.owner,
    body,
    'photoId installId op saveId state localId cloudId finishedAt',
  )
}

/** Stores a choice while preserving its causal graph and original registration. */
export async function savePlace(sql: Sql, body: Place, seq: number) {
  await storeShop(sql, body.owner, body.shop, body.op)
  await storeDecision(sql, body.owner, body.decision, body.op, seq)
}

/** Accepts a copy of a shop with missing coordinates and fills blanks once. */
async function storeShop(
  sql: Sql,
  owner: string,
  shop: Place['shop'],
  op: string,
) {
  if (!shop) return
  const projected = dbFields(shop, shopColumns)
  const [existing] = await sql.query<{ same: boolean; positioned: boolean }>(
    `select (s.name, s.created_at, s.created_op, s.save_id)
      is not distinct from (v.name, v.created_at, v.created_op, v.save_id) as same,
      s.position is distinct from null as positioned
      from shops s, jsonb_populate_record(null::shops, $3::jsonb) v
      where s.account_id=$1 and s.shop_id=$2`,
    [owner, shop.shopId, projected],
  )
  if (existing && !existing.same) failRecordOperation('content_mismatch', op)
  if (existing && (existing.positioned || !shop.position)) return
  if (existing)
    await sql.query('delete from shops where account_id=$1 and shop_id=$2', [
      owner,
      shop.shopId,
    ])
  await insert(sql, 'shops', owner, shop, shopColumns)
}

/** Assigns sequence to a matching copy or installs a newly received decision. */
async function storeDecision(
  sql: Sql,
  owner: string,
  decision: Place['decision'],
  op: string,
  seq?: number,
) {
  const fields = dbFields(decision, decisionColumns)
  const [existing] = await sql.query<{ same: boolean }>(
    `select (to_jsonb(d) - array['seq','account_id'])
      is not distinct from (to_jsonb(v) - array['seq','account_id']) as same
      from place_decisions d, jsonb_populate_record(null::place_decisions, $3::jsonb) v
      where d.account_id=$1 and d.decision_id=$2`,
    [owner, decision.decisionId, fields],
  )
  if (existing && !existing.same) failRecordOperation('content_mismatch', op)
  if (existing) {
    if (seq !== undefined)
      await sql.query(
        'update place_decisions set seq=$3 where account_id=$1 and decision_id=$2 and seq is null',
        [owner, decision.decisionId, seq],
      )
  } else {
    await insert(sql, 'place_decisions', owner, decision, decisionColumns, seq)
  }
}
