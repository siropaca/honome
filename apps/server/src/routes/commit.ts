import { readRecordsCommitRequest, routes } from '@honome/api'
import type { Hono } from 'hono'
import * as z from 'zod'
import { sha256Hex } from '../auth/tokens.ts'
import { fail, failRecordOperation } from '../errors.ts'
import { commitCommands, inspectSave } from '../records/commit.ts'
import { snapshot } from '../records/stream.ts'
import { type Environment, parseBody, type Services } from './context.ts'
import { recordAccess, withRecordLock } from './record-access.ts'

/** Registers commit while retaining the exact source bytes for each operation. */
export function addRecordCommit(app: Hono<Environment>, { deps }: Services) {
  const route = routes['records-commit']
  app.post(route.path, async (c) => {
    const parsed = readRecordsCommitRequest(await parseBody(c, z.unknown()))
    if (!parsed.ok) {
      if (parsed.code === 'content_mismatch')
        failRecordOperation(parsed.code, parsed.op)
      fail(parsed.code)
    }
    const { owner, epoch, operations, recordFirst } = parsed.value
    const authorization = await recordAccess(c, deps, owner, 'recordWrite')
    const commands = operations.map((wire, index) => {
      const body = parsed.bodies[index]
      // Arrangement commits are enabled with their persistence in store 3.
      if (body.kind === 'arrange') fail('invalid_request')
      return { wire, body }
    })
    for (const { wire } of commands) {
      if ((await sha256Hex(wire.body)) !== wire.digest)
        failRecordOperation('content_mismatch', wire.op)
    }
    const anchor = parsed.bodies.find((body) => body.kind === 'save')
    await snapshot(deps.db, owner, epoch)
    const probe =
      anchor?.kind === 'save'
        ? await inspectSave(deps, anchor, recordFirst)
        : {}
    return c.json(
      await withRecordLock(
        deps,
        { owner, epoch },
        authorization,
        (sql, state) =>
          commitCommands(
            sql,
            state,
            commands,
            probe,
            new Date(deps.clock.now()),
            { recordFirst },
          ),
      ),
    )
  })
}
