import { after, test } from 'node:test'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import { attachmentCases } from '../attachment-cases.ts'
import { commitCases } from '../commit-cases.ts'
import { mealMemoCases } from '../meal-memo-cases.ts'
import { pendingPhotoCases, photoCases } from '../photo-cases.ts'
import { photoPreviewCases } from '../photo-preview-cases.ts'
import { pickedPhotoCases } from '../picked-photo-cases.ts'
import { placeViewCases } from '../place-view-cases.ts'
import { readCases } from '../record-cases.ts'
import {
  recordFirstCases,
  recordFirstTransferCases,
} from '../record-first-cases.ts'
import { writtenItemCases } from '../written-item-cases.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
const pool = new pg.Pool({ connectionString: engine.connectionString, max: 4 })
const db = pgDb(pool)
after(async () => {
  await pool.end()
  await engine.close()
})

test('record reads on PostgreSQL', (t) => readCases(t, db))

test('head marks first photo arrivals on its own page', () =>
  pendingPhotoCases(db))

test('photo transfer protocol', (t) => photoCases(t, db))

test('photo preview protocol', (t) => photoPreviewCases(t, db))

test('record first', (t) => recordFirstCases(t, db))
test('record first transfer', (t) => recordFirstTransferCases(t, db))

test('record operations', (t) => commitCases(t, db, true))
test('written items', (t) => writtenItemCases(t, db))
test('picked photos', (t) => pickedPhotoCases(t, db))
test('photo attachments', (t) => attachmentCases(t, db))

test('meal memo operations', (t) => mealMemoCases(t, db, true))

test('shared place decisions', (t) => placeViewCases(t, db))
