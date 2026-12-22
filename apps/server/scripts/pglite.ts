import { PGlite } from '@electric-sql/pglite'
import { PGLiteSocketServer } from '@electric-sql/pglite-socket'
import pg from 'pg'
import { pgDb } from '../src/db/client.ts'

/** Runs the same pg driver as Workers over a single connection to in-memory Postgres. */
export async function startPGlite() {
  const engine = await PGlite.create()
  const socket = new PGLiteSocketServer({
    db: engine,
    host: '127.0.0.1',
    port: 0,
  })
  await socket.start()
  const pool = new pg.Pool({
    connectionString: `postgresql://postgres@${socket.getServerConn()}/postgres`,
    max: 1,
    connectionTimeoutMillis: 5_000,
  })
  pool.on('error', () => undefined)
  return {
    db: pgDb(pool),
    close: async () => {
      await pool.end()
      await socket.stop()
      await engine.close()
    },
  }
}
