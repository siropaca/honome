import { day } from '../auth/tokens.ts'
import type { Db } from '../deps.ts'

/** Deletes expired data in dependency order. Session locks serialize token work with refresh. */
export async function cleanup(db: Db, now: number): Promise<void> {
  const yesterday = new Date(now - day)
  const monthAgo = new Date(now - 30 * day)
  const yearAgo = new Date(now - 365 * day)
  await db.transaction(async (sql) => {
    // Lock expired attempts before session rows, matching sign-in's lock order.
    await sql.query('delete from auth_attempts where created_at <= $1', [
      yesterday,
    ])
    await sql.query('delete from diagnostic_reports where received_at <= $1', [
      yearAgo,
    ])

    const stale = await sql.query<{ id: string }>(
      `select id from sessions s where (revoked_at <= $1 or idle_expires_at <= $1)
        and not exists (select 1 from auth_attempts a where a.session_id = s.id)
       order by id for update skip locked`,
      [monthAgo],
    )
    const ids = stale.map(({ id }) => id)
    await sql.query(
      'delete from access_tokens where session_id = any($1::uuid[])',
      [ids],
    )
    await sql.query(
      'delete from refresh_tokens where session_id = any($1::uuid[])',
      [ids],
    )
    await sql.query('delete from sessions where id = any($1::uuid[])', [ids])

    const tokenSessions = await sql.query<{ id: string }>(
      `select id from sessions s where exists (
         select 1 from refresh_tokens t where t.session_id = s.id and
          (t.revoked_at <= $1 or exists (
             select 1 from refresh_tokens child where child.parent_hash = t.token_hash and child.used_at <= $1
           ))
       ) order by id for update skip locked`,
      [monthAgo],
    )
    await sql.query(
      `delete from refresh_tokens t where t.session_id = any($2::uuid[]) and
        (t.revoked_at <= $1 or exists (
          select 1 from refresh_tokens child where child.parent_hash = t.token_hash and child.used_at <= $1
        ))`,
      [monthAgo, tokenSessions.map(({ id }) => id)],
    )
    await sql.query('delete from access_tokens where expires_at <= $1', [
      yesterday,
    ])
  })
}
