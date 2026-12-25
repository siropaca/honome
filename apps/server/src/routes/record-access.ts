import { headers } from '@honome/api'
import { authenticate } from '../auth/sessions.ts'
import type { Deps, RateLimiter } from '../deps.ts'
import { fail } from '../errors.ts'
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
