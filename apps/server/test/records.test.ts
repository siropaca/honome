import { after, test } from 'node:test'
import { startPGlite } from '../scripts/pglite.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { photoCases } from './photo-cases.ts'
import { readCases } from './record-cases.ts'

const engine = await startPGlite()
after(engine.close)
await migrate(engine.db)
await registerDocuments(engine.db)

test('record reads on PGlite', (t) => readCases(t, engine.db))

test('photo transfer protocol', (t) => photoCases(t, engine.db))
