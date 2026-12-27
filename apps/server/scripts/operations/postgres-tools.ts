import { spawn } from 'node:child_process'
import { once } from 'node:events'

/** Requires a verified TLS origin except inside a local PostgreSQL rehearsal. */
export function verifiedPostgresUrl(connection: string): URL {
  const url = new URL(connection)
  if (!['postgres:', 'postgresql:'].includes(url.protocol))
    throw new Error('Invalid database protocol')
  const sslmode = url.searchParams.get('sslmode') ?? 'verify-full'
  if (
    sslmode !== 'verify-full' &&
    !(
      sslmode === 'disable' &&
      ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname)
    )
  )
    throw new Error('Remote PostgreSQL requires hostname verification')
  if (!url.hostname || !url.username || url.pathname.length < 2)
    throw new Error('Database host, role and name are required')
  for (const key of url.searchParams.keys()) {
    if (key !== 'sslmode' && key !== 'sslrootcert')
      throw new Error('Unsupported database option')
  }
  url.searchParams.set('sslmode', sslmode)
  return url
}

/** Matches Node's default system trust store to libpq's system trust store. */
export function verifiedNodeConnection(connection: string): string {
  const url = verifiedPostgresUrl(connection)
  if (url.searchParams.get('sslrootcert') === 'system')
    url.searchParams.delete('sslrootcert')
  return url.href
}

/** Passes the connection through libpq's environment and discards tool diagnostics. */
export async function postgresTool(
  tool: 'pg_dump' | 'pg_restore',
  connection: string,
  args: string[],
): Promise<void> {
  const url = verifiedPostgresUrl(connection)
  const env = {
    PATH: process.env.PATH,
    HONOME_RESTORE_CONTAINER: process.env.HONOME_RESTORE_CONTAINER,
    PGHOST: url.hostname.replace(/^\[|\]$/g, ''),
    PGPORT: url.port || '5432',
    PGDATABASE: decodeURIComponent(url.pathname.slice(1)),
    PGUSER: decodeURIComponent(url.username),
    PGPASSWORD: decodeURIComponent(url.password),
    PGSSLMODE: url.searchParams.get('sslmode') ?? undefined,
    PGSSLROOTCERT: url.searchParams.get('sslrootcert') ?? 'system',
    PGCONNECT_TIMEOUT: '5',
    PGPASSFILE: '/dev/null',
    PGOPTIONS: tool === 'pg_restore' ? '-c statement_timeout=0' : undefined,
  }
  if (!env.PGDATABASE || !env.PGUSER)
    throw new Error('Database and role are required')
  const child = spawn(tool, args, { env, stdio: 'ignore' })
  const [status] = await once(child, 'close')
  if (status !== 0) throw new Error('PostgreSQL tool failed')
}
