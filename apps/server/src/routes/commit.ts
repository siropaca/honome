import { readRecordBody, recordLimits, routes } from '@honome/api'
import type { Hono } from 'hono'
import * as z from 'zod'
import { sha256Hex } from '../auth/tokens.ts'
import { fail, failRecordOperation } from '../errors.ts'
import { type Command, commitCommands, inspectSave } from '../records/commit.ts'
import { snapshot } from '../records/stream.ts'
import { type Environment, parseBody, type Services } from './context.ts'
import { recordAccess, withRecordLock } from './record-access.ts'

const sizes = z.object({
  operations: z
    .array(z.object({ body: z.string() }))
    .max(recordLimits.operationsPerCommit),
})

/** Checks the original capture's optional IANA zone name. */
function knownZone(zone: string | null) {
  if (zone === null) return true
  if (/^[+-]/.test(zone)) return false
  try {
    new Intl.DateTimeFormat('en', { timeZone: zone })
    return true
  } catch (error) {
    if (error instanceof RangeError) return false
    throw error
  }
}

/** Registers commit while retaining the exact source bytes for each operation. */
export function addRecordCommit(app: Hono<Environment>, { deps }: Services) {
  const route = routes['records-commit']
  app.post(route.path, async (c) => {
    const input = await parseBody(c, z.unknown())
    const envelope = sizes.safeParse(input)
    if (
      envelope.success &&
      envelope.data.operations.some(
        ({ body }) => Buffer.byteLength(body) > recordLimits.operationBytes,
      )
    )
      fail('payload_too_large')
    const parsed = route.request.safeParse(input)
    if (!parsed.success) fail('invalid_request')
    const { owner, epoch, operations } = parsed.data
    const authorization = await recordAccess(c, deps, owner, 'recordWrite')
    const commands: Command[] = []
    for (const wire of operations) {
      const body = readRecordBody(wire, owner)
      if (!body.ok) {
        if (
          body.reason === 'payload_too_large' ||
          body.reason === 'owner_mismatch'
        )
          fail(body.reason)
        failRecordOperation('content_mismatch', wire.op)
      }
      if (
        body.value.kind === 'voidRemove' ||
        (await sha256Hex(wire.body)) !== wire.digest
      )
        failRecordOperation('content_mismatch', wire.op)
      if (
        body.value.kind === 'save' &&
        (!knownZone(body.value.item.zone) || !knownZone(body.value.photo.zone))
      )
        failRecordOperation('content_mismatch', wire.op)
      commands.push({ wire, body: body.value })
    }
    const anchor = commands.find(
      ({ body }) => body.kind === 'save' || body.kind === 'locate',
    )?.body
    const place = commands.find(({ body }) => body.kind === 'place')?.body
    if (
      place?.kind === 'place' &&
      (anchor?.kind === 'save' || anchor?.kind === 'locate') &&
      (anchor.pairedPlaceId !== place.op ||
        anchor.saveId !== place.saveId ||
        (anchor.kind === 'save' &&
          anchor.membership.mealId !== place.decision.mealId))
    )
      failRecordOperation('content_mismatch', anchor.op)
    await snapshot(deps.db, owner, epoch)
    const probe = anchor?.kind === 'save' ? await inspectSave(deps, anchor) : {}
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
          ),
      ),
    )
  })
}
