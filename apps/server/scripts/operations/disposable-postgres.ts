import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { withDatabase } from '../database.ts'

/** Starts a private PostgreSQL 17 instance within one job execution. */
export async function disposablePostgres<T>(
  action: (urls: { current: string; previous: string }) => Promise<T>,
): Promise<T> {
  const folder = await mkdtemp(join(tmpdir(), 'honome-backup-check-'))
  const cluster = join(folder, 'data')
  /** Runs a local PostgreSQL process with no output from database tools. */
  async function run(executable: string, args: string[]) {
    const child = spawn(executable, args, { stdio: 'ignore' })
    const [code] = await once(child, 'close')
    if (code !== 0) throw new Error('Local PostgreSQL failed')
  }
  let started = false
  try {
    const listener = createServer()
    listener.listen(0, '127.0.0.1')
    await once(listener, 'listening')
    const address = listener.address()
    if (!address || typeof address === 'string')
      throw new Error('No loopback port')
    listener.close()
    await once(listener, 'close')
    await run('initdb', [
      '-D',
      cluster,
      '-A',
      'trust',
      '--no-locale',
      '--encoding=UTF8',
      '-U',
      'postgres',
    ])
    await run('pg_ctl', [
      '-D',
      cluster,
      '-o',
      `-h 127.0.0.1 -p ${address.port}`,
      '-w',
      'start',
    ])
    started = true
    /** Computes a connection address used only inside the isolated verification job. */
    const url = (db: string) =>
      `postgresql://postgres@127.0.0.1:${address.port}/${db}?sslmode=disable`
    await withDatabase(url('postgres'), async (db) => {
      await db.query('create database current_copy')
      await db.query('create database previous_copy')
    })
    return await action({
      current: url('current_copy'),
      previous: url('previous_copy'),
    })
  } finally {
    if (started)
      await run('pg_ctl', ['-D', cluster, '-w', '-m', 'fast', 'stop'])
    await rm(folder, { recursive: true, force: true })
  }
}
