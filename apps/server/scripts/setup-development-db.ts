import { createHash, createHmac, pbkdf2Sync, randomBytes } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { readMigrations } from '../src/db/migrate.ts'
import type { Db, Sql } from '../src/deps.ts'
import { withDatabase } from './database.ts'
import { databaseSteps } from './database-steps.ts'

const logins = {
  migrator: { name: 'honome_setup_migrator', group: 'migrator' },
  api: { name: 'honome_setup_api', group: 'app_development' },
  eraser: { name: 'honome_setup_photo_eraser', group: 'photo_eraser' },
} as const

export interface DatabaseTarget {
  admin: URL
  administrator: string
  loginName(name: string): string
}

export interface DevelopmentConnections {
  migrator: URL
  api: URL
  eraser: URL
}

/** Requires the direct, TLS-verified PlanetScale Postgres administrator connection. */
export function parsePlanetScale(value: string): DatabaseTarget {
  const url = new URL(value)
  const version = /^postgres\.([a-zA-Z0-9_-]+)$/.exec(
    decodeURIComponent(url.username),
  )
  if (
    !(url.protocol === 'postgresql:' || url.protocol === 'postgres:') ||
    !/^(?:[a-z0-9-]+\.)+pg\.psdb\.cloud$/.test(url.hostname) ||
    (url.port && url.port !== '5432') ||
    url.pathname !== '/postgres' ||
    !version ||
    !url.password ||
    url.hash
  ) {
    throw new Error('Unexpected development database URL')
  }
  for (const key of url.searchParams.keys()) {
    if (
      !['sslmode', 'sslrootcert', 'sslnegotiation'].includes(key) ||
      url.searchParams.getAll(key).length !== 1
    )
      throw new Error('Unexpected connection option')
  }
  const negotiation = url.searchParams.get('sslnegotiation')
  if (
    negotiation !== null &&
    negotiation !== 'direct' &&
    negotiation !== 'postgres'
  )
    throw new Error('Unexpected TLS negotiation')
  url.port = '5432'
  url.searchParams.delete('sslrootcert')
  url.searchParams.set('sslmode', 'verify-full')
  return {
    admin: url,
    administrator: 'postgres',
    loginName: (name) => `${name}.${version[1]}`,
  }
}

/** Encodes a new ASCII password as PostgreSQL's SCRAM-SHA-256 verifier before sending SQL. */
function scramVerifier(password: string): string {
  const salt = randomBytes(16)
  const iterations = 4096
  const salted = pbkdf2Sync(password, salt, iterations, 32, 'sha256')
  const client = createHmac('sha256', salted).update('Client Key').digest()
  const stored = createHash('sha256').update(client).digest('base64')
  const server = createHmac('sha256', salted)
    .update('Server Key')
    .digest('base64')
  return `SCRAM-SHA-256$${iterations}:${salt.toString('base64')}$${stored}:${server}`
}

/** Rejects unrelated database contents before creating roles or rotating any credentials. */
async function checkDatabase(sql: Sql, target: DatabaseTarget) {
  const [admin] = await sql.query<{
    name: string
    canManage: boolean
    major: number
  }>(
    `select current_user as name, rolcreaterole as "canManage",
       current_setting('server_version_num')::int / 10000 as major
       from pg_roles where rolname = current_user`,
  )
  if (
    admin?.name !== target.administrator ||
    !admin.canManage ||
    admin.major !== 17
  )
    throw new Error('Unexpected PostgreSQL administrator')
  const migrations = await readMigrations()
  const known = new Set([
    'schema_migrations',
    ...migrations.flatMap(({ sql }) =>
      [...sql.matchAll(/^create (?:table|view) ([a-z_]+)\b/gm)].map(
        (match) => match[1],
      ),
    ),
  ])
  const objects = await sql.query<{
    schema: string
    name: string
    owner: string
  }>(
    `select n.nspname as schema, c.relname as name, pg_get_userbyid(c.relowner) as owner
       from pg_class c join pg_namespace n on n.oid=c.relnamespace
       where c.relkind in ('r','p','v','m','f','S')
         and n.nspname not in ('pg_catalog','information_schema')
         and n.nspname !~ '^pg_(toast|temp)(_|$)'
         and not exists (select 1 from pg_depend d where d.classid='pg_class'::regclass
           and d.objid=c.oid and d.deptype='e')`,
  )
  if (
    objects.some(
      ({ schema, name, owner }) =>
        schema !== 'public' || !known.has(name) || owner !== 'migrator',
    ) ||
    (objects.length &&
      !objects.some(({ name }) => name === 'schema_migrations'))
  )
    throw new Error('Database contains unrelated or unowned objects')
}

/** Ensures the roles allowed in the credentials have no other privileged memberships. */
async function verifyRole(
  sql: Sql,
  name: string,
  memberships: string[],
  login: boolean,
) {
  const [role] = await sql.query<{ clean: boolean; login: boolean }>(
    `select not (rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls) as clean,
       rolcanlogin as login from pg_roles where rolname=$1`,
    [name],
  )
  const others = await sql.query(
    `select 1 from pg_roles where rolname<>$1 and not (rolname=any($2::text[]))
       and pg_has_role($1, oid, 'MEMBER')`,
    [name, memberships],
  )
  if (!role?.clean || role.login !== login || others.length)
    throw new Error('Unexpected role privileges')
}

/** Creates or rotates a narrowly scoped login, keeping the verifier outside the SQL text. */
async function rotateLogin(
  sql: Sql,
  definition: (typeof logins)[keyof typeof logins],
  password: string,
) {
  const { name, group } = definition
  // Names come only from the fixed definitions; the verifier is a bound transaction setting.
  await sql.query('select set_config($1,$2,true)', [
    'honome.setup_verifier',
    scramVerifier(password),
  ])
  await sql.query(`do $$
    begin
      if not exists (select from pg_roles where rolname='${name}') then
        create role ${name} login inherit nocreatedb nocreaterole;
      end if;
    end $$`)
  await verifyRole(
    sql,
    name,
    group === 'app_development' ? [group, 'app'] : [group],
    true,
  )
  await sql.query(
    `grant ${group} to ${name} with admin false, inherit true, set true`,
  )
  await sql.query(`do $$begin
    execute format('alter role ${name} password %L', current_setting('honome.setup_verifier'));
    exception when others then raise exception 'Could not rotate login';
    end$$`)
}

/** Resolves the migration connection and confirms it creates objects as the group owner. */
async function migrationConnection(
  target: DatabaseTarget,
  login: URL,
): Promise<URL> {
  /** Checks the real identity of a newly authenticated connection. */
  const isMigrator = (url: URL) =>
    withDatabase(url.href, async (sql) => {
      const [row] = await sql.query<{ role: string }>(
        'select current_user as role',
      )
      return row.role === 'migrator'
    })
  if (await isMigrator(login)) return login
  const startup = new URL(login)
  startup.searchParams.set('options', '-c role=migrator')
  if (await isMigrator(startup).catch(() => false)) return startup
  await withDatabase(target.admin.href, async (sql) => {
    await sql.query(`do $$begin
      execute format('alter role honome_setup_migrator in database %I set role to migrator', current_database());
    end$$`)
  })
  if (!(await isMigrator(login)))
    throw new Error('Migration role could not be set')
  return login
}

/** Checks that the operation is denied, rolling back even if an unexpected grant allows it. */
async function denied(db: Db, query: string): Promise<void> {
  const permissionDenied = await db
    .transaction(async (sql) => {
      await sql.query(query)
      throw new Error('Unexpected permission')
    })
    .then(
      () => false,
      (failure: unknown) =>
        typeof failure === 'object' &&
        failure !== null &&
        'code' in failure &&
        failure.code === '42501',
    )
  if (!permissionDenied) throw new Error('Role isolation check failed')
}

/** Provisions the three logins and verifies the permissions through their actual connections. */
export async function setupDatabase(
  target: DatabaseTarget,
  stage: (label: string) => void,
): Promise<DevelopmentConnections> {
  stage('開発 DB の宛先と既存の表の確認')
  await withDatabase(target.admin.href, (db) => checkDatabase(db, target))
  stage('DB のロールと専用ログインの設定')
  /** Issues a new credential for one scoped login. */
  function credentials(key: keyof typeof logins) {
    const url = new URL(target.admin)
    url.username = target.loginName(logins[key].name)
    url.password = `pscale_pw_${randomBytes(32).toString('hex')}`
    return url
  }
  const api = credentials('api')
  const eraser = credentials('eraser')
  const migrateLogin = credentials('migrator')
  const roles = await readFile(
    new URL('../../../infra/db/roles.sql', import.meta.url),
    'utf8',
  )
  await withDatabase(target.admin.href, async (db) => {
    await db.query(roles)
    await db.transaction(async (sql) => {
      await verifyRole(sql, 'app', [], false)
      await verifyRole(sql, 'app_development', ['app'], false)
      await verifyRole(sql, 'photo_eraser', [], false)
      await verifyRole(sql, 'migrator', [], false)
      await rotateLogin(sql, logins.migrator, migrateLogin.password)
      await rotateLogin(sql, logins.api, api.password)
      await rotateLogin(sql, logins.eraser, eraser.password)
    })
  })
  stage('移行用ログインの所有者確認')
  const migrator = await migrationConnection(target, migrateLogin)
  await withDatabase(migrator.href, async (db) => {
    for (const step of databaseSteps) {
      stage(step.stage)
      await step.run(db)
    }
  })
  stage('3 つのログインの権限検査')
  await withDatabase(target.admin.href, (db) => checkDatabase(db, target))
  await withDatabase(api.href, async (db) => {
    await db.query('select body from public.record_changes where false')
    await db.query(
      'insert into public.items select * from public.items where false',
    )
    await db.query('delete from public.usage_events where false')
    await denied(db, 'create table public.honome_setup_probe (id int)')
    await denied(
      db,
      'alter table public.accounts add column honome_setup_probe int',
    )
  })
  await withDatabase(eraser.href, async (db) => {
    await db.query('select photo_id from public.photo_objects where false')
    await db.query('select photo_id from public.item_photos where false')
    await db.query("update public.photo_objects set state='erased' where false")
    await denied(db, 'select body from public.record_changes where false')
  })
  return { migrator, api, eraser }
}
