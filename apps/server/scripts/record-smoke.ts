import { spawn } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  headers,
  placeRecordBody,
  type RecordEntry,
  routes,
  type saveRecordBody,
} from '@honome/api'
import { winningPlace } from '@honome/domain'
import * as z from 'zod'
import { createApp } from '../src/app.ts'
import { developmentVerifier, googleVerifier } from '../src/auth/google.ts'
import { minute, randomSecret, timeId } from '../src/auth/tokens.ts'
import {
  registerDocuments,
  welcomeStartBundleId,
} from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { type LogEntry, systemClock, systemRandom } from '../src/deps.ts'
import { isPrivateRecordPath } from '../src/log.ts'
import { erasePhotos } from '../src/records/photo-erasure.ts'
import { photoKey } from '../src/records/photo-store.ts'
import { memoryPhotoStore } from './memory-photos.ts'
import { startPGlite } from './pglite.ts'
import { addPhotoFixtureSignature } from './photo-fixture.ts'
import {
  type Dispatch,
  type Reply,
  type Traffic,
  throughRelay,
} from './record-smoke-transport.ts'
import {
  ephemeralTestIssuer,
  localAudience,
  mintLocalToken,
  readLocalKey,
} from './test-issuer.ts'

const development = 'https://honome-api.honome.workers.dev'
const tool = fileURLToPath(
  new URL('../node_modules/.bin/wrangler', import.meta.url),
)
const build = 1000
type Route = keyof typeof routes
type Session = z.infer<(typeof routes)['auth-refresh']['response']>
type Save = z.infer<typeof saveRecordBody>
type Shot = { save: Save; bytes: Buffer }
type Operation = { op: string; kind: string; body: string; digest: string }

class FailedCheck extends Error {}

class R2Skipped extends FailedCheck {}

class UnexpectedStatus extends FailedCheck {
  readonly status: number

  constructor(label: string, status: number) {
    super(`${label} HTTP ${status}`)
    this.status = status
  }
}

/** Throws only a fixed diagnostic with no wire content. */
function verify(condition: unknown, label: string): asserts condition {
  if (!condition) throw new FailedCheck(label)
}

/** Encodes an exact wire command for replay without reserializing it later. */
function operation<T extends { op: string; kind: string }>(
  value: T,
): Operation {
  const body = JSON.stringify(value)
  return { op: value.op, kind: value.kind, body, digest: hash(body) }
}

/** Calculates the expected checksum independently of the storage adapter. */
function hash(bytes: string | Buffer) {
  return createHash('sha256').update(bytes).digest('hex')
}

/** Checks the response contract without ever printing a failing payload. */
function parse<T>(
  schema: z.ZodType<T>,
  reply: Reply,
  label: string,
  status = 200,
): T {
  if (reply.status !== status) throw new UnexpectedStatus(label, reply.status)
  const decoded = schema.safeParse(JSON.parse(reply.bytes.toString()))
  verify(decoded.success, `${label} 応答の型`)
  return decoded.data
}

/** Extracts only a machine-readable problem code. */
function problem(reply: Reply) {
  if (reply.status < 400) return null
  return z
    .object({ code: z.string() })
    .parse(JSON.parse(reply.bytes.toString())).code
}

/** Calls Wrangler only for one checked key, without inheriting account or token overrides. */
async function mutateR2(key: string, original: Buffer, replacement?: Buffer) {
  verify(/^photos\/[a-f0-9-]{36}\/[a-f0-9-]{36}$/.test(key), 'R2 キーの形式')
  const directory = await mkdtemp(join(tmpdir(), 'honome-smoke-'))
  const object = `honome-dev-photos/${key}`
  const artifact = join(directory, 'object')
  /** Uses the existing named profile from an empty working directory. */
  async function wrangler(action: string, file: boolean) {
    try {
      const result = await new Promise<number | null>((resolve, reject) => {
        const child = spawn(
          tool,
          [
            'r2',
            'object',
            action,
            object,
            '--remote',
            '--profile',
            'honome-dev',
            ...(file ? ['--file', artifact] : []),
          ],
          {
            cwd: directory,
            env: {
              HOME: process.env.HOME,
              PATH: process.env.PATH,
              CI: '1',
              CLOUDFLARE_AUTH_PROFILE: 'honome-dev',
              WRANGLER_SEND_METRICS: 'false',
              WRANGLER_WRITE_LOGS: 'false',
              WRANGLER_LOG_PATH: join(directory, 'wrangler.log'),
            },
            stdio: 'ignore',
          },
        )
        child.once('error', reject)
        child.once('close', resolve)
      })
      if (result !== 0) throw new Error('wrangler failed')
    } catch {
      throw new R2Skipped(
        '既存プロファイルで R2 の単一オブジェクト操作を確認できない',
      )
    }
  }
  try {
    await wrangler('get', true)
    verify(
      (await readFile(artifact)).equals(original),
      'R2 元のバイト列が一致せず対象を確認できない',
    )
    if (replacement) {
      await writeFile(artifact, replacement)
      await wrangler('put', true)
    } else {
      await wrangler('delete', false)
    }
  } finally {
    await rm(directory, { recursive: true, force: true })
  }
}

/** Reports only the synthetic ID through a terminal or private recovery file. */
async function reportRecoveryId(owner: string) {
  try {
    await writeFile('/dev/tty', `${owner}\n`, { flag: 'r+' })
  } catch {
    const directory = await mkdtemp(join(tmpdir(), 'honome-smoke-recovery-'))
    const path = join(directory, 'account-id')
    try {
      await writeFile(path, `${owner}\n`, { mode: 0o600, flag: 'wx' })
    } catch (error) {
      await rm(directory, { recursive: true, force: true })
      throw error
    }
    console.error(`片付け用のファイル ${path}`)
  }
}

/** Runs synthetic requests in one isolated database or against the fixed development origin. */
export async function runRecordSmoke(
  remote: boolean,
  wrapLocalDispatch?: (dispatch: Dispatch) => Dispatch,
) {
  const issuer = remote ? await readLocalKey() : await ephemeralTestIssuer()
  const db = remote ? undefined : await startPGlite()
  const store = memoryPhotoStore()
  const logs: LogEntry[] = []
  const privateValues: string[] = []
  const written = new Set<Shot>()
  const active = new Set<Shot>()
  const sessions = new Map<string, Session>()
  let created = false
  let skipped = false
  let cleanupFailed = false
  let scenariosFinished = false
  let logCheckFailed = false
  let cleanup: (() => Promise<void>) | undefined
  let completed = 0
  let clockOffset = 0
  let owner = ''
  let epoch = ''
  const time = () => Date.now() + clockOffset
  const id = () => timeId(time(), systemRandom)
  const now = () => new Date(time()).toISOString()
  const subject = `record-smoke-${crypto.randomUUID()}`
  const email = `${subject}@example.invalid`
  const origin = remote ? development : 'http://127.0.0.1'
  const clock = { ...systemClock, now: time }
  /** Reports outcomes using fixed scenario names. */
  function passed(label: string) {
    completed++
    console.log(`通過 ${label}`)
  }
  try {
    let dispatch: Dispatch
    if (db) {
      await migrate(db.db)
      await registerDocuments(db.db)
      const app = createApp({
        db: db.db,
        photos: store,
        clock,
        random: systemRandom,
        config: { environment: 'development', updateUrl: null },
        google: developmentVerifier(googleVerifier({ clock, clientIds: [] }), {
          clock,
          clientIds: [localAudience],
          jwks: { keys: [issuer.verification] },
        }),
        rateLimiter: { allow: async () => true },
        logger: (entry) => logs.push(entry),
      })
      dispatch = async (request) => app.fetch(request)
      if (wrapLocalDispatch) dispatch = wrapLocalDispatch(dispatch)
    } else {
      dispatch = (request) => fetch(request, { redirect: 'error' })
    }

    /** Sends an allowlisted request to the fixed target. */
    async function send(
      route: Route,
      value?: unknown,
      actor?: Session,
      options: {
        data?: Buffer
        fields?: Record<string, string>
        traffic?: Traffic
      } = {},
    ): Promise<Reply> {
      const contract = routes[route]
      const bytes =
        options.data ??
        Buffer.from(value === undefined ? '' : JSON.stringify(value))
      const request = new Request(origin + contract.path, {
        method: contract.method,
        headers: {
          [headers.platform]: 'ios',
          [headers.build]: String(build),
          [headers.channel]: 'direct',
          ...(actor ? { Authorization: `Bearer ${actor.accessToken}` } : {}),
          ...(value === undefined
            ? {}
            : { 'Content-Type': 'application/json' }),
          ...(bytes.length ? { 'Content-Length': String(bytes.length) } : {}),
          ...options.fields,
        },
        signal: AbortSignal.timeout(contract.timeoutSeconds * 1000),
      })
      if (options.traffic) {
        return throughRelay(
          dispatch,
          request,
          bytes,
          options.traffic,
          remote ? 1000 : 5,
        )
      }
      const response = await dispatch(
        new Request(request, {
          body: bytes.length ? Uint8Array.from(bytes) : undefined,
        }),
      )
      return {
        status: response.status,
        bytes: Buffer.from(await response.arrayBuffer()),
      }
    }

    /** Enrolls only a fresh synthetic identity, then uses account-bound reauthentication. */
    async function login() {
      const attemptId = id()
      const secret = randomSecret(systemRandom)
      const secretHash = createHash('sha256')
        .update(Buffer.from(secret, 'base64url'))
        .digest('base64url')
      const attempt = parse(
        routes['auth-attempts'].response,
        await send('auth-attempts', {
          attemptId,
          secretHash,
          ...(owner
            ? { intent: 'reauth', expectedAccountId: owner }
            : {
                intent: 'welcome',
                consent: { bundle: welcomeStartBundleId, agreedAt: now() },
              }),
        }),
        'ログイン準備',
      )
      const token = await mintLocalToken(
        attempt.nonce,
        subject,
        email,
        async () => issuer,
      )
      privateValues.push(secret, token)
      const reply = parse(
        routes['auth-google'].response,
        await send('auth-google', {
          attemptId,
          attemptSecret: secret,
          idToken: token,
        }),
        '架空のログイン',
      )
      verify(
        reply.account.email === email &&
          (owner ? reply.account.id === owner : reply.account.createdNow),
        'この回で新しく作った本人を確認できない',
      )
      if (!owner) created = true
      owner = reply.account.id
      privateValues.push(reply.session.accessToken, reply.session.refreshToken)
      sessions.set(reply.session.id, reply.session)
      return reply.session
    }

    /** Reads the current sequence and missing-photo list for this account alone. */
    async function head(actor: Session) {
      const reply = parse(
        routes['records-head'].response,
        await send('records-head', { owner, cursor: 0, anchor: null }, actor),
        '一覧',
      )
      verify(
        reply.owner === owner && (!epoch || epoch === reply.epoch),
        '一覧の本人と世代',
      )
      return reply
    }

    /** Builds one synthetic capture with no real photo, location, or name. */
    function shot(size = 4096, mealId?: string): Shot {
      const bytes = addPhotoFixtureSignature(randomBytes(size)).subarray(
        0,
        size,
      )
      const saveId = id(),
        itemId = id(),
        photoId = id()
      const at = now()
      const capture = {
        at,
        offsetMin: 0,
        zone: null,
        clockSource: 'capture' as const,
        wallTime: null,
      }
      return {
        bytes,
        save: {
          owner,
          op: saveId,
          kind: 'save',
          changedAt: at,
          saveId,
          pairedPlaceId: null,
          item: {
            ...capture,
            itemId,
            saveId,
            savedAt: at,
            method: 'camera',
            platform: 'ios',
            appVersion: '1',
            build,
            installId: crypto.randomUUID(),
          },
          photo: {
            ...capture,
            photoId,
            sha256: hash(bytes),
            byteCount: size,
            mediaType: 'image/heic',
            pixelW: 1,
            pixelH: 1,
            orientation: 1,
          },
          link: { itemId, photoId, saveId, ordinal: 0 },
          membership: {
            itemId,
            op: saveId,
            mealId: mealId ?? id(),
            saveId,
            action: mealId ? 'add' : 'new',
            basis: 'automatic',
            rule: 1,
            dayKey: at.slice(0, 10),
            shownDecisionId: null,
            choice: 'automatic',
            decidedAt: at,
          },
          location: {
            itemId,
            op: saveId,
            saveId,
            state: 'pending',
            position: null,
            region: null,
            resolvedAt: null,
          },
          shownDecision: null,
          shownShop: null,
        },
      }
    }

    /** Reserves the exact original represented by this capture. */
    function prepare(value: Shot, actor: Session) {
      const { photoId, sha256, byteCount, mediaType } = value.save.photo
      return send(
        'photos-prepare',
        {
          owner,
          epoch,
          photoId,
          sha256,
          byteCount,
          mediaType,
          itemId: value.save.item.itemId,
          saveId: value.save.saveId,
        },
        actor,
      )
    }
    /** Requires the server to request bytes before a PUT. */
    async function needsUpload(value: Shot, actor: Session) {
      active.add(value)
      verify(
        parse(
          routes['photos-prepare'].response,
          await prepare(value, actor),
          '写真の準備',
        ).state === 'upload',
        '写真の準備で再送要求がない',
      )
    }
    /** Transfers a reserved original, tracking only writes made during this run. */
    async function put(value: Shot, actor: Session, traffic?: Traffic) {
      const response = await send('photos-content', undefined, actor, {
        data: value.bytes,
        traffic,
        fields: {
          [headers.owner]: owner,
          [headers.epoch]: epoch,
          [headers.photoId]: value.save.photo.photoId,
          [headers.saveId]: value.save.saveId,
          'Content-Type': value.save.photo.mediaType,
        },
      })
      if (response.status === 201 || response.upstreamStatus === 201)
        written.add(value)
      return response
    }
    /** Checks that both the body and its checksum match the original. */
    async function exactRead(value: Shot, actor: Session, traffic?: Traffic) {
      const response = await read(value, actor, traffic)
      verify(
        response.status === 200 &&
          response.bytes.equals(value.bytes) &&
          hash(response.bytes) === value.save.photo.sha256,
        `写真取得の照合 HTTP ${response.status}`,
      )
    }
    /** Reads an exact photo using only this run's authenticated owner. */
    function read(value: Shot, actor: Session, traffic?: Traffic) {
      return send(
        'photos-read',
        { owner, epoch, photoId: value.save.photo.photoId },
        actor,
        { traffic },
      )
    }
    /** Confirms one preserved operation envelope and verifies the receipt belongs to it. */
    async function commit(command: Operation, actor: Session) {
      const response = parse(
        routes['records-commit'].response,
        await send(
          'records-commit',
          { owner, epoch, operations: [command] },
          actor,
        ),
        '確定',
      )
      const result = response.results[0]
      verify(
        response.owner === owner &&
          response.epoch === epoch &&
          result?.op === command.op,
        '確定の本人と操作',
      )
      return result
    }
    /** Verifies transport loss using status at the relay; the sender receives no response bytes. */
    async function dropCommit(command: Operation, actor: Session) {
      const receipt = await send(
        'records-commit',
        { owner, epoch, operations: [command] },
        actor,
        { traffic: 'drop' },
      )
      verify(
        receipt.status === 0 &&
          receipt.upstreamStatus === 200 &&
          receipt.bytes.length === 0,
        '確定の応答喪失を確認',
      )
    }
    /** Publishes one original or reconciles the same operation after repair. */
    async function save(value: Shot, actor: Session) {
      const cmd = operation(value.save)
      active.add(value)
      const result = await commit(cmd, actor)
      verify(
        result.result === 'committed' &&
          result.entry?.body === cmd.body &&
          result.entry.digest === cmd.digest,
        '保存の完全一致',
      )
      return result.entry.seq
    }
    /** Reads the whole small scenario from the beginning and rejects truncated pages. */
    async function changes(actor: Session): Promise<RecordEntry[]> {
      const { high } = await head(actor)
      const page = parse(
        routes['records-changes'].response,
        await send(
          'records-changes',
          { owner, epoch, after: 0, anchor: null, through: high },
          actor,
        ),
        '変更一覧',
      )
      verify(
        !page.more &&
          page.entries.length === high &&
          page.owner === owner &&
          page.entries.every((entry, index) => entry.seq === index + 1),
        '変更一覧の件数と連番',
      )
      return page.entries
    }
    /** Builds a removal of a shot allocated in this run. */
    function removal(value: Shot) {
      const at = now()
      return operation({
        owner,
        op: id(),
        kind: 'remove',
        changedAt: at,
        removedAt: at,
        itemId: value.save.item.itemId,
        photoId: value.save.photo.photoId,
      })
    }
    /** Rotates this run's session only. */
    async function refresh(actor: Session) {
      const next = parse(
        routes['auth-refresh'].response,
        await send('auth-refresh', { refreshToken: actor.refreshToken }),
        '鍵の更新',
      )
      privateValues.push(next.accessToken, next.refreshToken)
      sessions.set(next.id, next)
      return next
    }
    /** Revokes only the token families created by this run. */
    async function revoke(actors: Session[]) {
      verify(
        (
          await send('auth-revoke', {
            refreshTokens: actors.map((actor) => actor.refreshToken),
          })
        ).status === 204,
        '鍵の取り消し',
      )
      for (const actor of actors) sessions.delete(actor.id)
    }
    /** Mutates only an object whose successful upload was observed in this run. */
    async function mutate(value: Shot, bytes?: Buffer) {
      if (!written.has(value) || value.save.owner !== owner)
        throw new R2Skipped('今回送った写真であることを確認できない')
      const key = photoKey({ owner, photoId: value.save.photo.photoId })
      if (remote) {
        await mutateR2(key, value.bytes, bytes)
      } else {
        verify(
          store.objects.get(key)?.equals(value.bytes),
          '模擬 R2 の元のバイト列',
        )
        if (bytes) store.objects.set(key, bytes)
        else store.objects.delete(key)
      }
    }

    /** Retires each attempted capture and revokes sessions even if a removal fails. */
    cleanup = async () => {
      try {
        for (const value of active) {
          const command = removal(value)
          for (let actor of [...sessions.values()].reverse()) {
            if (Date.parse(actor.accessTokenExpiresAt) <= time()) {
              try {
                actor = await refresh(actor)
              } catch {
                continue
              }
            }
            try {
              const result = await commit(command, actor)
              verify(result.entry?.kind === 'remove', 'この回の品を外す')
              active.delete(value)
              break
            } catch (error) {
              if (!(error instanceof UnexpectedStatus && error.status === 401))
                break
            }
          }
        }
      } finally {
        if (sessions.size > 0) await revoke([...sessions.values()])
      }
    }

    const a = await login()
    let b = await login()
    const first = await head(a)
    verify(
      first.high === 0 && first.needPhotoIds.length === 0,
      '新規アカウントの一覧が空でないため中止',
    )
    epoch = first.epoch

    const lost = shot()
    await needsUpload(lost, a)
    const droppedPut = await put(lost, a, 'drop')
    verify(
      droppedPut.status === 0 && droppedPut.upstreamStatus === 201,
      '応答を失った PUT の着信',
    )
    verify((await put(lost, b)).status === 412, 'PUT 再送の上書き拒否')
    await dropCommit(operation(lost.save), a)
    const lostSave = await save(lost, b)
    verify(
      (await save(lost, a)) === lostSave &&
        (await changes(b)).filter((entry) => entry.kind === 'save').length ===
          1,
      '保存の再送が一件',
    )
    await exactRead(lost, b)
    const removed = removal(lost)
    await dropCommit(removed, a)
    const receipt = await commit(removed, b)
    verify(
      receipt.entry?.body === removed.body &&
        receipt.entry.digest === removed.digest &&
        (await commit(removed, a)).entry?.seq === receipt.entry.seq &&
        (await changes(a)).filter((entry) => entry.kind === 'remove').length ===
          1 &&
        (await read(lost, a)).status === 404,
      '外す応答の再送が一件',
    )
    active.delete(lost)
    passed('PUT・保存・記録から外す操作の応答喪失と再送')

    const anchor = shot(remote ? 2_500_000 : 64_000)
    await needsUpload(anchor, a)
    verify(
      (await put(anchor, a, 'cut')).status === 0,
      '途中切断では返事を受け取らない',
    )
    await needsUpload(anchor, b)
    verify((await put(anchor, b, 'paced')).status === 201, '切断後の低速 PUT')
    await save(anchor, b)
    await exactRead(anchor, a, 'paced')
    passed('途中切断からの再開と低速回線の往復')

    const contested = shot(4096, anchor.save.membership.mealId)
    await needsUpload(contested, a)
    const shopName = crypto.randomUUID()
    privateValues.push(shopName, email)
    /** Creates equal-depth choices in the meal that still contains the anchor. */
    function place(useShop: boolean) {
      const op = id(),
        at = now()
      const shop = useShop
        ? {
            shopId: id(),
            name: shopName,
            createdAt: at,
            createdOp: op,
            saveId: contested.save.saveId,
            position: {
              lat: 0,
              lon: 0,
              accuracyM: null,
              measuredAt: at,
              source: 'device',
              reduced: true,
            },
          }
        : null
      return operation({
        owner,
        op,
        kind: 'place',
        changedAt: at,
        saveId: contested.save.saveId,
        decision: {
          decisionId: op,
          mealId: anchor.save.membership.mealId,
          saveId: contested.save.saveId,
          kind: shop ? 'shop' : 'home',
          shopId: shop?.shopId ?? null,
          region: null,
          origin: 'user',
          surface: 'sheet',
          selectedAt: at,
          previousId: null,
          depth: 1,
        },
        shop,
      })
    }
    const removes = [removal(contested), removal(contested)]
    const places = [place(true), place(false)]
    const requests = [
      commit(removes[0], a),
      commit(removes[1], b),
      commit(places[0], a),
      commit(places[1], b),
      put(contested, a),
      put(contested, b),
    ] as const
    const race = await Promise.all(requests).catch(async (error: unknown) => {
      await Promise.allSettled(requests)
      throw error
    })
    verify(
      race[0].entry &&
        race[0].entry.seq === race[1].entry?.seq &&
        race[2].result === 'committed' &&
        race[3].result === 'committed' &&
        [race[4], race[5]].every((reply) =>
          [201, 409, 412].includes(reply.status),
        ) &&
        [race[4], race[5]].filter((reply) => reply.status === 201).length <= 1,
      '二台の競合結果',
    )
    active.delete(contested)
    verify(
      (await commit(operation(contested.save), b)).result === 'removed' &&
        (await read(contested, a)).status === 404,
      '遅い保存で外した品が戻らない',
    )
    const pages = await Promise.all([changes(a), changes(b)])
    const decisions = pages[0].filter((entry) =>
      places.some((cmd) => entry.op === cmd.op),
    )
    verify(
      JSON.stringify(pages[0]) === JSON.stringify(pages[1]) &&
        decisions.length === 2 &&
        decisions.every((entry) =>
          places.some(
            (cmd) => entry.body === cmd.body && entry.digest === cmd.digest,
          ),
        ) &&
        pages[0].filter((entry) => removes.some((cmd) => entry.op === cmd.op))
          .length === 1,
      '二台の一覧、削除一件、同じ深さの決定の順',
    )
    const mealId = anchor.save.membership.mealId
    for (const page of pages) {
      const received = page.filter((entry) =>
        places.some((cmd) => cmd.op === entry.op),
      )
      const projected = received.map((entry) => {
        verify(entry.body !== null, '受信した場所の原文')
        const value = placeRecordBody.parse(JSON.parse(entry.body)).decision
        return {
          ...value,
          id: value.decisionId,
          seq: entry.seq,
          localOrder: null,
        }
      })
      verify(
        winningPlace({ mealId, decisions: projected }) === decisions[0].op,
        '同じ深さでは先に確定した場所が優先',
      )
    }
    passed('二台からの削除・場所・PUT の競合')

    let replacement = await login()
    const resumed = shot()
    await needsUpload(resumed, a)
    if (!remote) {
      clockOffset += 61 * minute
      verify((await put(resumed, a)).status === 401, '期限切れの鍵を拒否')
    }
    const rotated = await refresh(a)
    verify(
      (await put(resumed, rotated)).status === 201,
      '更新後の同じ予約での PUT',
    )
    await revoke([rotated])
    verify(
      (
        await send(
          'records-commit',
          { owner, epoch, operations: [operation(resumed.save)] },
          rotated,
        )
      ).status === 401,
      '取り消した鍵での確定を拒否',
    )
    b = await refresh(b)
    await save(resumed, b)
    await exactRead(resumed, b)
    passed(
      remote
        ? '鍵の更新と取り消し後の再開（実期限は未確認）'
        : '期限切れの鍵の更新と取り消し後の再開',
    )

    try {
      const beforeLoss = (await head(b)).high
      await mutate(resumed)
      verify(
        problem(await read(resumed, b)) === 'photo_missing' &&
          (await head(b)).needPhotoIds.includes(resumed.save.photo.photoId),
        '写真の欠落を一覧と取得に反映',
      )
      replacement = await refresh(replacement)
      await needsUpload(resumed, replacement)
      verify(
        (await put(resumed, replacement)).status === 201,
        '欠落した写真の再送',
      )
      await save(resumed, replacement)
      await exactRead(resumed, b)
      verify(
        (await head(b)).high === beforeLoss &&
          (await head(b)).needPhotoIds.length === 0,
        '欠落の解消、重複なし',
      )
      passed('欠落の検出と別の端末からの全バイト復旧')
      const damaged = Buffer.from(resumed.bytes)
      damaged[0] ^= 1
      await mutate(resumed, damaged)
      verify(
        problem(await read(resumed, b)) === 'photo_corrupt' &&
          (await head(b)).needPhotoIds.includes(resumed.save.photo.photoId) &&
          (await prepare(resumed, replacement)).status === 409,
        '同長破損の検出と照合待ち',
      )
      passed('同じ長さの破損の検出と照合前の再送拒否')

      if (db) {
        const target = { owner, photoId: resumed.save.photo.photoId }
        const exactKey = photoKey(target)
        const checked = (key: string) =>
          verify(key === exactKey, '模擬消去の対象が違う')
        // The algorithm operates only on the new in-memory database and this one corrupt object.
        const result = await erasePhotos(
          db.db,
          {
            get: async (key) => {
              checked(key)
              const photo = await store.get(target)
              return photo ? { body: photo.body, size: photo.byteCount } : null
            },
            head: async (key) => {
              checked(key)
              return store.objects.has(key) ? {} : null
            },
            delete: async (key) => {
              checked(key)
              store.objects.delete(key)
            },
          },
          clock,
        )
        verify(
          result.completed === 1 && result.missing === 1,
          '模擬消去処理の独立照合',
        )
        await needsUpload(resumed, replacement)
        verify(
          (await put(resumed, replacement)).status === 201,
          '破損照合後の再送',
        )
        await save(resumed, replacement)
        await exactRead(resumed, b)
        verify(
          (await head(b)).high === beforeLoss &&
            (await head(b)).needPhotoIds.length === 0,
          '破損復旧の完了、重複なし',
        )
        passed('模擬消去で同長破損を照合した後の全バイト復旧')
      }
    } catch (error) {
      if (!remote || !(error instanceof R2Skipped)) throw error
      skipped = true
      console.log(`見送り R2 の残りの確認。 ${error.message}`)
    }

    scenariosFinished = true
  } finally {
    // Cleanup errors are recorded separately so the primary check keeps its original failure.
    try {
      await cleanup?.()
    } catch {
      cleanupFailed = true
    }
    if (active.size > 0 || sessions.size > 0) {
      cleanupFailed = true
      console.error(
        `片付け未確認。品 ${active.size} 件、セッション ${sessions.size} 件。`,
      )
      if (remote && created) {
        try {
          await reportRecoveryId(owner)
        } catch {
          console.error('片付け用のアカウント ID を出力できなかった')
        }
      }
    }
    try {
      await db?.close()
    } catch {
      cleanupFailed = true
      console.error('手元のデータベースを閉じられなかった')
    }
    if (db && scenariosFinished && !cleanupFailed) {
      const serialized = JSON.stringify(logs)
      const safeLogs =
        logs.length > 0 &&
        privateValues.every((secret) => !serialized.includes(secret)) &&
        !serialized.includes('"lat":') &&
        !serialized.includes('"lon":') &&
        logs
          .filter((entry) => isPrivateRecordPath(entry.route))
          .every(
            (entry) =>
              entry.accountId === undefined &&
              !Object.hasOwn(entry, 'body') &&
              !Object.hasOwn(entry, 'position'),
          )
      logCheckFailed = !safeLogs
      if (safeLogs) passed('手元のログの秘密・本文・場所の欄')
    }
    console.log(
      `結果 ${completed} 場面通過。作成を確認した架空アカウント ${created ? 1 : 0} 件、外す確認が済んでいない品 ${active.size} 件、PUT 201 を観測した写真 ${written.size} 件。`,
    )
  }
  if (cleanupFailed) throw new FailedCheck('片付けに失敗')
  if (logCheckFailed)
    throw new FailedCheck('手元のログに許可されない項目がある')
  return skipped ? 2 : 0
}

if (import.meta.main) {
  const args = process.argv.slice(2)
  const onDevelopment =
    args.length === 2 &&
    args[0] === '--development' &&
    args[1] === '--allow-synthetic-consent'
  if (!onDevelopment && (args.length !== 1 || args[0] !== '--local')) {
    console.error(
      '使い方: --local または --development --allow-synthetic-consent',
    )
    process.exitCode = 1
  } else {
    try {
      process.exitCode = await runRecordSmoke(onDevelopment)
    } catch (error) {
      console.error(
        error instanceof FailedCheck
          ? error.message
          : '内部処理または通信に失敗',
      )
      process.exitCode = 1
    }
  }
}
