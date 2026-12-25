import {
  routes,
  usageEvent,
  usageEventsEnvelope,
  usageEventsResponse,
} from '@honome/api'
import { legalDocuments } from '@honome/copy'
import type { Hono } from 'hono'
import * as z from 'zod'
import { authenticate } from '../auth/sessions.ts'
import { day } from '../auth/tokens.ts'
import type { Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import { snapshot } from '../records/stream.ts'
import { type Environment, parseBody, type Services } from './context.ts'
import { recordAccess } from './record-access.ts'

type Event = z.infer<typeof usageEvent>
const lifetime = 365 * day
const identifiable = z.object({
  eventId: usageEventsResponse.shape.accepted.element,
})

/** Accepts usage without locking the record stream or recording the account in logs. */
export function addUsage(app: Hono<Environment>, { deps }: Services) {
  app.post(routes['usage-events'].path, async (c) => {
    const { owner, epoch, events } = await parseBody(
      c,
      usageEventsEnvelope,
      64 * 1024,
      false,
    )
    const authorization = await recordAccess(c, deps, owner, 'usage')
    return c.json(
      await deps.db.transaction(async (sql) => {
        const access = await authenticate(deps, authorization, sql, true)
        if (access.accountId !== owner) fail('owner_mismatch')
        const state = await snapshot(sql, owner, epoch)
        const agreed = await allowsUsage(sql, owner)
        const now = deps.clock.now()
        const accepted = new Map<string, Event>()
        const rejected = new Set<string>()
        for (const item of events) {
          const key = identifiable.safeParse(item)
          if (!key.success) continue
          const { eventId } = key.data
          const parsed = usageEvent.safeParse(item)
          if (
            !agreed ||
            !parsed.success ||
            Date.parse(parsed.data.occurredAt) <= now - lifetime
          ) {
            rejected.add(eventId)
          } else if (!accepted.has(eventId)) {
            accepted.set(eventId, parsed.data)
          }
        }
        if (accepted.size)
          await insertUsage(sql, owner, now, [...accepted.values()])
        return {
          ...state,
          accepted: [...accepted.keys()],
          rejected: [...rejected].filter((eventId) => !accepted.has(eventId)),
        }
      }),
    )
  })
}

/** Uses the latest privacy decision and the deployed document version. */
async function allowsUsage(sql: Sql, owner: string): Promise<boolean> {
  const [latest] = await sql.query<{ action: string; version: string }>(
    `select action, version from consent_events where account_id=$1
      and purpose='privacy' and doc='privacy' order by seq desc limit 1`,
    [owner],
  )
  return (
    latest?.action === 'agree' &&
    latest.version === legalDocuments.privacy.version
  )
}

/** Inserts validated fields once, in ID order to avoid overlapping batch deadlocks. */
async function insertUsage(
  sql: Sql,
  owner: string,
  now: number,
  events: Event[],
) {
  await sql.query(
    `insert into usage_events
      (event_id, account_id, name, occurred_at, received_at, expires_at, detail, answer, build)
      select event_id, $1, name, occurred_at, $2,
        least(occurred_at, $2::timestamptz) + $4::bigint * interval '1 millisecond', detail, answer, build
      from jsonb_to_recordset($3::jsonb) as events (
        event_id uuid, name text, occurred_at timestamptz, detail text, answer text, build bigint
      ) order by event_id on conflict (event_id) do nothing`,
    [
      owner,
      new Date(now),
      JSON.stringify(
        events.map(({ eventId, occurredAt, name, detail, answer, build }) => ({
          event_id: eventId,
          occurred_at: occurredAt,
          name,
          detail,
          answer,
          build,
        })),
      ),
      lifetime,
    ],
  )
}
