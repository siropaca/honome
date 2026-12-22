import { migrate } from '../src/db/migrate.ts'
import { databaseCommand } from './database.ts'

await databaseCommand(migrate, '移し替えを確認しました。')
