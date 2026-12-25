import type { photoMediaType } from '@honome/api'
import type { infer as Infer } from 'zod'
import type { Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import type { PhotoTarget } from './photo-store.ts'

export type PhotoState =
  | 'reserved'
  | 'live'
  | 'missing'
  | 'corrupt'
  | 'retired'
  | 'erasing'
  | 'erased'

export interface PhotoObject extends PhotoTarget {
  itemId: string
  saveId: string | null
  sha256: string | null
  byteCount: number | null
  mediaType: Infer<typeof photoMediaType> | null
  state: PhotoState
  expiresAt: Date | null
  verifiedAt: Date | null
  retiredAt: Date | null
  linked: boolean
}

const columns = `p.account_id as owner, p.photo_id as "photoId", p.item_id as "itemId",
  p.save_id as "saveId", p.sha256, p.byte_count::float8 as "byteCount",
  p.media_type as "mediaType", p.state, p.expires_at as "expiresAt", p.verified_at as "verifiedAt", p.retired_at as "retiredAt",
  exists(select 1 from item_photos i where i.account_id = p.account_id and i.photo_id = p.photo_id) as linked`

/** Looks up an object and its live association under the current account. */
export async function photoObject(sql: Sql, target: PhotoTarget, lock = false) {
  const [row] = await sql.query<PhotoObject>(
    `select ${columns} from photo_objects p where p.account_id = $1 and p.photo_id = $2 ${lock ? 'for update of p' : ''}`,
    [target.owner, target.photoId],
  )
  return row
}

/** Distinguishes a removed capture from an unused reservation. */
export async function photoRemoved(
  sql: Sql,
  target: PhotoTarget,
  itemId: string,
) {
  const [removed] = await sql.query(
    'select 1 from removed_items where account_id = $1 and item_id = $2',
    [target.owner, itemId],
  )
  return Boolean(removed)
}

/** Rejects operations while an original is permanently retired or being inspected for erasure. */
export function requireWritable(state: PhotoState) {
  if (state === 'retired' || state === 'erased') fail('retired')
  if (state === 'erasing' || state === 'corrupt') fail('busy')
}

/** Compares snapshots taken before and after cloud I/O. */
export function samePhotoObject(
  before: PhotoObject | undefined,
  after: PhotoObject | undefined,
) {
  return (
    before?.state === after?.state &&
    before?.saveId === after?.saveId &&
    before?.expiresAt?.getTime() === after?.expiresAt?.getTime() &&
    before?.verifiedAt?.getTime() === after?.verifiedAt?.getTime()
  )
}
