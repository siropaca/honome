import { after, test } from 'node:test'
import { readCases } from '../record-cases.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
after(engine.close)

test('record reads on PostgreSQL', (t) => readCases(t, engine.db))
