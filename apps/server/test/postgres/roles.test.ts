import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import pg from 'pg'
import { setupDatabase } from '../../scripts/setup-development-db.ts'
import { pgDb } from '../../src/db/client.ts'
import { migrate, readMigrations } from '../../src/db/migrate.ts'
import type { Db } from '../../src/deps.ts'
import {
  type ErasureBucket,
  erasePhotos,
} from '../../src/records/photo-erasure.ts'
import { expireUsage } from '../../src/usage/expiry.ts'

test('setup provisions and rotates bounded logins as a non-superuser CREATEROLE owner', async () => {
  const connection = process.env.HONOME_TEST_DATABASE_URL
  assert.ok(connection)
  const root = new pg.Pool({ connectionString: connection, max: 1 })
  const name = `honome_setup_${crypto.randomUUID().replaceAll('-', '')}`
  const administrator = 'honome_setup_provisioner'
  const url = new URL(connection)
  url.pathname = `/${name}`
  let admin: pg.Pool | undefined
  try {
    await root.query(`do $$begin
      if not exists (select from pg_roles where rolname='${administrator}') then
        create role ${administrator} login createrole password 'fixture-provisioner';
      end if;
    end$$`)
    // Each disposable cluster may have already run the other role fixtures.
    await root.query(`do $$declare role_name text; begin
      foreach role_name in array array['app','app_development','migrator','config_writer','backup_reader',
        'photo_eraser','restore_operator','honome_setup_migrator','honome_setup_api','honome_setup_photo_eraser'] loop
        if exists (select from pg_roles where rolname=role_name) then
          execute format('grant %I to ${administrator} with admin true, set false, inherit false', role_name);
        end if;
      end loop;
    end$$`)
    await root.query(`create database ${name} owner ${administrator}`)
    url.username = administrator
    url.password = 'fixture-provisioner'
    admin = new pg.Pool({ connectionString: url.href, max: 1 })
    admin.on('error', () => undefined)
    const [identity] = (
      await admin.query(
        'select rolsuper, rolcreaterole from pg_roles where rolname=current_user',
      )
    ).rows
    assert.deepEqual(identity, { rolsuper: false, rolcreaterole: true })
    const target = {
      admin: url,
      administrator,
      loginName: (role: string) => role,
    }
    await admin.query('create table public.other_application(id int)')
    let stoppedAt = ''
    await assert.rejects(
      setupDatabase(target, (stage) => {
        stoppedAt = stage
      }),
    )
    assert.equal(stoppedAt, '開発 DB の宛先と既存の表の確認')
    await admin.query('drop table public.other_application')

    const first = await setupDatabase(target, (stage) => {
      stoppedAt = stage
    }).catch(() => {
      throw new Error(`Setup stopped at ${stoppedAt}`)
    })
    assert.equal(first.migrator.searchParams.get('options'), '-c role=migrator')
    // Exercise the database default role used when an edge rejects startup options.
    await admin.query(
      `alter role honome_setup_migrator in database ${name} set role to migrator`,
    )
    const second = await setupDatabase(target, (stage) => {
      stoppedAt = stage
    }).catch(() => {
      throw new Error(`Setup stopped at ${stoppedAt}`)
    })
    assert.equal(second.migrator.searchParams.has('options'), false)
    for (const kind of ['api', 'migrator', 'eraser'] as const) {
      assert.notEqual(first[kind].password, second[kind].password)
      const obsolete = new pg.Pool({ connectionString: first[kind].href })
      try {
        await assert.rejects(obsolete.query('select 1'), { code: '28P01' })
      } finally {
        await obsolete.end()
      }
    }
  } finally {
    await admin?.end()
    try {
      await root.query(`drop database if exists ${name}`)
    } finally {
      await root.end()
    }
  }
})

for (const method of ['upgrade', 'restore', 'view-upgrade'] as const) {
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
      if (method !== 'restore') {
        await db.query(roles)
        const previous = (await readMigrations()).slice(
          0,
          method === 'view-upgrade' ? 5 : 1,
        )
        await db.transaction(async (sql) => {
          await sql.query('set local role migrator')
          await sql.query(`create table schema_migrations (
          version text primary key, sha256 text not null, applied_at timestamptz not null default now()
        )`)
          for (const file of previous) {
            await sql.query(file.sql)
            await sql.query(
              'insert into schema_migrations(version, sha256) values($1,$2)',
              [file.version, file.sha256],
            )
          }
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
      if (method === 'view-upgrade') {
        // A deployed 0005 view retains its grants and invoker mode across 0006.
        const [view] = await db.query<{ reloptions: string[] }>(
          "select reloptions from pg_class where oid='current_meal_places'::regclass",
        )
        assert.deepEqual(view.reloptions, ['security_invoker=true'])
        for (const role of ['app', 'backup_reader']) {
          await db.transaction(async (sql) => {
            await sql.query(`set local role ${role}`)
            await sql.query('select count(*) from current_meal_places')
          })
        }
      } else {
        await assert.rejects(
          db.transaction(async (sql) => {
            await sql.query('set local role app')
            await sql.query('select 1 from photo_objects')
          }),
          { code: '42501' },
        )
      }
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
        [
          'app',
          'select account_id, event_id, expires_at from usage_events where false',
        ],
        ['app', 'delete from usage_events where false'],
        ['backup_reader', 'select * from usage_events where false'],
        ['app', 'select * from meal_questions where false'],
        [
          'app',
          'insert into meal_questions select * from meal_questions where false',
        ],
        ['app', 'update meal_questions set ended_at=null where false'],
        ['backup_reader', 'select * from meal_questions where false'],
        ['backup_reader', 'select * from current_meal_places where false'],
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
        ['photo_eraser', 'select * from current_meal_places where false'],
        ['restore_operator', 'select * from current_meal_places where false'],
        ['backup_reader', 'delete from record_changes where false'],
        ['app', 'select * from usage_events where false'],
        ['app', 'select name from usage_events where false'],
        ['app', 'update usage_events set detail=null where false'],
        ['backup_reader', 'delete from usage_events where false'],
        ['app', 'delete from meal_questions where false'],
        [
          'backup_reader',
          'update meal_questions set ended_at=null where false',
        ],
        [
          'backup_reader',
          'insert into meal_questions select * from meal_questions where false',
        ],
        ['photo_eraser', 'select * from meal_questions where false'],
        ['photo_eraser', 'delete from usage_events where false'],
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
            values ($1, $2, 'save', $3, $3, $3, 478) on conflict (account_id, event_id) do nothing`,
          [crypto.randomUUID(), account, new Date(now)],
        )
      })
      const usageOrigin = new URL(restored)
      usageOrigin.searchParams.set('options', '-c role=app')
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
        if (method === 'upgrade') {
          const recovered = crypto.randomUUID()
          const bytes = Uint8Array.of(10, 20, 30)
          await db.query(
            `insert into photo_objects(account_id,photo_id,item_id,object_key,state,sha256,byte_count)
             values($1,$2,$3,$4,'corrupt',$5,$6)`,
            [
              account,
              recovered,
              crypto.randomUUID(),
              `photos/${account}/${recovered}`,
              createHash('sha256').update(bytes).digest('hex'),
              bytes.length,
            ],
          )
          await db.transaction(async (sql) => {
            await sql.query('set local role migrator')
            await sql.query(
              'revoke update (verified_at) on photo_objects from photo_eraser',
            )
          })
          await db.transaction(async (sql) => {
            await sql.query('set local role app')
            await sql.query(
              "update photo_objects set state='live', expires_at=null, verified_at=now() where false",
            )
          })
          const recoverBucket: ErasureBucket = {
            ...bucket,
            get: async () => {
              const body = new Response(bytes).body
              assert.ok(body)
              return { body, size: bytes.length }
            },
          }
          const withoutGrant = await erasePhotos(eraser, recoverBucket, {
            now: () => now,
          })
          assert.equal(withoutGrant.failedDb, 1)
          assert.equal(withoutGrant.completed, 0)
          run('scripts/grant-database.ts')
          const later = now + 20 * 60_000
          const withGrant = await erasePhotos(eraser, recoverBucket, {
            now: () => later,
          })
          assert.equal(withGrant.recovered, 1)
          assert.deepEqual(
            await db.query(
              'select state,verified_at from photo_objects where account_id=$1 and photo_id=$2',
              [account, recovered],
            ),
            [{ state: 'live', verified_at: new Date(later) }],
          )
        }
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
