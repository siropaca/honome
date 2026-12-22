import { day } from '../auth/tokens.ts'
import type { Db } from '../deps.ts'

/** Deletes expired data under the same session, refresh, access lock order as revocation. */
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

    const locked = await sql.query<{ id: string }>(
      `select id from sessions s where revoked_at <= $1 or idle_expires_at <= $1
       or exists (select 1 from refresh_tokens t where t.session_id = s.id and
         (t.revoked_at <= $1 or exists (
           select 1 from refresh_tokens child where child.parent_hash = t.token_hash and child.used_at <= $1
         )))
       or exists (select 1 from access_tokens a where a.session_id = s.id and a.expires_at <= $2)
       order by id for update skip locked`,
      [monthAgo, yesterday],
    )
    const ids = locked.map(({ id }) => id)
    if (!ids.length) return

    const stale = await sql.query<{ id: string }>(
      `select id from sessions s where id = any($2::uuid[])
        and (revoked_at <= $1 or idle_expires_at <= $1)
        and not exists (select 1 from auth_attempts a where a.session_id = s.id)`,
      [monthAgo, ids],
    )
    const staleIds = stale.map(({ id }) => id)
    await sql.query(
      `delete from refresh_tokens t where t.session_id = any($2::uuid[]) and
        (t.session_id = any($3::uuid[]) or t.revoked_at <= $1 or exists (
          select 1 from refresh_tokens child where child.parent_hash = t.token_hash and child.used_at <= $1
        ))`,
      [monthAgo, ids, staleIds],
    )
    await sql.query(
      `delete from access_tokens where session_id = any($2::uuid[])
       and (session_id = any($3::uuid[]) or expires_at <= $1)`,
      [yesterday, ids, staleIds],
    )
    await sql.query('delete from sessions where id = any($1::uuid[])', [
      staleIds,
    ])
  })
}
