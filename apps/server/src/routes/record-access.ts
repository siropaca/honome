import { headers } from '@honome/api'
import { authenticate } from '../auth/sessions.ts'
import type { Deps, RateLimiter, Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import { lockHead } from '../records/stream.ts'
import type { RequestContext } from './context.ts'

/** Checks ownership and charges the account's shared budget for this endpoint. */
export async function recordAccess(
  c: RequestContext,
  deps: Deps,
  owner: string,
  budget: Parameters<RateLimiter['allow']>[0],
) {
  const authorization = c.req.header(headers.authorization)
  const access = await authenticate(deps, authorization)
  if (access.accountId !== owner) fail('owner_mismatch')
  if (!(await deps.rateLimiter.allow(budget, owner))) fail('rate_limited')
  return authorization
}

/** Locks the account and verifies the current session inside the mutation. */
export async function withRecordLock<T>(
  deps: Deps,
  target: { owner: string; epoch: string },
  authorization: string | undefined,
  work: (sql: Sql, state: Awaited<ReturnType<typeof lockHead>>) => Promise<T>,
) {
  return deps.db.transaction(async (sql) => {
    const state = await lockHead(sql, target.owner, target.epoch)
    const access = await authenticate(deps, authorization, sql, true)
    if (access.accountId !== target.owner) fail('owner_mismatch')
    return work(sql, state)
  })
}
