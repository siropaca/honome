import { type RecordEntry, recordLimits } from '@honome/api'
import type { Sql } from '../deps.ts'
import { ApiError } from '../errors.ts'

export interface RecordSnapshot {
  owner: string
  epoch: string
  high: number
}

export const entryColumns =
  "seq::float8 as seq, op, kind, convert_from(body, 'UTF8') as body, digest"

/** Reads the current generation and account's last allocated number. */
export async function snapshot(
  sql: Sql,
  owner: string,
  expectedEpoch?: string,
): Promise<RecordSnapshot> {
  const [row] = await sql.query<Omit<RecordSnapshot, 'owner'>>(
    `select epoch, coalesce(high, 0)::float8 as high from restore_state
      left join sync_heads on account_id = $1 where singleton`,
    [owner],
  )
  if (expectedEpoch !== undefined && expectedEpoch !== row.epoch)
    reset(row.epoch)
  return { owner, ...row }
}

/** Serializes mutations for this account and returns the locked high-water mark. */
export async function lockHead(sql: Sql, owner: string, epoch: string) {
  await sql.query(
    'insert into sync_heads(account_id) values ($1) on conflict do nothing',
    [owner],
  )
  await sql.query(
    'select high from sync_heads where account_id = $1 for update',
    [owner],
  )
  return snapshot(sql, owner, epoch)
}

/** Validates the last received sequence and its stable operation ID. */
export async function checkAnchor(
  sql: Sql,
  state: RecordSnapshot,
  cursor: number,
  anchor: string | null,
) {
  if (cursor > state.high) reset(state.epoch)
  if (cursor === 0) return
  const [entry] = await sql.query<{ op: string }>(
    'select op from record_changes where account_id = $1 and seq = $2',
    [state.owner, cursor],
  )
  if (entry?.op !== anchor) reset(state.epoch)
}

/** Returns a page bounded by its escaped UTF-8 JSON size. */
export async function readChanges(
  sql: Sql,
  state: RecordSnapshot,
  after: number,
  through: number,
) {
  if (through > state.high) reset(state.epoch)
  const rows = await sql.query<RecordEntry>(
    `select ${entryColumns} from record_changes
      where account_id = $1 and seq > $2 and seq <= $3 order by seq limit 64`,
    [state.owner, after, through],
  )
  const entries: RecordEntry[] = []
  const encoder = new TextEncoder()
  let size = encoder.encode(
    JSON.stringify({ ...state, entries, more: false }),
  ).length
  for (const entry of rows) {
    size +=
      encoder.encode(JSON.stringify(entry)).length + (entries.length ? 1 : 0)
    if (size > recordLimits.pageBytes) break
    entries.push(entry)
  }
  const last = entries.at(-1)?.seq ?? after
  return { ...state, entries, more: entries.length > 0 && last < through }
}

/** Lists missing originals and marks the first arrivals within the same page. */
export async function readMissing(
  sql: Sql,
  state: RecordSnapshot,
  afterPhotoId?: string,
) {
  const rows = await sql.query<{ photo_id: string; pending: boolean }>(
    `select p.photo_id, p.state = 'missing' and p.verified_at is null and exists (
        select 1 from item_photos l
        where l.account_id = p.account_id and l.photo_id = p.photo_id
      ) as pending
      from photo_objects p where p.account_id = $1 and p.state in ('missing', 'corrupt')
        and p.photo_id > coalesce($2::uuid, '00000000-0000-0000-0000-000000000000')
      order by p.photo_id limit $3`,
    [state.owner, afterPhotoId ?? null, recordLimits.photosPerHead + 1],
  )
  const page = rows.slice(0, recordLimits.photosPerHead)
  return {
    ...state,
    needPhotoIds: page.map(({ photo_id }) => photo_id),
    pendingPhotoIds: page
      .filter(({ pending }) => pending)
      .map(({ photo_id }) => photo_id),
    more: rows.length > recordLimits.photosPerHead,
  }
}

/** Signals that the client must begin restoration comparison. */
function reset(epoch: string): never {
  throw new ApiError({ code: 'sync_reset', epoch })
}
