import { registerDocuments } from '../src/consent/bundles.ts'
import { databaseCommand } from './database.ts'

await databaseCommand(registerDocuments, '文書と同意のまとまりを確認しました。')
