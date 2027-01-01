import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import * as z from 'zod'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import type { Db } from '../src/deps.ts'
import { withDatabase } from './database.ts'
import { configuredBackupStorage } from './operations/backup.ts'
import {
  atStage,
  failureStage,
  OperationFailure,
} from './operations/failure.ts'
import {
  postgresTool,
  verifiedNodeConnection,
  verifiedPostgresUrl,
} from './operations/postgres-tools.ts'
import {
  databaseSql,
  verifyLedger,
  verifySnapshot,
} from './operations/restore-checks.ts'
import {
  mergeRestoreData,
  type VoidRemoval,
} from './operations/restore-data.ts'

/** Prepares a separate database without routing traffic to it. */
export async function restoreDatabase(
  administrator: Db,
  destination: Db,
  source?: Db,
  archive?: {
    path: string
    connection: string
    download?: () => Promise<void>
  },
  voids: readonly VoidRemoval[] = [],
) {
  await atStage('connect', async () => {
    for (const db of [administrator, destination, ...(source ? [source] : [])])
      await db.query('select 1')
  })
  const owner: Db = {
    query: (statement, parameters) => destination.query(statement, parameters),
    transaction: (action) =>
      destination.transaction(async (sql) => {
        await sql.query('set local role migrator')
        return action(sql)
      }),
  }
  await atStage('roles', async () => {
    await administrator.query(await databaseSql('roles'))
    await administrator.transaction(async (sql) => {
      const [membership] = await sql.query<{ can_set: boolean }>(
        "select pg_has_role(current_user, 'migrator', 'SET') as can_set",
      )
      if (!membership?.can_set)
        await sql.query('grant migrator to current_user with set true')
      await sql.query('set local role migrator')
    })
    // Prove the destination login can assume ownership before pg_restore writes any tables.
    await owner.transaction(async () => {})
  })
  if (archive) {
    const [existing] = await atStage('not_empty', () =>
      destination.query(`select 1 from pg_class where relnamespace='public'::regnamespace
      and relkind in ('r','p','v','m','f') limit 1`),
    )
    if (existing) throw new OperationFailure('not_empty')
    await atStage('archive', async () => {
      await archive.download?.()
      await postgresTool('pg_restore', archive.connection, [
        '--no-owner',
        '--no-privileges',
        '--exit-on-error',
        '--single-transaction',
        '--role=migrator',
        '--schema=public',
        '--no-password',
        '--dbname',
        decodeURIComponent(new URL(archive.connection).pathname.slice(1)),
        archive.path,
      ])
    })
  } else {
    // A point-in-time branch can retain a former table owner after its passwords are reset.
    await atStage('roles', () =>
      administrator.transaction(async (sql) => {
        const [ledger] = await sql.query<{ present: boolean }>(
          "select to_regclass('public.schema_migrations') is not null as present",
        )
        if (!ledger?.present) throw new Error('No snapshot ledger')
        await sql.query(`do $$ declare r record;
        begin
          for r in select relname,relkind from pg_class where relnamespace='public'::regnamespace
            and relkind in ('r','p','v','m','f') and relowner<>'migrator'::regrole loop
            execute format('alter %s public.%I owner to migrator',
              case r.relkind when 'v' then 'view' when 'm' then 'materialized view'
              when 'f' then 'foreign table' else 'table' end,r.relname);
          end loop;
          if exists(select 1 from pg_type where oid=to_regtype('public.record_position') and typowner<>'migrator'::regrole) then
            alter type public.record_position owner to migrator;
          end if;
          if exists(select 1 from pg_type where oid=to_regtype('public.record_region') and typowner<>'migrator'::regrole) then
            alter type public.record_region owner to migrator;
          end if;
        end $$`)
      }),
    )
  }
  // A backup can predate an additive migration or the current welcome bundle.
  await atStage('migrate', async () => {
    await owner.transaction((sql) => verifyLedger(sql, true))
    await migrate(owner)
  })
  return atStage('verify', () =>
    owner.transaction(async (sql) => {
      await sql.query('select pg_advisory_xact_lock(67260101)')
      await registerDocuments({
        query: (statement, parameters) => sql.query(statement, parameters),
        transaction: async (action) => action(sql),
      })
      await sql.query(await databaseSql('grants'))
      const [state] = await sql.query<{ epoch: string }>(
        'update restore_state set epoch=gen_random_uuid() where singleton returning epoch',
      )
      if (!state) throw new Error('No restore generation')
      await sql.query(await databaseSql('restore-photo-reservations'))
      await sql.query(await databaseSql('restore-usage-events'))
      const { arrangedOwners, ...carry } = source
        ? await atStage('conflict', () =>
            mergeRestoreData(sql, source, state.epoch, new Date(), voids),
          )
        : {
            accountsRestored: 0,
            consentsRestored: 0,
            removalsRestored: 0,
            voidsRestored: 0,
            mealMemoClearsRestored: 0,
            unreadableMealMemosSkipped: 0,
            voidedMealsWithHiddenMemo: 0,
            voidedMealIdsWithHiddenMemo: [],
            retirementTimeUnknown: 0,
            arrangedOwners: undefined,
          }
      if (!source && voids.length)
        throw new Error('Removal approval requires source evidence')
      await sql.query(
        "update sessions set revoked_at=now(),revoke_reason='restore' where revoked_at is null",
      )
      await sql.query(
        'update refresh_tokens set revoked_at=now() where revoked_at is null',
      )
      await sql.query('delete from access_tokens')
      await sql.query('delete from auth_attempts')
      return { ...carry, ...(await verifySnapshot(sql, true, arrangedOwners)) }
    }),
  )
}

/** Checks direct PostgreSQL destinations, including the branch selected by a PlanetScale login. */
function restoreLocation(connection: string) {
  const url = verifiedPostgresUrl(connection)
  const hostname = url.hostname.toLowerCase().replace(/\.$/, '')
  const planetScale = /\.(?:horizon|pg)\.psdb\.cloud$/.test(hostname)
  const branch = planetScale
    ? /^[a-zA-Z0-9_-]+\.([a-zA-Z0-9_-]+)$/.exec(
        decodeURIComponent(url.username),
      )?.[1]
    : undefined
  if (hostname.endsWith('.psdb.cloud') && !branch)
    throw new OperationFailure('configuration')
  const host = ['localhost', '[::1]', '127.0.0.1'].includes(hostname)
    ? 'loopback'
    : hostname
  const server = branch
    ? `planetscale/${branch}`
    : `${host}/${url.port || '5432'}`
  return { server, branch, database: decodeURIComponent(url.pathname) }
}

/** Stops before connecting if the target is live, the evidence source, or on a different branch from its administrator. */
export function validateRestoreTargets({
  admin,
  target,
  production,
  source,
}: {
  admin: string
  target: string
  production: string
  source?: string
}): void {
  const destination = restoreLocation(target)
  const administrator = restoreLocation(admin)
  const live = restoreLocation(production)
  if (
    administrator.server !== destination.server ||
    administrator.database !== destination.database
  )
    throw new OperationFailure('destination')
  if (
    live.server === destination.server &&
    (live.branch || live.database === destination.database)
  )
    throw new OperationFailure('production')
  if (source) {
    const evidence = restoreLocation(source)
    if (
      evidence.server === destination.server &&
      (evidence.branch || evidence.database === destination.database)
    )
      throw new OperationFailure('source')
  }
}

/** Resolves the restore inputs before any network or database operation. */
async function main() {
  const {
    RESTORE_ADMIN_URL: admin,
    RESTORE_DATABASE_URL: target,
    RESTORE_PRODUCTION_URL: production,
    RESTORE_SOURCE_URL: source,
    RESTORE_SOURCE_UNAVAILABLE: sourceUnavailable,
    RESTORE_ARCHIVE_FILE: file,
    RESTORE_ARCHIVE_NAME: name,
    RESTORE_VOID_REMOVALS: exclusions,
  } = process.env
  if (
    !admin ||
    !target ||
    !production ||
    process.env.RESTORE_CONFIRM_ISOLATED !== 'yes' ||
    Boolean(source) === (sourceUnavailable === 'yes')
  )
    throw new OperationFailure('configuration')
  await atStage('configuration', () =>
    validateRestoreTargets({ admin, target, production, source }),
  )
  const voids = exclusions
    ? z
        .array(
          z.strictObject({
            accountId: z.uuid(),
            itemId: z.uuid(),
            op: z.uuid(),
          }),
        )
        .parse(JSON.parse(exclusions))
    : []
  if ((name && file) || (name && !/^db-\d{4}-\d{2}-\d{2}\.dump$/.test(name)))
    throw new OperationFailure('configuration')
  const folder = name
    ? await mkdtemp(join(tmpdir(), 'honome-restore-'))
    : undefined
  try {
    const path = name && folder ? join(folder, 'snapshot.dump') : file
    const dump = path
      ? {
          path,
          connection: admin,
          download: name
            ? () => configuredBackupStorage(process.env).download(name, path)
            : undefined,
        }
      : undefined
    const counts = await withDatabase(
      verifiedNodeConnection(admin),
      (administrator) =>
        withDatabase(verifiedNodeConnection(target), (destination) => {
          return source
            ? withDatabase(verifiedNodeConnection(source), (current) =>
                restoreDatabase(
                  administrator,
                  destination,
                  current,
                  dump,
                  voids,
                ),
              )
            : restoreDatabase(
                administrator,
                destination,
                undefined,
                dump,
                voids,
              )
        }),
    )
    console.log(
      JSON.stringify({
        event: 'db_restore',
        sourceAvailable: Number(Boolean(source)),
        ...counts,
      }),
    )
  } finally {
    if (folder) await rm(folder, { recursive: true, force: true })
  }
}
if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  try {
    await main()
  } catch (error) {
    console.error(
      JSON.stringify({
        event: 'db_restore',
        failed: 1,
        stage: failureStage(error, 'configuration'),
      }),
    )
    process.exitCode = 1
  }
}
