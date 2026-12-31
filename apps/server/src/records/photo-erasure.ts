import { recordLimits } from '@honome/api'
import { withinDeadline } from '../deadline.ts'
import type { Clock, Db } from '../deps.ts'
import { originalChecksum, type PhotoBytes } from './photo-checksum.ts'
import { matchesPhoto, photoKey } from './photo-store.ts'

const minute = 60_000
const day = 24 * 60 * minute
const retention = 29 * day
const dueSoon = 30 * day - 12 * 60 * minute
const leaseMs = 20 * minute
const batchSize = 100
const r2OperationMs = 30_000
const checksumBytesPerSecond = 512 * 1024
export const erasureBudgetMs = 10 * minute

export interface ErasureBucket {
  /** Streams the full object for independent checksum verification. */
  get(key: string): Promise<PhotoBytes | null>
  /** Reports whether an object is absent after a deletion. */
  head(key: string): Promise<object | null>
  /** Idempotently removes an object already isolated from valid transfers. */
  delete(key: string): Promise<void>
}

type CandidateState = 'retired' | 'reserved' | 'erasing' | 'corrupt'
interface Candidate {
  owner: string
  photoId: string
  state: CandidateState
}

interface Claim extends Omit<Candidate, 'state'> {
  previous: CandidateState
  state: 'erasing' | 'corrupt'
  expiresAt: Date
  key: string
  sha256: string | null
  byteCount: number | null
}

export interface ErasureProgress {
  completed: number
  interrupted: number
  failedDb: number
  failedR2: number
  failedKey: number
  failedMetadata: number
  waiting: number
  erased: number
  recovered: number
  missing: number
  changed: number
  missingObjects: number
  corruptObjects: number
  dueWithin12h: number
  overdue: number
}

/** Initializes the aggregate counters exposed to monitoring. */
export function erasureProgress(): ErasureProgress {
  return {
    completed: 0,
    interrupted: 0,
    failedDb: 0,
    failedR2: 0,
    failedKey: 0,
    failedMetadata: 0,
    waiting: 0,
    erased: 0,
    recovered: 0,
    missing: 0,
    changed: 0,
    missingObjects: 0,
    corruptObjects: 0,
    dueWithin12h: 0,
    overdue: 0,
  }
}

/** Advances eligible objects in bounded batches and leaves unfinished claims recoverable. */
export async function erasePhotos(
  db: Db,
  bucket: ErasureBucket,
  clock: Pick<Clock, 'now'>,
  signal?: AbortSignal,
  operationMs = r2OperationMs,
): Promise<ErasureProgress> {
  const until = clock.now() + erasureBudgetMs
  const progress = erasureProgress()
  /** Checks the wall clock and the runtime cancellation signal. */
  const stopped = () => clock.now() >= until || signal?.aborted === true

  try {
    Object.assign(progress, await pendingRetirements(db, clock.now()))
    while (!stopped()) {
      const batch = await claimBatch(db, clock.now())
      if (!batch.length) break
      for (const claim of batch) {
        if (stopped()) break
        if (claim.previous === 'retired' || claim.previous === 'reserved') {
          progress.waiting++
          continue
        }
        try {
          const result = await processClaim(
            db,
            bucket,
            claim,
            clock,
            signal,
            operationMs,
          )
          progress[result]++
        } catch (error) {
          if (stopped()) break
          if (error instanceof R2Failure) progress.failedR2++
          else progress.failedDb++
        }
      }
    }
    if (stopped()) {
      progress.interrupted = 1
    } else {
      const latest = await pendingRetirements(db, clock.now())
      Object.assign(progress, latest, {
        missingObjects: Math.max(
          progress.missingObjects,
          latest.missingObjects,
        ),
        corruptObjects: Math.max(
          progress.corruptObjects,
          latest.corruptObjects,
        ),
      })
      const failures =
        progress.failedDb +
        progress.failedR2 +
        progress.failedKey +
        progress.failedMetadata
      progress.completed = failures === 0 ? 1 : 0
    }
  } catch {
    if (stopped()) progress.interrupted = 1
    else progress.failedDb++
  }
  return progress
}

/** Counts upcoming and missed erasure deadlines, including work held by another run. */
async function pendingRetirements(db: Db, now: number) {
  const [counts] = await db.query<
    Pick<
      ErasureProgress,
      'dueWithin12h' | 'overdue' | 'missingObjects' | 'corruptObjects'
    >
  >(
    `select count(*) filter (where retired_at > $1 and retired_at <= $2
        and state in ('retired','erasing'))::float8 as "dueWithin12h",
      count(*) filter (where retired_at <= $1 and state in ('retired','erasing'))::float8 as overdue,
      count(*) filter (where state = 'missing' and (
        verified_at is not null or not exists (
          select 1 from item_photos l where l.account_id=p.account_id and l.photo_id=p.photo_id
        )
      ))::float8 as "missingObjects",
      count(*) filter (where state = 'corrupt')::float8 as "corruptObjects"
      from photo_objects p
      where (state in ('retired','erasing') and retired_at <= $2)
        or state in ('missing','corrupt')`,
    [new Date(now - 30 * day), new Date(now - dueSoon)],
  )
  return counts
}

/** Locks eligible rows in deadline order, then checks references on a fresh statement snapshot. */
async function claimBatch(db: Db, now: number): Promise<Claim[]> {
  return db.transaction(async (sql) => {
    const [current, cutoff] = [new Date(now), new Date(now - retention)]
    const rows = await sql.query<Candidate>(
      `select account_id as owner, photo_id as "photoId", state from photo_objects p
        where ((state = 'retired' and retired_at <= $2)
          or (state in ('reserved','erasing') and expires_at <= $1)
          or (state = 'corrupt' and (expires_at is null or expires_at <= $1)))
          and (state = 'corrupt' or not exists (
            select 1 from item_photos l where l.account_id=p.account_id and l.photo_id=p.photo_id))
        order by case
          when state = 'retired' then retired_at + interval '29 days'
          when state = 'erasing' and retired_at is not null then retired_at + interval '29 days'
          else coalesce(expires_at, $1)
          end, account_id, photo_id
        limit $3 for update of p skip locked`,
      [current, cutoff, batchSize],
    )
    if (!rows.length) return []
    return sql.query<Claim>(
      `with claimed as (
        update photo_objects p set
          state = case when p.state = 'corrupt' then 'corrupt' else 'erasing' end,
          expires_at = $4
        from unnest($1::uuid[], $2::uuid[], $3::text[]) with ordinality
          as batch(owner, photo, previous, position)
        where p.account_id=batch.owner and p.photo_id=batch.photo
          and (p.state = 'corrupt' or not exists (
            select 1 from item_photos l where l.account_id=p.account_id and l.photo_id=p.photo_id))
        returning p.account_id as owner, p.photo_id as "photoId", batch.previous,
          p.state, p.expires_at as "expiresAt", p.object_key as key,
          p.sha256, p.byte_count::float8 as "byteCount", batch.position
        )
        select owner, "photoId", previous, state, "expiresAt", key, sha256, "byteCount"
        from claimed order by position`,
      [
        rows.map((row) => row.owner),
        rows.map((row) => row.photoId),
        rows.map((row) => row.state),
        new Date(now + leaseMs),
      ],
    )
  })
}

const heldClaim = `p.account_id=$1 and p.photo_id=$2 and p.state=$3 and p.expires_at=$4
  and (p.state = 'corrupt' or not exists(
    select 1 from item_photos l where l.account_id=p.account_id and l.photo_id=p.photo_id))`

class R2Failure extends Error {}

/** Bounds one storage call independently of all other claims. */
async function r2Call<T>(
  parent: AbortSignal | undefined,
  timeoutMs: number,
  work: (signal: AbortSignal) => Promise<T>,
): Promise<T> {
  const timeout = new AbortController()
  const timer = setTimeout(() => timeout.abort(), timeoutMs)
  const signal = parent
    ? AbortSignal.any([parent, timeout.signal])
    : timeout.signal
  try {
    return await withinDeadline(signal, () => work(signal))
  } catch {
    throw new R2Failure()
  } finally {
    clearTimeout(timer)
  }
}

/** Confirms storage outside the DB lock and applies results only to the original lease. */
async function processClaim(
  db: Db,
  bucket: ErasureBucket,
  claim: Claim,
  clock: Pick<Clock, 'now'>,
  signal: AbortSignal | undefined,
  operationMs: number,
): Promise<
  | 'erased'
  | 'recovered'
  | 'missing'
  | 'changed'
  | 'failedKey'
  | 'failedMetadata'
> {
  const parameters = [claim.owner, claim.photoId, claim.state, claim.expiresAt]
  if (claim.key !== photoKey(claim)) return 'failedKey'

  let state: 'erased' | 'live' | 'missing' = 'erased'
  let remove = claim.state === 'erasing'
  if (claim.state === 'corrupt') {
    if (!claim.sha256 || claim.byteCount === null) return 'failedMetadata'
    const obj = await r2Call(signal, operationMs, async (deadline) => {
      const result = await bucket.get(claim.key)
      if (deadline.aborted) void result?.body.cancel().catch(() => undefined)
      return result
    })
    const actual =
      obj &&
      (await r2Call(
        signal,
        operationMs +
          Math.ceil(
            (Math.min(obj.size, recordLimits.photoBytes) * 1000) /
              checksumBytesPerSecond,
          ),
        (deadline) => originalChecksum(obj, deadline),
      ))
    if (
      actual &&
      matchesPhoto({ sha256: claim.sha256, byteCount: claim.byteCount }, actual)
    ) {
      state = 'live'
    } else {
      state = 'missing'
      remove = actual !== null
    }
  }

  if (remove) {
    // A renewal, repair or retirement may have changed the row during inspection.
    const [held] = await db.query(
      `select 1 from photo_objects p where ${heldClaim}`,
      parameters,
    )
    if (!held || clock.now() >= claim.expiresAt.getTime()) return 'changed'
    await r2Call(signal, operationMs, () => bucket.delete(claim.key))
    if (await r2Call(signal, operationMs, () => bucket.head(claim.key)))
      throw new R2Failure()
  }

  const now = new Date(clock.now())
  const [updated] = await db.query(
    `update photo_objects p set state=$5, expires_at=null,
      erased_at=case when $5='erased' then $6 else erased_at end
      ${state === 'live' ? ', verified_at=$6' : ''}
      where ${heldClaim} and p.expires_at > $6 returning 1`,
    [...parameters, state, now],
  )
  return !updated ? 'changed' : state === 'live' ? 'recovered' : state
}
