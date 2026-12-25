import { databaseCommand } from './database.ts'
import { grantTables } from './database-steps.ts'

await databaseCommand(grantTables, '表の権限を確認しました。')
