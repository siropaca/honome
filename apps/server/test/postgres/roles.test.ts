import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import { migrate } from '../../src/db/migrate.ts'

/** Applies privileges to migrated tables in a fresh public schema. */
test('a restored database gains the full stage 2 grants from roles.sql', async () => {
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
    await migrate(db)
    const roles = await readFile(
      new URL('../../../../infra/db/roles.sql', import.meta.url),
      'utf8',
    )
    await db.query(roles)
    await db.query(roles)
    const allowed = [
      [
        'app',
        'select * from sync_heads, record_changes, items, current_meal_places where false',
      ],
      ['app', 'update sync_heads set high=0 where false'],
      [
        'app',
        "update record_changes set kind='purged', body=null, digest=null where false",
      ],
      ['app', 'delete from item_locations where false'],
      ['photo_eraser', 'select * from photo_objects, item_photos where false'],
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
  } finally {
    await pool.end()
    try {
      await admin.query(`drop database if exists ${name}`)
    } finally {
      await admin.end()
    }
  }
})
