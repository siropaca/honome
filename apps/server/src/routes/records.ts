import { routes } from '@honome/api'
import type { Hono } from 'hono'
import {
  checkAnchor,
  readChanges,
  readMissing,
  snapshot,
} from '../records/stream.ts'
import { type Environment, parseBody, type Services } from './context.ts'
import { recordAccess } from './record-access.ts'

/** Registers the account-scoped change stream on the development API. */
export function addRecordReads(app: Hono<Environment>, { deps }: Services) {
  const head = routes['records-head']
  app.post(head.path, async (c) => {
    const input = await parseBody(c, head.request)
    await recordAccess(c, deps, input.owner, 'recordRead')
    const result = await deps.db.transaction(async (sql) => {
      await sql.query(
        'set transaction isolation level repeatable read read only',
      )
      const state = await snapshot(sql, input.owner, input.epoch)
      await checkAnchor(sql, state, input.cursor, input.anchor)
      return readMissing(sql, state, input.afterPhotoId)
    })
    return c.json(result)
  })
  const changes = routes['records-changes']
  app.post(changes.path, async (c) => {
    const input = await parseBody(c, changes.request)
    await recordAccess(c, deps, input.owner, 'recordRead')
    const result = await deps.db.transaction(async (sql) => {
      await sql.query(
        'set transaction isolation level repeatable read read only',
      )
      const state = await snapshot(sql, input.owner, input.epoch)
      await checkAnchor(sql, state, input.after, input.anchor)
      return readChanges(sql, state, input.after, input.through)
    })
    return c.json(result)
  })
}
