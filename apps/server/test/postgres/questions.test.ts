import { after, test } from 'node:test'
import pg from 'pg'
import { pgDb } from '../../src/db/client.ts'
import { concurrentQuestionWrites, questionCases } from '../question-cases.ts'
import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
await engine.start()
after(() => engine.close())
test('meal question sync', (t) => questionCases(t, engine.db))
test('two sessions merge overlapping question batches', {
  timeout: 8000,
}, async (t) => {
  const pool = new pg.Pool({
    connectionString: engine.connectionString,
    max: 2,
    query_timeout: 3000,
  })
  try {
    await concurrentQuestionWrites(t, pgDb(pool))
  } finally {
    await pool.end()
  }
})
