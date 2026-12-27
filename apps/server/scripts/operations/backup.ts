import { chmod, mkdtemp, rm, stat } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { withDatabase } from '../database.ts'
import {
  type BackupReader,
  type BackupWriter,
  cloudBackupStorage,
  localBackupStorage,
} from './backup-storage.ts'
import { atStage, OperationFailure } from './failure.ts'
import { postgresTool } from './postgres-tools.ts'
import { databaseSql, verifyLedger, verifySnapshot } from './restore-checks.ts'

const day = 86_400_000

/** Uses Japan's calendar day for the daily object name. */
export function archiveName(now: number, daysAgo = 0) {
  return `db-${new Date(now + 9 * 3_600_000 - daysAgo * day).toISOString().slice(0, 10)}.dump`
}

/** Writes a PostgreSQL custom archive through an isolated directory and create-only writer. */
export async function writeBackup(
  connection: string,
  storage: BackupWriter,
  now: number,
) {
  const folder = await mkdtemp(join(tmpdir(), 'honome-dump-'))
  try {
    const file = join(folder, 'snapshot.dump')
    await atStage('dump', () =>
      postgresTool('pg_dump', connection, [
        '--format=custom',
        '--schema=public',
        '--no-owner',
        '--no-privileges',
        '--no-password',
        '--file',
        file,
      ]),
    )
    await chmod(file, 0o600)
    const { size } = await stat(file)
    if (!size) throw new OperationFailure('dump')
    await atStage('storage', () => storage.create(archiveName(now), file))
    return { bytes: size }
  } finally {
    await rm(folder, { recursive: true, force: true })
  }
}

/** Gives success only after the independent reader checks both object sizes. */
export async function verifyDailyBackup(
  storage: BackupReader,
  now: number,
  firstCopy: boolean,
) {
  const [today, yesterday] = await atStage('storage', () =>
    Promise.all([
      storage.size(archiveName(now)),
      storage.size(archiveName(now, 1)),
    ]),
  )
  if (!today || (yesterday === null ? !firstCopy : today * 2 < yesterday))
    throw new OperationFailure('size')
  return { bytes: today, previousBytes: yesterday ?? 0, completed: 1 }
}

/** Restores one archive into an isolated empty DB and checks the original data, before revocation. */
export async function inspectBackup(
  storage: BackupReader,
  name: string,
  admin: string,
  database: string,
  older = false,
) {
  const folder = await mkdtemp(join(tmpdir(), 'honome-verify-'))
  try {
    const file = join(folder, 'snapshot.dump')
    const roles = await databaseSql('roles')
    await withDatabase(admin, (db) => db.query(roles))
    await withDatabase(database, async (db) => {
      if (
        (
          await db.query(
            `select 1 from pg_class where relnamespace='public'::regnamespace and relkind in ('r','p','v','m','f') limit 1`,
          )
        ).length
      )
        throw new OperationFailure('not_empty')
    })
    await atStage('storage', () => storage.download(name, file))
    await atStage('archive', () =>
      postgresTool('pg_restore', database, [
        '--no-owner',
        '--no-privileges',
        '--exit-on-error',
        '--single-transaction',
        '--no-password',
        '--role=migrator',
        '--schema=public',
        '--dbname',
        decodeURIComponent(new URL(database).pathname.slice(1)),
        file,
      ]),
    )
    return await atStage('verify', () =>
      withDatabase(database, (db) =>
        db.transaction(async (sql) => {
          await sql.query('set local role migrator')
          await sql.query(await databaseSql('grants'))
          if (!older) return verifySnapshot(sql, false)
          const migrations = await verifyLedger(sql, true)
          const [counts] = await sql.query<{
            accounts: number
            consents: number
          }>(
            `select (select count(*) from accounts)::int as accounts,
          (select count(*) from consent_events)::int as consents`,
          )
          return { migrations, ...counts }
        }),
      ),
    )
  } finally {
    await rm(folder, { recursive: true, force: true })
  }
}

/** Verifies the newest copy and compares its account and consent counts to the prior week. */
export async function verifyWeeklyBackup(
  store: BackupReader,
  now: number,
  databases: { current: string; previous: string },
  firstWeek: boolean,
) {
  const baseline = archiveName(now, 7)
  const hasBaseline =
    (await atStage('storage', () => store.size(baseline))) !== null
  if (!hasBaseline && !firstWeek) throw new OperationFailure('baseline')
  const latest = await inspectBackup(
    store,
    archiveName(now),
    databases.current,
    databases.current,
  )
  if (hasBaseline) {
    const older = await inspectBackup(
      store,
      baseline,
      databases.previous,
      databases.previous,
      true,
    )
    if (latest.accounts < older.accounts || latest.consents < older.consents)
      throw new OperationFailure('baseline')
  }
  return latest
}

/** Provides the selected reader or writer using an explicitly configured destination. */
export function configuredBackupStorage(env: NodeJS.ProcessEnv) {
  if (Boolean(env.BACKUP_DIRECTORY) === Boolean(env.BACKUP_BUCKET))
    throw new Error('Select one archive store')
  return env.BACKUP_DIRECTORY
    ? localBackupStorage(env.BACKUP_DIRECTORY)
    : cloudBackupStorage(env.BACKUP_BUCKET ?? '')
}
