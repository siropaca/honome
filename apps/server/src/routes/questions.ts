import {
  type recordsQuestionsRequest,
  type recordsQuestionsResponse,
  routes,
} from '@honome/api'
import type { Hono } from 'hono'
import type * as z from 'zod'
import { authenticate } from '../auth/sessions.ts'
import type { Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import { snapshot } from '../records/stream.ts'
import { type Environment, parseBody, type Services } from './context.ts'
import { recordAccess } from './record-access.ts'

type QuestionRequest = z.infer<typeof recordsQuestionsRequest>
type QuestionResponse = z.infer<typeof recordsQuestionsResponse>
type QuestionState = NonNullable<QuestionResponse['meals'][number]['state']>

interface QuestionRow {
  meal_id: string
  asked_at: Date
  offset_min: number
  ended_at: Date | null
  reason: QuestionState['reason']
}

/** Syncs question state without allocating a record change or locking the stream. */
export function addQuestions(app: Hono<Environment>, { deps }: Services) {
  const route = routes['records-questions']
  app.post(route.path, async (c) => {
    const { owner, epoch, meals } = await parseBody(c, route.request, 16 * 1024)
    const authorization = await recordAccess(c, deps, owner, 'recordRead')
    return c.json(
      await deps.db.transaction(async (sql): Promise<QuestionResponse> => {
        const access = await authenticate(deps, authorization, sql)
        if (access.accountId !== owner) fail('owner_mismatch')
        await snapshot(sql, owner, epoch)
        await writeQuestions(sql, owner, meals)
        const rows = await sql.query<QuestionRow>(
          `select meal_id, asked_at, offset_min, ended_at, reason
           from meal_questions where account_id=$1 and meal_id=any($2::uuid[])`,
          [owner, meals.map(({ mealId }) => mealId)],
        )
        const states = new Map(
          rows.map((row) => [
            row.meal_id,
            {
              askedAt: row.asked_at.toISOString(),
              offsetMin: row.offset_min,
              endedAt: row.ended_at?.toISOString() ?? null,
              reason: row.reason,
            },
          ]),
        )
        return {
          owner,
          epoch,
          meals: meals.map(({ mealId }) => ({
            mealId,
            state: states.get(mealId) ?? null,
          })),
        }
      }),
    )
  })
}

/** Merges the two independent pairs and locks overlapping batches in meal ID order. */
async function writeQuestions(
  sql: Sql,
  owner: string,
  meals: QuestionRequest['meals'],
) {
  const writes = meals.flatMap(({ mealId, state }) =>
    state
      ? [
          {
            meal_id: mealId,
            asked_at: state.askedAt,
            offset_min: state.offsetMin,
            ended_at: state.endedAt,
            reason: state.reason,
          },
        ]
      : [],
  )
  if (writes.length === 0) return
  await sql.query(
    `insert into meal_questions as saved
       (account_id, meal_id, asked_at, offset_min, ended_at, reason)
      select $1, meal_id, asked_at, offset_min, ended_at, reason
      from jsonb_to_recordset($2::jsonb) as incoming(
        meal_id uuid, asked_at timestamptz(3), offset_min smallint,
        ended_at timestamptz(3), reason text
      )
      order by meal_id
      on conflict (account_id, meal_id) do update
      set (asked_at, offset_min, ended_at, reason) = (
        select
          case when take_start then excluded.asked_at else saved.asked_at end,
          case when take_start then excluded.offset_min else saved.offset_min end,
          case when take_end then excluded.ended_at else saved.ended_at end,
          case when take_end then excluded.reason else saved.reason end
        from (
          select (excluded.asked_at, excluded.offset_min) < (saved.asked_at, saved.offset_min)
            as take_start,
            excluded.ended_at is not null and (
              saved.ended_at is null or
              (excluded.ended_at, array_position(array['opened','answered','dayChanged'], excluded.reason)) <
              (saved.ended_at, array_position(array['opened','answered','dayChanged'], saved.reason))
            ) as take_end
        ) as choice
      )`,
    [owner, JSON.stringify(writes)],
  )
}
