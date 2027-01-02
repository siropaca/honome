import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { after, test } from 'node:test'
import { startPGlite } from '../scripts/pglite.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import {
  arrangeAccountErasureCase,
  arrangeCases,
  arrangedRemovalRestoreCase,
  arrangeRestoreCase,
} from './arrange-cases.ts'
import { arrangeMealWriteCases } from './arrange-meal-write-cases.ts'
import { attachmentCases } from './attachment-cases.ts'
import { commitCases } from './commit-cases.ts'
import { mealMemoCases } from './meal-memo-cases.ts'
import { pendingPhotoCases, photoCases } from './photo-cases.ts'
import { photoPreviewCases } from './photo-preview-cases.ts'
import { pickedPhotoCases } from './picked-photo-cases.ts'
import { placeViewCases } from './place-view-cases.ts'
import { readCases } from './record-cases.ts'
import {
  recordFirstCases,
  recordFirstTransferCases,
} from './record-first-cases.ts'
import { writtenItemCases } from './written-item-cases.ts'

const engine = await startPGlite()
after(engine.close)
const provision = await readFile(
  new URL('../../../infra/db/roles.sql', import.meta.url),
  'utf8',
)
const grants = await readFile(
  new URL('../../../infra/db/grants.sql', import.meta.url),
  'utf8',
)
await engine.db.query(provision)
await migrate(engine.db)
await engine.db.query(grants)
await registerDocuments(engine.db)

test('record reads on PGlite', (t) => readCases(t, engine.db))

test('head marks first photo arrivals on its own page', () =>
  pendingPhotoCases(engine.db))

test('photo transfer protocol', (t) => photoCases(t, engine.db))

test('photo preview protocol', (t) => photoPreviewCases(t, engine.db))

test('record first', (t) => recordFirstCases(t, engine.db))
test('record first transfer', (t) => recordFirstTransferCases(t, engine.db))

test('record operations', (t) => commitCases(t, engine.db))
test('written items', (t) => writtenItemCases(t, engine.db))
test('picked photos', (t) => pickedPhotoCases(t, engine.db))
test('photo attachments', (t) => attachmentCases(t, engine.db))

test('arrange operations', (t) => arrangeCases(t, engine.db))
test('arranged meal writes', (t) => arrangeMealWriteCases(t, engine.db))
test('arrange survives restore comparison and replay', () =>
  arrangeRestoreCase(engine.db))
test('arranged removal survives restore and replay of a missing move', () =>
  arrangedRemovalRestoreCase(engine.db))
test('arrange can be erased with its account stream', () =>
  arrangeAccountErasureCase(engine.db))

test('meal memo operations', (t) => mealMemoCases(t, engine.db))

test('stage 2 roles enforce column permissions with actual SQL', async () => {
  const { db } = engine
  await db.transaction(async (sql) => {
    await sql.query('set local role app')
    await sql.query('select epoch from restore_state')
    await sql.query('update sync_heads set high=0 where false')
    await sql.query(
      "update record_changes set kind='purged', body=null, digest=null where false",
    )
  })
  for (const [role, statement] of [
    ['app', 'update restore_state set epoch=gen_random_uuid()'],
    ['app', 'delete from removed_items where false'],
    ['app', 'update photo_objects set erased_at=now() where false'],
    [
      'photo_eraser',
      'insert into photo_objects(account_id) values (gen_random_uuid())',
    ],
    ['photo_eraser', "update photo_objects set object_key='test' where false"],
    ['backup_reader', 'delete from record_changes where false'],
  ]) {
    await assert.rejects(
      db.transaction(async (sql) => {
        await sql.query(`set local role ${role}`)
        await sql.query(statement)
      }),
      { code: '42501' },
    )
  }
  await db.transaction(async (sql) => {
    await sql.query('set local role photo_eraser')
    await sql.query('select 1 from item_photos limit 1')
    await sql.query(
      "update photo_objects set state='erased', expires_at=null, erased_at=now() where false",
    )
  })
  await db.transaction(async (sql) => {
    await sql.query('set local role backup_reader')
    await sql.query('select 1 from record_changes limit 1')
  })
  await db.transaction(async (sql) => {
    await sql.query('set local role restore_operator')
    await sql.query(
      'update restore_state set epoch=gen_random_uuid() where false',
    )
  })
})

test('shared place decisions', (t) => placeViewCases(t, engine.db))
