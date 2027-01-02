import { createHash } from 'node:crypto'
import { once } from 'node:events'
import {
  createServer,
  type IncomingMessage,
  type ServerResponse,
} from 'node:http'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { setTimeout as delay } from 'node:timers/promises'
import { recordLimits, voidRemoveRecordBody } from '@honome/api'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { startPGlite } from '../scripts/pglite.ts'
import {
  localAudience,
  localKey,
  mintLocalToken,
} from '../scripts/test-issuer.ts'
import { createApp } from '../src/app.ts'
import { developmentVerifier, googleVerifier } from '../src/auth/google.ts'
import { revokeSession } from '../src/auth/sessions.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { type Db, type Sql, systemClock, systemRandom } from '../src/deps.ts'
import { photoKey } from '../src/records/photo-store.ts'

const tables = [
  'sync_heads',
  'record_changes',
  'photo_objects',
  'meals',
  'photos',
  'photo_sources',
  'photo_locations',
  'items',
  'shops',
  'place_decisions',
  'memberships',
  'item_photos',
  'item_locations',
  'roll_results',
  'removed_items',
] as const
type Table = (typeof tables)[number]
type Snapshot = { high: number; tables: readonly [Table, object[]][] }
const snapshots = new Map<string, Map<number, Snapshot>>()
const uuid =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
const recordId =
  /^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
const subjectPattern = /^sync-fixture-[0-9a-f-]+$/
const fixtureControl = '/__record_sync_fixture'

/** Creates one independent database and object store behind the real HTTP API. */
async function createLane(originalsOnly = false) {
  const engine = await startPGlite()
  try {
    await migrate(engine.db)
    await registerDocuments(engine.db)
    const { verification } = await localKey()
    const photos = memoryPhotoStore()
    const app = createApp({
      db: engine.db,
      // This UI lane verifies original downloads through the regular preview fallback.
      photos: originalsOnly
        ? { ...photos, preview: async () => ({ state: 'unavailable' }) }
        : photos,
      clock: systemClock,
      random: systemRandom,
      config: { environment: 'development', updateUrl: null },
      google: developmentVerifier(
        googleVerifier({ clock: systemClock, clientIds: [] }),
        {
          clock: systemClock,
          clientIds: [localAudience],
          jwks: { keys: [verification] },
        },
      ),
      rateLimiter: { allow: async () => true },
      logger: () => undefined,
    })
    return { engine, photos, app }
  } catch (error) {
    await engine.close()
    throw error
  }
}

/** Runs independent restore cases on the same reserved loopback port. */
async function start() {
  const port = Number(process.env.HONOME_RECORD_PORT ?? 8795)
  const lanes = new Map<string, ReturnType<typeof createLane>>()
  const uiTests = process.env.HONOME_RECORD_UI_TESTS === '1'
  let blocksManualRetry = true
  let blockedPuts = 0
  let allowPhotoUploads = false
  const photoGate = Promise.withResolvers<void>()
  const server = createServer(async (incoming, outgoing) => {
    try {
      const url = new URL(incoming.url ?? '/', `http://127.0.0.1:${port}`)
      const paced =
        /^\/transfer\/(stall|slow)\/v1\/photos\/(content|read)$/.exec(
          url.pathname,
        )
      if (paced) {
        await pacePhotoTransfer(
          incoming,
          outgoing,
          paced[1] === 'stall',
          paced[2] === 'content',
        )
        return
      }
      const prefix =
        /^\/(?:seed[0-3]|review|loss|written|selected|ui-retry|ui-photos)(?=\/|$)/.exec(
          url.pathname,
        )?.[0] ?? ''
      url.pathname = url.pathname.slice(prefix.length) || '/'
      if (prefix === '/ui-retry' && uiTests) {
        if (
          incoming.method === 'POST' &&
          url.pathname === '/__record_ui_resume'
        ) {
          blocksManualRetry = false
          outgoing.writeHead(204).end()
          return
        }
        if (blocksManualRetry && url.pathname === '/v1/records/commit') {
          incoming.resume()
          outgoing.writeHead(422).end()
          return
        }
      }
      if (prefix === '/ui-photos' && uiTests) {
        if (
          incoming.method === 'POST' &&
          url.pathname === '/__record_ui_release_photos'
        ) {
          allowPhotoUploads = true
          photoGate.resolve()
          outgoing.writeHead(204).end()
          return
        }
        if (
          !allowPhotoUploads &&
          incoming.method === 'PUT' &&
          url.pathname === '/v1/photos/content'
        ) {
          ++blockedPuts
          await Promise.race([photoGate.promise, once(outgoing, 'close')])
          if (outgoing.destroyed) return
        }
      }
      let lane = lanes.get(prefix)
      if (!lane) {
        lane = createLane(prefix === '/ui-photos' && uiTests)
        lanes.set(prefix, lane)
      }
      const { engine, photos, app } = await lane
      const request = incomingRequest(incoming, url)
      if (
        uiTests &&
        request.method === 'POST' &&
        url.pathname === '/__record_ui_projection'
      ) {
        await writeResponse(
          await uiProjection(engine.db, photos, request, blockedPuts),
          outgoing,
        )
        return
      }
      const response =
        request.method === 'POST' && url.pathname === fixtureControl
          ? await control(engine.db, photos, request)
          : request.method === 'POST' &&
              url.pathname === '/__record_ui_identity' &&
              process.env.HONOME_RECORD_UI_TESTS === '1'
            ? await uiIdentity(request)
            : request.method === 'POST' &&
                url.pathname === '/__record_ui_expire' &&
                process.env.HONOME_RECORD_UI_TESTS === '1'
              ? await uiExpire(engine.db, request)
              : await app.fetch(request, { ip: incoming.socket.remoteAddress })
      if (
        request.method === 'POST' &&
        url.pathname === '/v1/records/commit' &&
        response.ok
      ) {
        const result = (await response.clone().json()) as {
          owner: string
          high: number
        }
        if (uuid.test(result.owner))
          await takeSnapshot(engine.db, result.owner, result.high)
      }
      await writeResponse(response, outgoing)
    } catch {
      if (outgoing.headersSent) outgoing.destroy()
      else {
        outgoing.statusCode = 500
        outgoing.end()
      }
    }
  })
  await new Promise<void>((resolve, reject) => {
    server.once('error', reject)
    server.listen(port, '127.0.0.1', resolve)
  })
  const address = server.address()
  if (!address || typeof address === 'string')
    throw new Error('Expected a loopback port')
  console.log(`READY ${address.port}`)
  const stop = () => {
    server.close(() => {
      void Promise.allSettled(
        [...lanes.values()].map(async (lane) => (await lane).engine.close()),
      )
    })
  }
  process.once('SIGINT', stop)
  process.once('SIGTERM', stop)
}

/** Reads independent server rows and original bytes for the synthetic UI account. */
async function uiProjection(
  db: Db,
  photos: ReturnType<typeof memoryPhotoStore>,
  request: Request,
  blockedPuts: number,
): Promise<Response> {
  const { subject } = (await request.json()) as { subject?: string }
  if (typeof subject !== 'string' || !subjectPattern.test(subject))
    return new Response(null, { status: 400 })
  const result = await db.transaction(async (sql) => {
    const [identity] = await sql.query<{ owner: string }>(
      'select account_id as owner from account_identities where subject=$1',
      [subject],
    )
    if (!identity) return null
    const { owner } = identity
    const rows = await sql.query<{ kind: string; id: string }>(
      `select 'item' as kind, item_id as id from items where account_id=$1
       union all select 'removed', item_id from removed_items where account_id=$1
       union select 'photo', photo_id from photos where account_id=$1
       union select 'photo', photo_id from photo_objects where account_id=$1 and state <> 'retired'
       union all select 'retired', photo_id from photo_objects where account_id=$1 and state='retired'
       union all select 'verified', photo_id from photo_objects
         where account_id=$1 and state='live' and verified_at is not null
       order by kind, id`,
      [owner],
    )
    const prefix = photoKey({ owner, photoId: '' })
    return {
      items: rows.filter(({ kind }) => kind === 'item').map(({ id }) => id),
      removed: rows
        .filter(({ kind }) => kind === 'removed')
        .map(({ id }) => id),
      photoRows: rows
        .filter(({ kind }) => kind === 'photo')
        .map(({ id }) => id),
      retiredPhotos: rows
        .filter(({ kind }) => kind === 'retired')
        .map(({ id }) => id),
      verifiedPhotos: rows
        .filter(({ kind }) => kind === 'verified')
        .map(({ id }) => id),
      objects: [...photos.objects.keys()]
        .filter((key) => key.startsWith(prefix))
        .map((key) => key.slice(prefix.length))
        .sort(),
      blockedPuts,
    }
  })
  return result ? Response.json(result) : new Response(null, { status: 404 })
}

/** Paces or stalls real TCP transfers for the client's inactivity tests. */
async function pacePhotoTransfer(
  incoming: IncomingMessage,
  outgoing: ServerResponse,
  stall: boolean,
  upload: boolean,
) {
  const stop = new AbortController()
  outgoing.once('close', () => stop.abort())
  /** Waits for the next byte window or for the client to close the request. */
  const pause = (ms: number) => delay(ms, undefined, { signal: stop.signal })
  try {
    if (upload) {
      let bytes = 0
      for await (const chunk of incoming) {
        if (!Buffer.isBuffer(chunk) || chunk.some((byte) => byte !== 5)) {
          outgoing.writeHead(400).end()
          return
        }
        bytes += chunk.length
        if (stall) {
          await pause(7000)
          outgoing.destroy()
          return
        }
        await pause(30)
      }
      outgoing.writeHead(bytes === 12 * 1024 * 1024 ? 201 : 400).end()
      return
    }
    const wire = (await new Response(
      Readable.toWeb(incoming) as unknown as ReadableStream<Uint8Array>,
    ).json()) as {
      owner: string
      epoch: string
      photoId: string
    }
    outgoing.writeHead(200, {
      'Content-Type': 'image/jpeg',
      'Content-Length': 12,
      'X-HONOME-Owner': wire.owner,
      'X-HONOME-Epoch': wire.epoch,
      'X-HONOME-Photo-Id': wire.photoId,
      'X-HONOME-Save-Id': '00000000-0000-7000-8000-000000000002',
    })
    outgoing.write(Buffer.from([5]))
    if (stall) {
      await pause(7000)
      outgoing.destroy()
      return
    }
    for (let index = 1; index < 12; index++) {
      await pause(250)
      outgoing.write(Buffer.from([5]))
    }
    outgoing.end()
  } catch (error) {
    if (!stop.signal.aborted) throw error
  }
}

/** Issues a token only to a synthetic account in the opted-in loopback UI fixture. */
async function uiIdentity(request: Request): Promise<Response> {
  const input = (await request.json()) as { nonce?: string; subject?: string }
  if (
    typeof input.nonce !== 'string' ||
    !/^[A-Za-z0-9_-]{20,128}$/.test(input.nonce) ||
    typeof input.subject !== 'string' ||
    !subjectPattern.test(input.subject)
  )
    return new Response(null, { status: 400 })
  const email = `${input.subject}@example.invalid`
  const idToken = await mintLocalToken(input.nonce, input.subject, email)
  return Response.json({ idToken, subject: input.subject, email })
}

/** Revokes sessions of the isolated synthetic subject using the production revocation path. */
async function uiExpire(db: Db, request: Request): Promise<Response> {
  const { subject } = (await request.json()) as { subject?: string }
  if (typeof subject !== 'string' || !subjectPattern.test(subject))
    return new Response(null, { status: 400 })
  const count = await db.transaction(async (sql) => {
    const sessions = await sql.query<{ id: string }>(
      `select s.id from sessions s join account_identities a on a.id=s.identity_id
        where a.subject=$1 and s.revoked_at is null order by s.id`,
      [subject],
    )
    for (const { id } of sessions)
      await revokeSession(sql, id, Date.now(), 'operator')
    return sessions.length
  })
  return new Response(null, { status: count > 0 ? 204 : 404 })
}

/** Preserves streaming request bodies through the same Node bridge as the development API. */
function incomingRequest(incoming: IncomingMessage, url: URL): Request {
  const method = incoming.method ?? 'GET'
  const headers = new Headers()
  for (const [key, value] of Object.entries(incoming.headers)) {
    if (value !== undefined)
      headers.set(key, Array.isArray(value) ? value.join(', ') : value)
  }
  const init: RequestInit & { duplex?: 'half' } = { method, headers }
  if (method !== 'GET' && method !== 'HEAD') {
    init.body = Readable.toWeb(
      incoming,
    ) as unknown as ReadableStream<Uint8Array>
    init.duplex = 'half'
  }
  return new Request(url, init)
}

/** Pipes the development response without changing binary content or its headers. */
async function writeResponse(response: Response, outgoing: ServerResponse) {
  outgoing.writeHead(response.status, Object.fromEntries(response.headers))
  if (response.body) {
    await pipeline(
      Readable.fromWeb(response.body as Parameters<typeof Readable.fromWeb>[0]),
      outgoing,
    )
  } else {
    outgoing.end()
  }
}

/** Reads the identity of a fixture account from the same authenticated database. */
async function fixtureSubject(sql: Sql, owner: string) {
  const [identity] = await sql.query<{ subject: string }>(
    'select subject from account_identities where account_id=$1',
    [owner],
  )
  return identity?.subject
}

/** Snapshots only committed, synthetic account rows, keeping photo bytes in the object store. */
async function takeSnapshot(db: Db, owner: string, high: number) {
  const prior = snapshots.get(owner)
  if (prior?.has(high)) return
  await db.transaction(async (sql) => {
    if (!subjectPattern.test((await fixtureSubject(sql, owner)) ?? '')) return
    const query = tables
      .map(
        (table) =>
          `select '${table}' as name,to_jsonb(t) as value from ${table} t where account_id=$1`,
      )
      .join(' union all ')
    const values = await sql.query<{ name: Table; value: object }>(query, [
      owner,
    ])
    const rows = new Map<Table, object[]>(tables.map((table) => [table, []]))
    for (const { name, value } of values) rows.get(name)?.push(value)
    const history = prior ?? new Map<number, Snapshot>()
    history.set(high, { high, tables: [...rows] })
    snapshots.set(owner, history)
  })
}

/** Exposes fixture-only rewind and projection to the Swift test runner on loopback. */
async function control(
  db: Db,
  photos: ReturnType<typeof memoryPhotoStore>,
  request: Request,
) {
  const input = (await request.json()) as {
    owner?: string
    subject?: string
    action?: string
    through?: number
    photoId?: string
    itemId?: string
    operationId?: string
  }
  const { owner, subject, action, through } = input
  if (
    typeof owner !== 'string' ||
    !uuid.test(owner) ||
    typeof subject !== 'string' ||
    !subjectPattern.test(subject)
  ) {
    return new Response(null, { status: 403 })
  }
  return db.transaction(async (sql) => {
    if ((await fixtureSubject(sql, owner)) !== subject)
      return new Response(null, { status: 403 })
    if (
      (action === 'rewind' || action === 'rewindVoidRemove') &&
      typeof through === 'number' &&
      Number.isSafeInteger(through) &&
      through >= 0
    ) {
      const { itemId, operationId } = input
      if (
        action === 'rewindVoidRemove' &&
        (!itemId ||
          !recordId.test(itemId) ||
          !operationId ||
          !recordId.test(operationId))
      )
        return new Response(null, { status: 400 })
      await rewind(sql, owner, through)
      if (action === 'rewindVoidRemove' && itemId && operationId) {
        await addVoidRemoval(sql, owner, itemId, operationId)
      }
      return Response.json({ items: [], decisions: [], shops: [], removed: [] })
    }
    if (
      (action === 'losePhoto' || action === 'corruptPhoto') &&
      typeof input.photoId === 'string'
    ) {
      const [photo] = await sql.query<{ photoId: string }>(
        `select photo_id as "photoId" from photo_objects
          where account_id=$1 and photo_id=$2 and state='live'`,
        [owner, input.photoId],
      )
      if (!photo) return new Response(null, { status: 404 })
      const key = photoKey({ owner, photoId: photo.photoId })
      if (action === 'corruptPhoto') {
        const original = photos.objects.get(key)
        if (!original) return new Response(null, { status: 404 })
        const damaged = Buffer.from(original)
        damaged[0] = (damaged[0] ?? 0) ^ 1
        photos.objects.set(key, damaged)
      } else {
        photos.objects.delete(key)
      }
      return Response.json({ items: [], decisions: [], shops: [], removed: [] })
    }
    if (
      action === 'losePhotoOnLastPage' &&
      input.photoId &&
      recordId.test(input.photoId)
    ) {
      // A restored checkpoint can precede original verification at the same record sequence.
      const [photo] = await sql.query<{ photoId: string }>(
        `update photo_objects set state='missing', expires_at=null
          where account_id=$1 and photo_id=$2 and state in ('live', 'missing')
          returning photo_id as "photoId"`,
        [owner, input.photoId],
      )
      if (!photo) return new Response(null, { status: 404 })
      // Use smaller valid IDs so the real missing listing reaches the target on the second page.
      await sql.query(
        `insert into photo_objects (account_id, photo_id, item_id, object_key, state)
          select $1::uuid, id, id, 'photos/' || $1::uuid::text || '/' || id::text, 'missing'
          from (select ('00000000-0000-7000-8000-' || lpad(to_hex(i), 12, '0'))::uuid as id
                from generate_series(1, $2::int) i) as earlier`,
        [owner, recordLimits.photosPerHead],
      )
      photos.objects.delete(photoKey({ owner, photoId: photo.photoId }))
      return Response.json({ items: [], decisions: [], shops: [], removed: [] })
    }
    if (action === 'projection')
      return Response.json(await projection(sql, owner))
    if (action === 'finished') {
      snapshots.delete(owner)
      return Response.json({ items: [], decisions: [], shops: [], removed: [] })
    }
    return new Response(null, { status: 400 })
  })
}

/** Restores the latest captured transaction at or below the requested sequence. */
async function rewind(sql: Sql, owner: string, through: number) {
  const history = snapshots.get(owner)
  const target = [...(history?.values() ?? [])]
    .filter(({ high }) => high <= through)
    .sort((a, b) => b.high - a.high)[0]
  for (const table of [...tables].reverse()) {
    await sql.query(`delete from ${table} where account_id=$1`, [owner])
  }
  for (const [table, rows] of target?.tables ?? []) {
    if (rows.length) {
      await sql.query(
        `insert into ${table} select * from jsonb_populate_recordset(null::${table}, $1::jsonb)`,
        [JSON.stringify(rows)],
      )
    }
  }
  for (const seq of history?.keys() ?? []) {
    if (seq > (target?.high ?? 0)) history?.delete(seq)
  }
  await sql.query(
    'update restore_state set epoch=gen_random_uuid() where singleton',
  )
}

/** Emulates the operator's correction in the freshly restored development fixture. */
async function addVoidRemoval(
  sql: Sql,
  owner: string,
  itemId: string,
  op: string,
) {
  const body = voidRemoveRecordBody.parse({
    owner,
    op,
    itemId,
    kind: 'voidRemove',
    changedAt: new Date().toISOString(),
  })
  const bytes = Buffer.from(JSON.stringify(body))
  const digest = createHash('sha256').update(bytes).digest('hex')
  await sql.query('update sync_heads set high=high+1 where account_id=$1', [
    owner,
  ])
  await sql.query(
    `insert into record_changes (account_id, seq, op, kind, item_id, body, digest)
      select account_id, high, $2, 'voidRemove', $3, $4, $5 from sync_heads where account_id=$1`,
    [owner, op, itemId, bytes, digest],
  )
}

/** Projects independent server-side values for the convergence check. */
async function projection(sql: Sql, owner: string) {
  const items = await sql.query(
    `select p.item_id as item,p.photo_id as photo,m.meal_id as meal
      from item_photos p join memberships m using(account_id,item_id)
      where p.account_id=$1 order by p.item_id`,
    [owner],
  )
  const decisions = await sql.query(
    `select d.decision_id as id,d.meal_id as meal,d.kind,d.origin,d.depth::float8 as depth,
      d.previous_id as previous,d.shop_id as shop,d.seq::float8 as seq from place_decisions d
      where d.account_id=$1 and exists(select 1 from memberships m
        where m.account_id=d.account_id and m.meal_id=d.meal_id) order by d.decision_id`,
    [owner],
  )
  const shops = await sql.query(
    `select s.shop_id as id,s.name from shops s where s.account_id=$1 and exists(
      select 1 from place_decisions d join memberships m using(account_id,meal_id)
      where d.account_id=s.account_id and d.shop_id=s.shop_id) order by s.shop_id`,
    [owner],
  )
  const removed = await sql.query<{ item_id: string }>(
    'select item_id from removed_items where account_id=$1 order by item_id',
    [owner],
  )
  return {
    items,
    decisions,
    shops,
    removed: removed.map(({ item_id }) => item_id),
  }
}

await start()
