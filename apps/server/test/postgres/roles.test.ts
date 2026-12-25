import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import { migrate, readMigrations } from '../../src/db/migrate.ts'
import type { Db } from '../../src/deps.ts'
import {
  type ErasureBucket,
  erasePhotos,
} from '../../src/records/photo-erasure.ts'
import { expireUsage } from '../../src/usage/expiry.ts'

for (const method of ['upgrade', 'restore'] as const) {
  test(`the deployment grant step covers a stage 2 ${method} as migrator`, async () => {
    const target = process.env.HONOME_TEST_DATABASE_URL
    assert.ok(
      target,
      'Set HONOME_TEST_DATABASE_URL to the isolated test Postgres',
    )
    const name = `honome_roles_${crypto.randomUUID().replaceAll('-', '')}`
    const admin = new pg.Pool({ connectionString: target, max: 1 })
    const restored = new URL(target)
    restored.pathname = `/${name}`
    const pool = new pg.Pool({ connectionString: restored.href, max: 1 })
    try {
      await admin.query(`create database ${name}`)
      const db = pgDb(pool)
      const roles = await readFile(
        new URL('../../../../infra/db/roles.sql', import.meta.url),
        'utf8',
      )
      const connection = new URL(restored)
      connection.searchParams.set('options', '-c role=migrator')
      /** Runs one of the actual database steps without the Worker deployment. */
      function run(script: string) {
        execFileSync(process.execPath, [script], {
          env: { ...process.env, DATABASE_URL: connection.href },
          stdio: 'pipe',
        })
      }
      if (method === 'upgrade') {
        await db.query(roles)
        const [first] = await readMigrations()
        await db.transaction(async (sql) => {
          await sql.query('set local role migrator')
          await sql.query(first.sql)
          await sql.query(`create table schema_migrations (
          version text primary key, sha256 text not null, applied_at timestamptz not null default now()
        )`)
          await sql.query(
            'insert into schema_migrations(version, sha256) values($1,$2)',
            [first.version, first.sha256],
          )
        })
        run('scripts/grant-database.ts')
      } else {
        await migrate(db)
        await db.query(roles)
        // Restore without inherited ACLs, then hand the restored relations to their migration owner.
        await db.query(`do $$
        declare relation record;
        begin
          for relation in select relname, relkind from pg_class where relnamespace='public'::regnamespace
            and relkind in ('r','v') loop
            execute format('alter %s public.%I owner to migrator',
              case when relation.relkind='v' then 'view' else 'table' end, relation.relname);
          end loop;
        end $$`)
      }
      await db.query('create table unrelated_fixture(id int)')
      run('scripts/migrate.ts')
      await assert.rejects(
        db.transaction(async (sql) => {
          await sql.query('set local role app')
          await sql.query('select 1 from photo_objects')
        }),
        { code: '42501' },
      )
      await db.transaction(async (sql) => {
        await sql.query('set local role migrator')
        await sql.query('grant delete on removed_items to app')
        await sql.query(
          'grant update (object_key) on photo_objects to photo_eraser',
        )
        await sql.query('grant select on items to photo_eraser')
      })
      run('scripts/grant-database.ts')
      run('scripts/grant-database.ts')
      run('scripts/register-documents.ts')
      const allowed = [
        [
          'app',
          'select * from sync_heads, record_changes, items, current_meal_places where false',
        ],
        ['app', 'update sync_heads set high=0 where false'],
        ['app', 'select * from usage_events where false'],
        ['backup_reader', 'select * from usage_events where false'],
        [
          'usage_eraser',
          'select event_id, expires_at from usage_events where false',
        ],
        [
          'app',
          "update record_changes set kind='purged', body=null, digest=null where false",
        ],
        ['app', 'delete from item_locations where false'],
        [
          'photo_eraser',
          'select * from photo_objects, item_photos where false',
        ],
        [
          'photo_eraser',
          "update photo_objects set state='erased', expires_at=null, erased_at=now() where false",
        ],
        [
          'restore_operator',
          'update restore_state set epoch=gen_random_uuid() where false',
        ],
        [
          'backup_reader',
          'select * from record_changes, roll_results where false',
        ],
      ]
      const denied = [
        ['app', 'delete from removed_items where false'],
        ['app', 'update restore_state set epoch=gen_random_uuid() where false'],
        ['app', 'update photo_objects set erased_at=now() where false'],
        [
          'photo_eraser',
          "update photo_objects set object_key='test' where false",
        ],
        ['photo_eraser', 'select * from items where false'],
        ['backup_reader', 'delete from record_changes where false'],
        ['app', 'delete from usage_events where false'],
        ['app', 'update usage_events set detail=null where false'],
        ['backup_reader', 'delete from usage_events where false'],
        ['photo_eraser', 'delete from usage_events where false'],
        [
          'usage_eraser',
          'select account_id, name from usage_events where false',
        ],
        ['usage_eraser', 'delete from photo_objects where false'],
        ['usage_eraser', 'select * from items where false'],
        [
          'usage_eraser',
          'update usage_events set expires_at=now() where false',
        ],
        ['backup_reader', 'select * from unrelated_fixture'],
        ['app', 'select * from unrelated_fixture'],
      ]
      for (const [role, statement] of allowed)
        await db.transaction(async (sql) => {
          await sql.query(`set local role ${role}`)
          await sql.query(statement)
        })
      for (const [role, statement] of denied)
        await assert.rejects(
          db.transaction(async (sql) => {
            await sql.query(`set local role ${role}`)
            await sql.query(statement)
          }),
          { code: '42501' },
        )
      const account = crypto.randomUUID()
      const photo = crypto.randomUUID()
      const now = Date.now()
      await db.query('insert into accounts(id) values($1)', [account])
      await db.query(
        `insert into photo_objects(account_id,photo_id,item_id,object_key,state,retired_at)
        values($1,$2,$3,$4,'retired',$5)`,
        [
          account,
          photo,
          crypto.randomUUID(),
          `photos/${account}/${photo}`,
          new Date(now - 29 * 86_400_000),
        ],
      )
      await db.transaction(async (sql) => {
        await sql.query('set local role app')
        await sql.query(
          `insert into usage_events(event_id, account_id, name, occurred_at, received_at, expires_at, build)
            values ($1, $2, 'save', $3, $3, $3, 478)`,
          [crypto.randomUUID(), account, new Date(now)],
        )
      })
      const usageOrigin = new URL(restored)
      usageOrigin.searchParams.set('options', '-c role=usage_eraser')
      const usagePool = new pg.Pool({
        connectionString: usageOrigin.href,
        max: 1,
      })
      try {
        assert.deepEqual(
          await expireUsage(pgDb(usagePool), { now: () => now }),
          {
            deleted: 1,
            completed: 1,
            interrupted: 0,
            failedDb: 0,
          },
        )
      } finally {
        await usagePool.end()
      }
      const origin = new URL(restored)
      origin.searchParams.set('options', '-c role=photo_eraser')
      const eraserPool = new pg.Pool({ connectionString: origin.href, max: 1 })
      try {
        const eraser: Db = pgDb(eraserPool)
        const bucket: ErasureBucket = {
          get: async () => null,
          head: async () => null,
          delete: async () => {},
        }
        assert.equal(
          (await erasePhotos(eraser, bucket, { now: () => now })).waiting,
          1,
        )
        assert.equal(
          (await erasePhotos(eraser, bucket, { now: () => now + 20 * 60_000 }))
            .erased,
          1,
        )
      } finally {
        await eraserPool.end()
      }
    } finally {
      await pool.end()
      try {
        await admin.query(`drop database if exists ${name}`)
      } finally {
        await admin.end()
      }
    }
  })
}
