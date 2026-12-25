import { after, test } from 'node:test'
import { startPGlite } from '../scripts/pglite.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { erasureCases } from './erasure-cases.ts'

const engine = await startPGlite()
after(engine.close)
await migrate(engine.db)
await registerDocuments(engine.db)
test('photo erasure', (t) => erasureCases(t, engine.db))
