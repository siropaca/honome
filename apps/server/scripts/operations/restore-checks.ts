import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { sha256Hex } from '../../src/auth/tokens.ts'
import { readMigrations } from '../../src/db/migrate.ts'
import type { Sql } from '../../src/deps.ts'
import { countUnpurgedMealMemos } from '../../src/records/meal-memos.ts'

export const databaseRoles = [
  'app',
  'app_development',
  'migrator',
  'config_writer',
  'backup_reader',
  'photo_eraser',
  'restore_operator',
] as const
type DbScript =
  | 'roles'
  | 'grants'
  | 'restore-photo-reservations'
  | 'restore-usage-events'

/** Reads an operation script from the canonical database definitions. */
export function databaseSql(name: DbScript): Promise<string> {
  return readFile(
    new URL(`../../../../infra/db/${name}.sql`, import.meta.url),
    'utf8',
  )
}

/** Reads table and column ACLs and rejects public or unrelated grants. */
async function permissions(sql: Sql) {
  const rows = await sql.query<{
    relation: string
    column_name: string
    grantee: string
    privilege: string
    grantable: boolean
  }>(`
    select c.relname relation,'' column_name,
      coalesce(r.rolname,'PUBLIC') grantee, a.privilege_type privilege, a.is_grantable grantable
    from pg_class c cross join lateral aclexplode(c.relacl) a
    left join pg_roles r on r.oid=a.grantee
    where c.relnamespace='public'::regnamespace and c.relkind in ('r','p','v','m','f') and a.grantee<>c.relowner
    union all
    select c.relname,f.attname,coalesce(r.rolname,'PUBLIC'),a.privilege_type,a.is_grantable
    from pg_class c join pg_attribute f on f.attrelid=c.oid and f.attnum>0 and not f.attisdropped
    cross join lateral aclexplode(f.attacl) a left join pg_roles r on r.oid=a.grantee
    where c.relnamespace='public'::regnamespace and a.grantee<>c.relowner
    order by 1,2,3,4,5`)
  if (
    rows.some(
      (row) =>
        !databaseRoles.some((role) => role === row.grantee) || row.grantable,
    )
  )
    throw new Error('Unexpected grants')
  return rows
}

/** Compares to the freshly reconciled privileges without keeping the reconciliation. */
async function verifyPrivileges(sql: Sql) {
  const roles = await sql.query<{ n: number }>(
    `select count(*)::int n from pg_roles
    where rolname=any($1) and not (rolcanlogin or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)`,
    [databaseRoles],
  )
  assert.equal(roles[0].n, databaseRoles.length)
  assert.equal(
    (
      await sql.query(`select 1 from pg_class where relnamespace='public'::regnamespace
    and relkind in ('r','p','v','m','f') and relowner<>'migrator'::regrole`)
    ).length,
    0,
  )
  const membership = await sql.query(
    `select distinct parent.rolname as parent, child.rolname as child, m.admin_option as admin, m.inherit_option as inherit, m.set_option as can_set
    from pg_auth_members m join pg_roles parent on parent.oid=m.roleid
    join pg_roles child on child.oid=m.member where child.rolname=any($1)
    order by parent.rolname, child.rolname`,
    [databaseRoles],
  )
  assert.deepEqual(membership, [
    {
      parent: 'app',
      child: 'app_development',
      admin: false,
      inherit: true,
      can_set: true,
    },
  ])
  const actual = await permissions(sql)
  await sql.query('savepoint verify_grants')
  await sql.query(await databaseSql('grants'))
  const expected = await permissions(sql)
  await sql.query('rollback to savepoint verify_grants')
  await sql.query('release savepoint verify_grants')
  assert.deepEqual(actual, expected)
  return { roles: roles[0].n, grants: expected.length }
}

/** Checks the exact installed ledger, or a valid older prefix for a comparison copy. */
export async function verifyLedger(sql: Sql, older = false): Promise<number> {
  const ledger = await sql.query(
    'select version,sha256 from schema_migrations order by version',
  )
  const migrations = (await readMigrations()).map(({ version, sha256 }) => ({
    version,
    sha256,
  }))
  if (!ledger.length) throw new Error('Migration ledger is empty')
  assert.deepEqual(
    ledger,
    older ? migrations.slice(0, ledger.length) : migrations,
  )
  return ledger.length
}

/** Checks immutable evidence, ownership, consent order and materialized record associations. */
export async function verifySnapshot(
  sql: Sql,
  mustBeRevoked: boolean,
  archivedArrangedOwners?: ReadonlySet<string>,
) {
  const migrations = await verifyLedger(sql)
  const privileges = await verifyPrivileges(sql)
  const docs = await sql.query<{ body: unknown; sha256: string }>(
    'select body,sha256 from legal_documents',
  )
  for (const doc of docs) {
    if (
      !Array.isArray(doc.body) ||
      doc.body.some((part: unknown) => typeof part !== 'string') ||
      (await sha256Hex(JSON.stringify(doc.body))) !== doc.sha256
    )
      throw new Error('Invalid document evidence')
  }
  const bundles = await sql.query<{
    id: string
    promptDoc: string
    promptVersion: string
    termsVersion: string
    privacyVersion: string
    purposes: string[]
    sha256: string
  }>(
    `select id,prompt_doc as "promptDoc",prompt_version as "promptVersion",terms_version as "termsVersion",
      privacy_version as "privacyVersion",purposes,sha256 from consent_bundles`,
  )
  for (const { sha256, ...bundle } of bundles)
    if ((await sha256Hex(JSON.stringify(bundle))) !== sha256)
      throw new Error('Invalid consent bundle evidence')
  const [counts] = await sql.query<
    Record<string, number> & {
      accounts: number
      consents: number
      meals: number
      memberships: number
      badMemberships: number
      photoLinks: number
      removals: number
      badEdits: number
      activeSessions: number
    }
  >(`select
    (select count(*) from accounts)::int as accounts,
    (select count(*) from consent_events)::int as consents,
    (select count(*) from accounts a where
     (select count(*) from account_identities i where i.account_id=a.id)<>1)::int as "badIdentities",
    (select count(*) from accounts a left join
       (select account_id,count(*) n,min(seq) lo,max(seq) hi from consent_events group by account_id) c
       on c.account_id=a.id where a.consent_seq<>coalesce(c.n,0) or (c.n>0 and (c.lo<>1 or c.hi<>c.n)))::int as "badConsentOrder",
    (select count(*) from consent_events c join consent_bundles b on b.id=c.bundle_id
       where not (c.purpose=any(b.purposes) and c.action='agree')
          or (c.doc,c.version)<>(case when c.purpose in ('terms','privacy') then c.purpose else b.prompt_doc end,
          case c.purpose when 'terms' then b.terms_version when 'privacy' then b.privacy_version else b.prompt_version end))::int as "badConsentEvidence",
    (select count(*) from (select request_id from consent_events c join consent_bundles b on b.id=c.bundle_id
       group by request_id having count(*)<>max(cardinality(b.purposes))
        or count(distinct c.account_id)<>1 or count(distinct c.bundle_id)<>1) bad)::int as "incompleteConsent",
    (select count(*) from sessions where revoked_at is null)::int as "activeSessions",
    (select count(*) from refresh_tokens where revoked_at is null)::int as "activeRefresh",
    (select count(*) from access_tokens)::int as "accessTokens",
    (select count(*) from auth_attempts)::int as "oldAttempts",
    (select count(*) from sync_heads h left join
      (select account_id,count(*) n,max(seq) hi from record_changes group by account_id) c using(account_id)
      where h.high<>coalesce(c.hi,0) or h.high<>coalesce(c.n,0))::int as "badRecordOrder",
    (select count(*) from restore_state)::int as epochs,
    (select count(*) from items i left join memberships m using(account_id,item_id)
      where m.item_id is null or m.save_id<>i.save_id
        or (i.method<>'written' and not exists (
          select 1 from item_photos p where (p.account_id,p.item_id)=(i.account_id,i.item_id)
        )))::int as "badMemberships",
    (select count(*) from item_photos p join photos m using(account_id,photo_id)
      left join photo_objects o using(account_id,photo_id)
      where o.photo_id is null or o.state in ('retired','erasing','erased')
         or (o.sha256,o.byte_count,o.media_type) is distinct from (m.sha256,m.byte_count,m.media_type)
         or o.object_key <> 'photos/' || p.account_id::text || '/' || p.photo_id::text)::int as "badPhotoLinks",
    (select count(*) from removed_items r where exists(select 1 from items i
      where (i.account_id,i.item_id)=(r.account_id,r.item_id))
      or not exists(select 1 from record_changes c where (c.account_id,c.op,c.item_id,c.kind)
        =(r.account_id,r.op,r.item_id,'remove')))::int as "badRemovals",
    (select count(*) from record_changes c where c.kind='edit' and (
      not exists(select 1 from items i where (i.account_id,i.item_id)=(c.account_id,c.item_id))
      or exists(select 1 from removed_items r where (r.account_id,r.item_id)=(c.account_id,c.item_id))
    ))::int as "badEdits",
    (select count(*) from meals)::int as meals,
    (select count(*) from memberships)::int as memberships,
    (select count(*) from item_photos)::int as "photoLinks",
    (select count(*) from removed_items)::int as removals`)
  for (const [field, value] of Object.entries(counts)) {
    if (field.startsWith('bad') || field === 'incompleteConsent')
      assert.equal(value, 0, `${field}: ${value}`)
    if (
      mustBeRevoked &&
      [
        'activeSessions',
        'activeRefresh',
        'accessTokens',
        'oldAttempts',
      ].includes(field)
    )
      assert.equal(value, 0)
  }
  assert.equal(counts.epochs, 1)
  const badMealMemos = await countUnpurgedMealMemos(sql, archivedArrangedOwners)
  assert.equal(badMealMemos, 0, `badMealMemos: ${badMealMemos}`)
  return {
    migrations,
    documents: docs.length,
    bundles: bundles.length,
    ...privileges,
    ...counts,
    badMealMemos,
  }
}
