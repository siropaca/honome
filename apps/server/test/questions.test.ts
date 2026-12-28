import { after, test } from 'node:test'
import { startPGlite } from '../scripts/pglite.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { questionCases } from './question-cases.ts'

const engine = await startPGlite()
after(engine.close)
await migrate(engine.db)
await registerDocuments(engine.db)
test('meal question sync', (t) => questionCases(t, engine.db))
