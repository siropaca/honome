import {
  headers,
  readPhotosPrepareRequest,
  readPhotoTransferHeaders,
  routes,
} from '@honome/api'
import type { Hono } from 'hono'
import * as z from 'zod'
import { withPhotoPreviewDeadline } from '../deadline.ts'
import type { Deps, Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import { checkPhotoFormat } from '../records/photo-format.ts'
import {
  type PhotoObject,
  photoObject,
  photoRemoved,
  requireWritable,
  samePhotoObject,
} from '../records/photo-objects.ts'
import {
  matchesPhoto,
  type PhotoPreview,
  type PhotoStore,
  type PhotoTarget,
  photoKey,
} from '../records/photo-store.ts'
import { snapshot } from '../records/stream.ts'
import {
  type Environment,
  parseBody,
  type RequestContext,
  type Services,
} from './context.ts'
import { recordAccess, withRecordLock } from './record-access.ts'

declare const FixedLengthStream: new (
  length: number,
) => TransformStream<Uint8Array, Uint8Array>

const reservationMs = 24 * 60 * 60 * 1000
// https://developers.cloudflare.com/images/get-started/limits/#remote-images
const maxPreviewInputEdge = 12_000
const maxPreviewInputPixels = 100_000_000
type Prepare = z.infer<(typeof routes)['photos-prepare']['request']>
type Target = PhotoTarget & { epoch: string }
type Read = z.infer<(typeof routes)['photos-read']['request']>

/** Opens photo requests only against the configured private storage adapter. */
function photoStore(deps: Deps): PhotoStore {
  if (!deps.photos) fail('unavailable')
  return deps.photos
}

/** Registers photo reservation and binary transfer endpoints. */
export function addPhotoRoutes(app: Hono<Environment>, { deps }: Services) {
  const prepare = routes['photos-prepare']
  app.post(prepare.path, async (c) => {
    const parsed = readPhotosPrepareRequest(await parseBody(c, z.unknown()))
    if (!parsed.ok) fail(parsed.code)
    const input = parsed.value
    const authorization = await recordAccess(
      c,
      deps,
      input.owner,
      'recordWrite',
    )
    const store = photoStore(deps)
    const before = await withRecordLock(deps, input, authorization, (sql) =>
      reserve(sql, input, deps.clock.now()),
    )
    let readingFullObject = before.state === 'live'
    /** Extends prepare before the storage adapter starts a full read. */
    function beforeReread() {
      readingFullObject = true
      c.env?.extendForPhotoReread?.()
    }
    let actual = await store.inspect(input, readingFullObject, beforeReread)
    if (
      !readingFullObject &&
      before.state === 'missing' &&
      before.linked &&
      actual &&
      !matchesPhoto(input, actual)
    )
      actual = await store.inspect(input, true, beforeReread)
    const result = await withRecordLock(
      deps,
      input,
      authorization,
      async (sql, state) => {
        const after = await photoObject(sql, input, true)
        if (!after || !samePhotoObject(before, after)) fail('busy')
        requireWritable(after.state)
        if (await photoRemoved(sql, input, input.itemId)) fail('retired')
        if (actual && matchesPhoto(input, actual))
          return {
            ...state,
            state: 'ready' as const,
            verifiedLive:
              before.state === 'live' && before.linked && after.linked,
          }
        if (
          after.state === 'live' ||
          (after.state === 'missing' && after.linked && actual)
        ) {
          const problem = actual ? ('busy' as const) : null
          await markPhoto(
            sql,
            input,
            actual ? 'corrupt' : 'missing',
            actual ? null : new Date(deps.clock.now() + reservationMs),
          )
          return { ...state, state: 'upload' as const, problem }
        }
        if (actual) fail('content_mismatch')
        if (after.state === 'reserved' && after.expiresAt === null) {
          await sql.query(
            'update photo_objects set expires_at=$3 where account_id=$1 and photo_id=$2',
            [
              input.owner,
              input.photoId,
              new Date(deps.clock.now() + reservationMs),
            ],
          )
        }
        return { ...state, state: 'upload' as const }
      },
    )
    if ('problem' in result && result.problem) fail(result.problem)
    const { owner, epoch, high, state } = result
    return c.json({
      owner,
      epoch,
      high,
      state,
      ...('verifiedLive' in result
        ? { verifiedLive: result.verifiedLive }
        : {}),
    })
  })

  app.put(routes['photos-content'].path, async (c) => {
    const parsed = readPhotoTransferHeaders(c.req.raw.headers)
    if (!parsed.ok) fail(parsed.code)
    const wire = parsed.value
    const input = {
      owner: wire[headers.owner],
      epoch: wire[headers.epoch],
      photoId: wire[headers.photoId],
      saveId: wire[headers.saveId],
      byteCount: Number(wire['Content-Length']),
      mediaType: wire['Content-Type'],
    }
    const body = c.req.raw.body
    if (!body) fail('invalid_request')
    const authorization = await recordAccess(
      c,
      deps,
      input.owner,
      'photoTransfer',
    )
    const store = photoStore(deps)
    const check = (sql: Sql) => uploadReservation(sql, input, deps.clock.now())
    const before = await withRecordLock(deps, input, authorization, check)
    const original = await checkPhotoFormat(
      body,
      input,
      c.env?.deadline ?? c.req.raw.signal,
    )
    let stored: 'created' | 'existing'
    try {
      stored = await store.put(input, original, {
        byteCount: input.byteCount,
        sha256: before.sha256,
      })
    } finally {
      void original.cancel().catch(() => undefined)
    }
    await withRecordLock(deps, input, authorization, async (sql) => {
      const after = await check(sql)
      if (!samePhotoObject(before, after)) fail('busy')
      if (before.state !== 'missing') return
      if (
        before.itemId !== after.itemId ||
        before.sha256 !== after.sha256 ||
        before.linked !== after.linked
      )
        fail('busy')
      if (stored === 'created' && after.linked)
        await sql.query(
          `update photo_objects set state='live', verified_at=$3, expires_at=null
           where account_id=$1 and photo_id=$2`,
          [input.owner, input.photoId, new Date(deps.clock.now())],
        )
    })
    return c.body(null, stored === 'created' ? 201 : 412)
  })

  const read = routes['photos-read']
  app.post(read.path, async (c) => {
    const input = await parseBody(c, read.request)
    if (input.size === undefined) return readPhoto(c, deps, input)
    return withPhotoPreviewDeadline(
      c.env?.deadline ?? c.req.raw.signal,
      (signal) => {
        const work = () => readPhoto(c, deps, input, signal)
        return c.env?.runWithDeadline
          ? c.env.runWithDeadline(signal, work)
          : work()
      },
    )
  })
}

/** Checks the original before returning either representation. */
async function readPhoto(
  c: RequestContext,
  deps: Deps,
  input: Read,
  previewDeadline?: AbortSignal,
) {
  const preview = input.size !== undefined
  const authorization = await recordAccess(
    c,
    deps,
    input.owner,
    preview ? 'photoPreview' : 'photoTransfer',
  )
  const store = photoStore(deps)
  await snapshot(deps.db, input.owner, input.epoch)
  const before = await readablePhoto(deps.db, input)
  const expected = { byteCount: before.byteCount, sha256: before.sha256 }
  const replyHeaders = {
    [headers.owner]: input.owner,
    [headers.epoch]: input.epoch,
    [headers.photoId]: input.photoId,
    [headers.saveId]: before.saveId,
    'Cache-Control': 'no-store',
  }
  if (preview) {
    if (!store.preview) fail('unavailable')
    const [dimensions] = await deps.db.query<{ width: number; height: number }>(
      `select pixel_w::float8 as width, pixel_h::float8 as height from photos
       where account_id = $1 and photo_id = $2`,
      [input.owner, input.photoId],
    )
    const oversized =
      dimensions &&
      (Math.max(dimensions.width, dimensions.height) > maxPreviewInputEdge ||
        dimensions.width * dimensions.height > maxPreviewInputPixels)
    const result: PhotoPreview = oversized
      ? { state: 'unavailable' }
      : await store.preview(input, expected, previewDeadline)
    if (previewDeadline?.aborted) fail('unavailable')
    await withRecordLock(deps, input, authorization, async (sql) => {
      if (previewDeadline?.aborted) fail('unavailable')
      const after = await readablePhoto(sql, input, true)
      if (previewDeadline?.aborted) fail('unavailable')
      if (!samePhotoObject(before, after) || !matchesPhoto(expected, after))
        fail('busy')
      if (result.state === 'missing' || result.state === 'corrupt')
        await markPhoto(sql, input, result.state, null)
    })
    if (result.state !== 'ready') {
      if (result.state === 'missing') fail('photo_missing')
      if (result.state === 'corrupt') fail('photo_corrupt')
      fail('preview_unavailable')
    }
    return new Response(result.bytes, {
      headers: {
        ...replyHeaders,
        [headers.preview]: String(input.size),
        'Content-Length': String(result.bytes.byteLength),
        'Content-Type': 'image/jpeg',
      },
    })
  }
  const original = await store.get(input)
  try {
    let inspected = original ? await store.inspect(input) : null
    if (
      inspected &&
      (!matchesPhoto(expected, inspected) ||
        original?.byteCount !== before.byteCount)
    )
      inspected = await store.inspect(input, true)
    const outcome = await withRecordLock(
      deps,
      input,
      authorization,
      async (sql) => {
        const after = await readablePhoto(sql, input, true)
        if (!samePhotoObject(before, after)) fail('busy')
        if (!original || !inspected) {
          await markPhoto(sql, input, 'missing', null)
          return 'photo_missing'
        }
        if (!matchesPhoto(expected, inspected)) {
          await markPhoto(sql, input, 'corrupt', null)
          return 'photo_corrupt'
        }
        if (original.byteCount !== after.byteCount) fail('unavailable')
        return null
      },
    )
    if (outcome) fail(outcome)
    if (!original) fail('photo_missing')
    const body = downloadBody(original.body, before.byteCount, c.env?.deadline)
    return new Response(body, {
      headers: {
        ...replyHeaders,
        'Content-Length': String(before.byteCount),
        'Content-Type': before.mediaType,
      },
    })
  } catch (error) {
    void original?.body.cancel().catch(() => undefined)
    throw error
  }
}

/** Inserts or renews only a reservation for the same capture and bytes. */
async function reserve(
  sql: Sql,
  input: Prepare,
  now: number,
): Promise<PhotoObject> {
  const current = await photoObject(sql, input, true)
  if (await photoRemoved(sql, input, input.itemId)) fail('retired')
  if (!current) {
    // An object can outlive its database row after a restore. Arm expiry only after confirming absence.
    await sql.query(
      `insert into photo_objects(account_id, photo_id, item_id, save_id, object_key,
      sha256, byte_count, media_type, state, expires_at)
      values ($1,$2,$3,$4,$5,$6,$7,$8,'reserved',null)`,
      [
        input.owner,
        input.photoId,
        input.itemId,
        input.saveId,
        photoKey(input),
        input.sha256,
        input.byteCount,
        input.mediaType,
      ],
    )
    return {
      ...input,
      state: 'reserved',
      expiresAt: null,
      verifiedAt: null,
      retiredAt: null,
      linked: false,
    }
  }
  // Only a swept reservation can be reopened. Retired originals keep their retirement time.
  const sweptReservation =
    current.state === 'erased' && current.retiredAt === null
  if (!sweptReservation) requireWritable(current.state)
  if (
    current.itemId !== input.itemId ||
    current.sha256 !== input.sha256 ||
    current.byteCount !== input.byteCount ||
    current.mediaType !== input.mediaType
  )
    fail('content_mismatch')
  const expired = !current.expiresAt || current.expiresAt.getTime() <= now
  if (current.saveId !== input.saveId) {
    if (current.state !== 'reserved' && !sweptReservation)
      fail('request_mismatch')
    if (!expired) fail('busy')
  }
  if (expired && current.state !== 'live') {
    // Restore clears the deadline. Never re-arm it until the unlocked storage check finds no bytes.
    const expiry =
      (current.state === 'reserved' && current.expiresAt === null) ||
      sweptReservation
        ? null
        : new Date(now + reservationMs)
    await sql.query(
      'update photo_objects set save_id = $3, expires_at = $4, state = $5 where account_id = $1 and photo_id = $2',
      [
        input.owner,
        input.photoId,
        input.saveId,
        expiry,
        sweptReservation ? 'reserved' : current.state,
      ],
    )
    return {
      ...current,
      saveId: input.saveId,
      expiresAt: expiry,
      state: sweptReservation ? 'reserved' : current.state,
    }
  }
  return current
}

/** Checks upload rights without keeping the DB connection during transfer. */
async function uploadReservation(
  sql: Sql,
  input: Target & { saveId: string; byteCount: number; mediaType: string },
  now: number,
) {
  const row = await photoObject(sql, input, true)
  if (!row) fail('record_not_found')
  requireWritable(row.state)
  if (await photoRemoved(sql, input, row.itemId)) fail('retired')
  if (row.saveId !== input.saveId) fail('request_mismatch')
  if (
    !row.sha256 ||
    row.byteCount !== input.byteCount ||
    row.mediaType !== input.mediaType
  )
    fail('content_mismatch')
  if (
    (row.state !== 'reserved' && row.state !== 'missing') ||
    !row.expiresAt ||
    row.expiresAt.getTime() <= now
  )
    fail('busy')
  return { ...row, sha256: row.sha256 }
}

/** Requires an existing association and live original before exposing any bytes. */
async function readablePhoto(sql: Sql, target: PhotoTarget, lock = false) {
  const row = await photoObject(sql, target, lock)
  if (!row) fail('record_not_found')
  if (row.state === 'erased') fail('photo_erased')
  if (
    !row.linked ||
    row.state === 'retired' ||
    row.state === 'reserved' ||
    row.state === 'erasing'
  )
    fail('record_not_found')
  if (row.state === 'missing') fail('photo_missing')
  if (row.state === 'corrupt') fail('photo_corrupt')
  if (!row.saveId || !row.mediaType || row.byteCount === null || !row.sha256)
    fail('server_error')
  return {
    ...row,
    saveId: row.saveId,
    mediaType: row.mediaType,
    byteCount: row.byteCount,
    sha256: row.sha256,
  }
}

/** Records a storage failure while preserving the authoritative metadata. */
async function markPhoto(
  sql: Sql,
  target: PhotoTarget,
  state: 'corrupt' | 'missing',
  expiry: Date | null,
) {
  await sql.query(
    'update photo_objects set state = $3, expires_at = $4 where account_id = $1 and photo_id = $2',
    [target.owner, target.photoId, state, expiry],
  )
}

/** Keeps the transfer deadline active after headers while preserving length in Workers. */
function downloadBody(
  body: ReadableStream<Uint8Array>,
  length: number,
  deadline?: AbortSignal,
) {
  if (!deadline) return body
  const output =
    typeof FixedLengthStream === 'undefined'
      ? new TransformStream<Uint8Array, Uint8Array>()
      : new FixedLengthStream(length)
  void body.pipeTo(output.writable, { signal: deadline }).catch(() => undefined)
  return output.readable
}
