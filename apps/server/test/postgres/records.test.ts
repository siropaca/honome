import { after, test } from 'node:test'
import { photoCases } from '../photo-cases.ts'
import { readCases } from '../record-cases.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
after(engine.close)

test('record reads on PostgreSQL', (t) => readCases(t, engine.db))

test('photo transfer protocol', (t) => photoCases(t, engine.db))
