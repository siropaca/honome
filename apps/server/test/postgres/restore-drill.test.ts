import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { routes } from '@honome/api'
import { withDatabase } from '../../scripts/database.ts'
import { restoreDatabase } from '../../scripts/db-restore.ts'
import {
  archiveName,
  verifyDailyBackup,
  verifyWeeklyBackup,
  writeBackup,
} from '../../scripts/operations/backup.ts'
import { localBackupStorage } from '../../scripts/operations/backup-storage.ts'
import {
  databaseSql,
  verifySnapshot,
} from '../../scripts/operations/restore-checks.ts'
import { registerDocuments } from '../../src/consent/bundles.ts'
import { migrate } from '../../src/db/migrate.ts'
import type { Db } from '../../src/deps.ts'
import { commitCommands } from '../../src/records/commit.ts'
import { photoKey } from '../../src/records/photo-store.ts'
import { saveCapture } from '../../src/records/record-data.ts'
import { lockHead, snapshot } from '../../src/records/stream.ts'
import { arrangeMove } from '../arrange-cases.ts'
import {
  capture,
  captureFixtureBytes,
  command,
  editItem,
  place,
} from '../commit-cases.ts'
import { id } from '../record-cases.ts'
import { expectProblem, harness, login, send } from '../support.ts'
import { writtenItem } from '../written-item-cases.ts'

const enabled = process.env.HONOME_RESTORE_DRILL === '1'

/** Opens short-lived connections so template cloning never races a pooled idle session. */
function connection(url: string): Db {
  return {
    query: (statement, params) =>
      withDatabase(url, (db) => db.query(statement, params)),
    transaction: (work) => withDatabase(url, (db) => db.transaction(work)),
  }
}

test('restore rehearsal covers point-in-time and archive recovery with private evidence', {
  skip: !enabled,
}, async (t) => {
  const base = process.env.HONOME_TEST_DATABASE_URL
  assert.ok(base)
  const admin = connection(base)
  const random = crypto.randomUUID().replaceAll('-', '')
  const names = new Set<string>()
  const folder = await mkdtemp(join(tmpdir(), 'honome-restore-test-'))
  /** Builds a test-only database name and optional snapshot clone. */
  async function create(suffix: string, template?: string) {
    const name = `restore_${random}_${suffix}`
    await admin.query(
      `create database ${name}${template ? ` template ${template}` : ''}`,
    )
    names.add(name)
    const url = new URL(base ?? '')
    url.pathname = `/${name}`
    return { db: connection(url.href), name, url: url.href }
  }
  try {
    const live = await create('live')
    await live.db.query(await databaseSql('roles'))
    await live.db.transaction(async (sql) => {
      await sql.query('set local role migrator')
    })
    // Startup assigns ownership via the same connection role used by deployment.
    const ownerUrl = new URL(live.url)
    ownerUrl.searchParams.set('options', '-c role=migrator')
    const owner = connection(ownerUrl.href)
    await migrate(owner)
    await registerDocuments(owner)
    await owner.query(await databaseSql('grants'))

    const clock = new Date('2026-12-25T00:00:00Z')
    const before = await login(harness(live.db), { sub: crypto.randomUUID() })
    const first = capture(before.account.id)
    const shared = capture(before.account.id)
    const unshared = structuredClone(shared)
    shared.photo = first.photo
    shared.link.photoId = first.photo.photoId
    shared.membership.mealId = first.membership.mealId
    shared.membership.action = 'add'
    const second = capture(before.account.id)
    const removed = capture(before.account.id)
    removed.membership.mealId = second.membership.mealId
    removed.membership.action = 'add'
    const objects = new Map<string, Buffer>()
    const initial = await snapshot(live.db, before.account.id)
    await live.db.transaction(async (sql) => {
      const head = await lockHead(sql, before.account.id, initial.epoch)
      for (const item of [first, shared, second, removed]) {
        const body = command(item)
        const key = photoKey({ owner: item.owner, photoId: item.photo.photoId })
        objects.set(key, captureFixtureBytes)
        await sql.query(
          `insert into photo_objects(account_id,photo_id,item_id,save_id,object_key,sha256,byte_count,media_type,state)
          values($1,$2,$3,$4,$5,$6,$7,$8,'live') on conflict do nothing`,
          [
            item.owner,
            item.photo.photoId,
            item.item.itemId,
            item.saveId,
            key,
            item.photo.sha256,
            item.photo.byteCount,
            item.photo.mediaType,
          ],
        )
        await saveCapture(
          sql,
          (item === shared ? unshared : item) as Parameters<
            typeof saveCapture
          >[1],
        )
        if (item === shared) {
          await sql.query(
            'update item_photos set photo_id=$3 where account_id=$1 and item_id=$2',
            [item.owner, item.item.itemId, first.photo.photoId],
          )
          await sql.query(
            'delete from photos where account_id=$1 and photo_id=$2',
            [item.owner, unshared.photo.photoId],
          )
        }
        await sql.query(
          `insert into record_changes(account_id,seq,op,kind,save_id,item_id,meal_id,photo_id,body,digest)
          values($1,$2,$3,'save',$3,$4,$5,$6,convert_to($7,'UTF8'),$8)`,
          [
            item.owner,
            ++head.high,
            item.op,
            item.item.itemId,
            item.membership.mealId,
            item.photo.photoId,
            body.body,
            body.digest,
          ],
        )
      }
      await sql.query('update sync_heads set high=$2 where account_id=$1', [
        head.owner,
        head.high,
      ])
    })
    const keptEdit = editItem(before.account.id, first.item.itemId)
    const removedEdit = editItem(before.account.id, removed.item.itemId)
    const voidedRemovalEdit = editItem(before.account.id, shared.item.itemId)
    const archiveOnlyEdit = editItem(before.account.id, first.item.itemId)
    /** Stages an edit in the selected copy independently of the HTTP acceptance tests. */
    async function addEdit(sql: Db, value: ReturnType<typeof editItem>) {
      const wire = command(value)
      await sql.transaction(async (tx) => {
        const head = await lockHead(tx, value.owner, initial.epoch)
        await tx.query(
          `insert into record_changes(account_id,seq,op,kind,item_id,body,digest)
            values($1,$2,$3,'edit',$4,convert_to($5,'UTF8'),$6)`,
          [
            value.owner,
            head.high + 1,
            wire.op,
            value.itemId,
            wire.body,
            wire.digest,
          ],
        )
        await tx.query('update sync_heads set high=$2 where account_id=$1', [
          value.owner,
          head.high + 1,
        ])
      })
    }
    await addEdit(live.db, keptEdit)
    await addEdit(live.db, removedEdit)
    await addEdit(live.db, voidedRemovalEdit)
    const questionMeal = id()
    await live.db.query(
      `insert into meal_questions(account_id,meal_id,asked_at,offset_min)
       values($1,$2,$3,540)`,
      [before.account.id, questionMeal, clock],
    )
    const point = await create('point', live.name)
    await live.db.query(
      "update meal_questions set ended_at=asked_at,reason='opened' where meal_id=$1",
      [questionMeal],
    )
    const store = localBackupStorage(folder)
    const backupLogin = new URL(live.url)
    const reader = `restore_reader_${random}`
    await live.db.query(`create role ${reader} login in role backup_reader`)
    t.after(() => admin.query(`drop role ${reader}`))
    backupLogin.username = reader
    backupLogin.searchParams.set('sslmode', 'disable')
    const dump = await writeBackup(backupLogin.href, store, clock.getTime())
    assert.ok(dump.bytes > 0)
    await assert.rejects(writeBackup(backupLogin.href, store, clock.getTime()))
    assert.equal(
      (await verifyDailyBackup(store, clock.getTime(), true)).completed,
      1,
    )
    await assert.rejects(verifyDailyBackup(store, clock.getTime(), false))
    await assert.rejects(
      verifyDailyBackup(
        {
          ...store,
          size: async (name) =>
            name === archiveName(clock.getTime()) ? 49 : 100,
        },
        clock.getTime(),
        false,
      ),
    )
    assert.equal(
      (
        await verifyDailyBackup(
          {
            ...store,
            size: async (name) =>
              name === archiveName(clock.getTime()) ? 50 : 100,
          },
          clock.getTime(),
          false,
        )
      ).completed,
      1,
    )
    const fromDump = await create('dump')
    const weekly = await create('weekly')
    const baseline = await create('baseline')
    const copies = { current: weekly.url, previous: baseline.url }
    await assert.rejects(
      verifyWeeklyBackup(store, clock.getTime(), copies, false),
    )
    await store.create(
      archiveName(clock.getTime(), 7),
      join(folder, archiveName(clock.getTime())),
    )
    const checked = await verifyWeeklyBackup(
      store,
      clock.getTime(),
      copies,
      false,
    )
    assert.equal(checked.accounts, 1)
    assert.equal(checked.consents, 4)
    assert.ok('badEdits' in checked)
    assert.equal(checked.badEdits, 0)
    await addEdit(live.db, archiveOnlyEdit)

    const removals = new Map<string, string>()
    const later = await login(harness(live.db), { sub: crypto.randomUUID() })
    await live.db.transaction(async (sql) => {
      const state = await lockHead(sql, before.account.id, initial.epoch)
      for (const item of [shared, removed]) {
        const body = {
          owner: item.owner,
          op: id(),
          kind: 'remove' as const,
          changedAt: clock.toISOString(),
          removedAt: clock.toISOString(),
          itemId: item.item.itemId,
          photoId: item.photo.photoId,
        }
        removals.set(item.item.itemId, body.op)
        await commitCommands(
          sql,
          state,
          [{ body, wire: { ...command(body), kind: 'remove' } }],
          {},
          clock,
        )
      }
    })
    const provisioner = `restore_admin_${random}`
    const restoreLogin = `restore_login_${random}`
    await admin.query(`create role ${provisioner} login createrole`)
    await admin.query(`create role ${restoreLogin} login in role migrator`)
    await admin.query(
      `grant app, migrator to ${provisioner} with admin true, inherit false, set false`,
    )
    t.after(async () => {
      await admin.query(
        `revoke app from app_development granted by ${provisioner}`,
      )
      await admin.query(`drop role ${restoreLogin}, ${provisioner}`)
    })
    for (const target of [point, fromDump])
      await admin.query(`alter database ${target.name} owner to ${provisioner}`)
    /** Connects as a specific fixture role instead of the test cluster superuser. */
    function loginUrl(url: string, username: string) {
      const value = new URL(url)
      value.username = username
      return value.href
    }
    await t.test(
      'a login without SET ROLE is rejected before restoring any tables',
      async () => {
        const adminUrl = loginUrl(fromDump.url, provisioner)
        let downloaded = false
        await assert.rejects(
          restoreDatabase(
            connection(adminUrl),
            connection(loginUrl(fromDump.url, reader)),
            undefined,
            {
              path: join(folder, archiveName(clock.getTime())),
              connection: adminUrl,
              download: async () => {
                downloaded = true
              },
            },
          ),
          /roles/,
        )
        assert.equal(downloaded, false)
        assert.equal(
          (
            await fromDump.db.query(
              "select 1 from pg_class where relnamespace='public'::regnamespace and relkind='r'",
            )
          ).length,
          0,
        )
      },
    )
    for (const target of [point, fromDump]) {
      await t.test(
        target === point ? 'point-in-time snapshot' : 'daily archive',
        async () => {
          const result = await restoreDatabase(
            connection(loginUrl(target.url, provisioner)),
            connection(
              loginUrl(
                target.url,
                target === fromDump ? provisioner : restoreLogin,
              ),
            ),
            connection(backupLogin.href),
            target === fromDump
              ? {
                  path: join(folder, archiveName(clock.getTime())),
                  connection: loginUrl(target.url, provisioner),
                }
              : undefined,
          )
          assert.equal(result.accounts, 2)
          assert.equal(result.consents, 8)
          assert.equal(result.meals, 2)
          assert.equal(result.memberships, 2)
          assert.equal(result.photoLinks, 2)
          assert.equal(result.removals, 2)
          assert.equal(result.activeSessions, 0)
          assert.deepEqual(
            await target.db.query(
              'select asked_at,ended_at,reason from meal_questions where account_id=$1 and meal_id=$2',
              [before.account.id, questionMeal],
            ),
            [
              {
                asked_at: clock,
                ended_at: target === point ? null : clock,
                reason: target === point ? null : 'opened',
              },
            ],
          )
          assert.notEqual(
            (await snapshot(target.db, before.account.id)).epoch,
            initial.epoch,
          )
          assert.equal((await snapshot(target.db, before.account.id)).high, 9)
          assert.equal(result.badEdits, 0)
          const edits = await target.db.query(
            `select op,kind,convert_from(body,'UTF8') as body,digest from record_changes
             where account_id=$1 and op=any($2::uuid[]) order by seq`,
            [
              keptEdit.owner,
              [
                keptEdit.op,
                removedEdit.op,
                voidedRemovalEdit.op,
                archiveOnlyEdit.op,
              ],
            ],
          )
          assert.deepEqual(edits, [
            command(keptEdit),
            { op: removedEdit.op, kind: 'purged', body: null, digest: null },
            {
              op: voidedRemovalEdit.op,
              kind: 'purged',
              body: null,
              digest: null,
            },
          ])
          await expectProblem(
            await send(harness(target.db).app, 'GET', '/v1/me', {
              bearer: before.session.accessToken,
            }),
            'access_token_invalid',
          )
          await expectProblem(
            await send(harness(target.db).app, 'POST', '/v1/auth/refresh', {
              body: { refreshToken: before.session.refreshToken },
            }),
            'session_revoked',
          )
          const [consent] = await target.db.query<{ n: number }>(
            'select count(*)::int n from consent_events where account_id=$1',
            [later.account.id],
          )
          assert.equal(consent.n, 4)
          const [photo] = await target.db.query<{
            state: string
            object_key: string
            sha256: string
          }>(
            'select state,object_key,sha256 from photo_objects where account_id=$1 and photo_id=$2',
            [first.owner, first.photo.photoId],
          )
          assert.equal(photo.state, 'live')
          assert.equal(
            createHash('sha256')
              .update(objects.get(photo.object_key) ?? '')
              .digest('hex'),
            photo.sha256,
          )
          const [retired] = await target.db.query<{
            state: string
            retired_at: Date
          }>(
            'select state,retired_at from photo_objects where account_id=$1 and photo_id=$2',
            [removed.owner, removed.photo.photoId],
          )
          assert.deepEqual(retired, { state: 'retired', retired_at: clock })
          assert.equal(
            (
              await target.db.transaction(async (sql) => {
                await sql.query('set local role migrator')
                return verifySnapshot(sql, true)
              })
            ).grants,
            result.grants,
          )

          await assert.rejects(
            target.db.transaction(async (sql) => {
              await sql.query('set local role backup_reader')
              await sql.query('delete from accounts')
            }),
          )
          await assert.rejects(
            target.db.transaction(async (sql) => {
              await sql.query('set local role photo_eraser')
              await sql.query('select * from record_changes')
            }),
          )
        },
      )
    }
    await t.test(
      'snapshot verification rejects edits for missing or removed items without exposing bodies',
      async () => {
        for (const itemId of [id(), removed.item.itemId]) {
          const wire = command({ ...removedEdit, itemId })
          await assert.rejects(
            point.db.transaction(async (sql) => {
              await sql.query(
                `update record_changes set kind='edit',item_id=$3,body=convert_to($4,'UTF8'),digest=$5
               where account_id=$1 and op=$2`,
                [removedEdit.owner, wire.op, itemId, wire.body, wire.digest],
              )
              await sql.query('set local role migrator')
              await verifySnapshot(sql, true)
            }),
            { message: /badEdits/ },
          )
        }
      },
    )
    await t.test(
      'only an approved mistaken removal is voided and survives a second restoration',
      async () => {
        const prior = await create('void', weekly.name)
        const op = removals.get(shared.item.itemId)
        assert.ok(op)
        const decision = {
          accountId: shared.owner,
          itemId: shared.item.itemId,
          op,
        }
        const firstRestore = await restoreDatabase(
          prior.db,
          prior.db,
          live.db,
          undefined,
          [decision],
        )
        assert.equal(firstRestore.voidsRestored, 1)
        assert.equal(firstRestore.removals, 1)
        assert.equal(firstRestore.memberships, 3)
        assert.equal(firstRestore.badEdits, 0)
        const next = await create('revoid', weekly.name)
        const secondRestore = await restoreDatabase(next.db, next.db, prior.db)
        assert.equal(secondRestore.voidsRestored, 1)
        assert.equal(secondRestore.removals, 1)
        assert.equal(secondRestore.memberships, 3)
        assert.equal(secondRestore.badEdits, 0)
        for (const target of [prior, next]) {
          assert.deepEqual(
            await target.db.query(
              `select op,kind,convert_from(body,'UTF8') as body,digest from record_changes
               where account_id=$1 and item_id=$2 and op=$3`,
              [
                voidedRemovalEdit.owner,
                voidedRemovalEdit.itemId,
                voidedRemovalEdit.op,
              ],
            ),
            [command(voidedRemovalEdit)],
          )
        }
      },
    )
    await t.test(
      'verifies written membership and preserves a moved meal when its removal is voided',
      async () => {
        const source = await create('written_source', weekly.name)
        const fixture = harness(source.db)
        const client = await login(fixture)
        const owner = client.account.id
        const { epoch } = await snapshot(source.db, owner)
        const written = writtenItem(owner, id())
        const write = command(written)
        const move = arrangeMove(
          owner,
          written.item.itemId,
          written.membership.mealId,
        )
        const choice = command(place(owner, move.to))
        const memo = {
          owner,
          op: id(),
          kind: 'mealMemo',
          changedAt: '2026-12-31T10:01:00.000Z',
          mealId: move.to,
          installId: crypto.randomUUID(),
          build: 1129,
          offsetMin: 0,
          memo: { value: 'Fixture moved written meal' },
        }

        /** Commits one fixture operation before snapshotting the database. */
        async function accept(operation: ReturnType<typeof command>) {
          const route = routes['records-commit']
          const response = await send(fixture.app, 'POST', route.path, {
            bearer: client.session.accessToken,
            body: { owner, epoch, operations: [operation] },
          })
          assert.equal(response.status, 200, await response.clone().text())
          assert.equal(
            route.response.parse(await response.json()).results[0].result,
            'committed',
          )
        }

        for (const operation of [write, command(move), choice, command(memo)])
          await accept(operation)
        const valid = await source.db.transaction((sql) =>
          verifySnapshot(sql, false),
        )
        assert.equal(valid.badMemberships, 0)
        await assert.rejects(
          source.db.transaction(async (sql) => {
            await sql.query(
              'delete from item_photos where account_id=$1 and item_id=$2',
              [second.owner, second.item.itemId],
            )
            await verifySnapshot(sql, false)
          }),
          /badMemberships: 1/,
        )

        const removed = await create('written_removed', source.name)
        const voided = await create('written_voided', source.name)
        const removal = command({
          owner,
          op: id(),
          kind: 'remove',
          itemId: written.item.itemId,
          photoId: null,
          changedAt: memo.changedAt,
          removedAt: memo.changedAt,
        })
        await accept(removal)
        await accept(
          command({
            ...memo,
            op: id(),
            changedAt: '2026-12-31T10:02:00.000Z',
            memo: { value: null },
          }),
        )

        const ops = [write, choice, command(memo)]
        const readChanges = `select op,kind,convert_from(body,'UTF8') as body,digest
          from record_changes where account_id=$1 and op=any($2::uuid[]) order by seq`
        const params = [owner, ops.map(({ op }) => op)]
        const replay = await restoreDatabase(removed.db, removed.db, source.db)
        assert.equal(replay.removalsRestored, 1)
        assert.deepEqual(
          await removed.db.query(readChanges, params),
          ops.map(({ op }) => ({
            op,
            kind: 'purged',
            body: null,
            digest: null,
          })),
        )
        const cancellation = await restoreDatabase(
          voided.db,
          voided.db,
          source.db,
          undefined,
          [{ accountId: owner, itemId: written.item.itemId, op: removal.op }],
        )
        assert.equal(cancellation.voidsRestored, 1)
        assert.deepEqual(cancellation.voidedMealIdsWithHiddenMemo, [move.to])
        assert.deepEqual(await voided.db.query(readChanges, params), ops)
        assert.deepEqual(
          await voided.db.query(
            'select decision_id from place_decisions where account_id=$1 and meal_id=$2',
            [owner, move.to],
          ),
          [{ decision_id: choice.op }],
        )
      },
    )
    await t.test(
      'restores only memo clears, then purges text while retaining anchors',
      async () => {
        const source = await create('memo_source', weekly.name)
        const owner = before.account.id
        const { epoch } = await snapshot(source.db, owner)
        const memo = (
          mealId: string,
          value: string | null,
          changedAt: string,
        ) => ({
          owner,
          op: id(),
          kind: 'mealMemo' as const,
          changedAt,
          mealId,
          installId: crypto.randomUUID(),
          build: 862,
          offsetMin: 0,
          memo: { value },
        })
        const mealId = second.membership.mealId
        const keptMeal = first.membership.mealId
        const earlyNull = memo(mealId, null, '2026-12-22T00:00:00.000Z')
        const text = memo(mealId, 'fixture', '2026-12-23T00:00:00.000Z')
        const apply = async (
          body:
            | typeof text
            | {
                owner: string
                op: string
                kind: 'remove'
                changedAt: string
                removedAt: string
                itemId: string
                photoId: string
              },
          raw?: string,
        ) =>
          source.db.transaction(async (sql) => {
            const state = await lockHead(sql, owner, epoch)
            const { results } = await commitCommands(
              sql,
              state,
              [{ body, wire: { ...command(body, raw), kind: body.kind } }],
              {},
              clock,
            )
            assert.equal(results[0].result, 'committed')
            return results[0].entry?.seq
          })
        await apply(earlyNull)
        const originalSeq = await apply(text)
        const unreadable = memo(mealId, 'unreadable fixture', text.changedAt)
        await apply(unreadable)
        await source.db.query(
          'update record_changes set body=$3 where account_id=$1 and op=$2',
          [owner, unreadable.op, Buffer.from([0xff])],
        )
        const target = await create('memo_target', source.name)
        const voidTarget = await create('memo_void', source.name)
        const clear = memo(mealId, null, clock.toISOString())
        const sourceOnly = memo(keptMeal, 'source fixture', clock.toISOString())
        await apply(clear)
        await apply(
          sourceOnly,
          `${JSON.stringify(sourceOnly).slice(0, -1)},"future":1e200000}`,
        )
        const other = await login(harness(source.db), {
          sub: crypto.randomUUID(),
        })
        const broken = {
          ...memo(id(), null, clock.toISOString()),
          owner: other.account.id,
        }
        await source.db.transaction(async (sql) => {
          const state = await lockHead(sql, broken.owner, epoch)
          await commitCommands(
            sql,
            state,
            [{ body: broken, wire: { ...command(broken), kind: 'mealMemo' } }],
            {},
            clock,
          )
          await sql.query(
            'update record_changes set body=$3 where account_id=$1 and op=$2',
            [broken.owner, broken.op, Buffer.from([0xff])],
          )
        })
        const voidOp = id()
        for (const capture of [second, removed])
          await apply({
            owner,
            op: capture === second ? voidOp : id(),
            kind: 'remove',
            changedAt: clock.toISOString(),
            removedAt: clock.toISOString(),
            itemId: capture.item.itemId,
            photoId: capture.photo.photoId,
          })
        const result = await restoreDatabase(target.db, target.db, source.db)
        assert.equal(result.mealMemoClearsRestored, 1)
        assert.equal(result.unreadableMealMemosSkipped, 2)
        assert.equal(result.badMealMemos, 0)
        const restored = await target.db.query(
          `select seq::float8 as seq,kind,body,digest from record_changes
         where account_id=$1 and op=$2`,
          [owner, text.op],
        )
        assert.deepEqual(restored, [
          { seq: originalSeq, kind: 'purged', body: null, digest: null },
        ])
        const remaining = await target.db.query(
          `select op,kind,convert_from(body,'UTF8') as body,digest from record_changes
         where account_id=$1 and op=any($2::uuid[]) order by seq`,
          [owner, [earlyNull.op, clear.op, sourceOnly.op]],
        )
        assert.deepEqual(remaining, [command(earlyNull), command(clear)])
        const withVoid = await restoreDatabase(
          voidTarget.db,
          voidTarget.db,
          source.db,
          undefined,
          [{ accountId: owner, itemId: second.item.itemId, op: voidOp }],
        )
        assert.equal(withVoid.voidedMealsWithHiddenMemo, 1)
        assert.deepEqual(withVoid.voidedMealIdsWithHiddenMemo, [mealId])
        assert.equal(withVoid.mealMemoClearsRestored, 1)
        assert.doesNotMatch(JSON.stringify(withVoid), /fixture/)
        const hidden = await voidTarget.db.query(
          `select op,kind,convert_from(body,'UTF8') as body,digest from record_changes
            where account_id=$1 and op=any($2::uuid[]) order by seq`,
          [owner, [text.op, clear.op]],
        )
        assert.deepEqual(hidden, [command(text), command(clear)])
        const beforeRepeat = await snapshot(target.db, owner)
        const repeated = await restoreDatabase(target.db, target.db, source.db)
        assert.equal(repeated.mealMemoClearsRestored, 0)
        assert.equal((await snapshot(target.db, owner)).high, beforeRepeat.high)
        const { body, digest } = command(text)
        await assert.rejects(
          target.db.transaction(async (sql) => {
            await sql.query(
              `update record_changes set kind='mealMemo',body=convert_to($3,'UTF8'),digest=$4
            where account_id=$1 and op=$2`,
              [owner, text.op, body, digest],
            )
            await sql.query('set local role migrator')
            await verifySnapshot(sql, true)
          }),
          { message: /badMealMemos/ },
        )
      },
    )
    const conflicted = await create('conflict', point.name)
    const conflictEpoch = (await snapshot(conflicted.db, before.account.id))
      .epoch
    await conflicted.db.query(
      'update account_identities set subject=$1 where account_id=$2',
      [crypto.randomUUID(), before.account.id],
    )
    await assert.rejects(restoreDatabase(conflicted.db, conflicted.db, live.db))
    assert.equal(
      (await snapshot(conflicted.db, before.account.id)).epoch,
      conflictEpoch,
    )
  } finally {
    for (const name of names)
      await admin.query(`drop database ${name} with (force)`)
    await rm(folder, { recursive: true, force: true })
  }
})
