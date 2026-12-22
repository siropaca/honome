export interface SignInPeriod {
  readonly accountId: string
  readonly startedAt: string
  readonly endedAt: string | null
}

export interface DiagnosticOccurrence {
  readonly occurredAt: string | null
  readonly startedAt: string
  readonly endedAt: string
}

/**
 * Attributes one crash to a login period, or to the first sign-in for crashes fully before it.
 * Timestamps are ISO 8601 with offsets. Intervals are half-open, so the instant of sign-out
 * belongs to the time after sign-out. Leave the report queued if it crosses a sign-in boundary.
 * With no owner yet, keep the report and try attribution again after sign-in. The sender also
 * checks that the account is signed in and consent has been recorded.
 */
export function diagnosticOwner(
  periods: readonly SignInPeriod[],
  occurrence: DiagnosticOccurrence,
): string | null {
  const start = Date.parse(occurrence.occurredAt ?? occurrence.startedAt)
  const end = Date.parse(occurrence.occurredAt ?? occurrence.endedAt)
  if (!Number.isFinite(start) || !Number.isFinite(end) || start > end)
    return null

  let first: { accountId: string; start: number } | undefined
  let owner: string | null = null
  for (const period of periods) {
    const signIn = Date.parse(period.startedAt)
    const signOut =
      period.endedAt === null
        ? Number.POSITIVE_INFINITY
        : Date.parse(period.endedAt)
    if (!Number.isFinite(signIn) || !(signOut >= signIn)) return null
    if (!first || signIn < first.start)
      first = { accountId: period.accountId, start: signIn }
    const intersects =
      start === end
        ? start >= signIn && start < signOut
        : start < signOut && end > signIn && signIn < signOut
    if (!intersects) continue
    if (owner !== null || start < signIn || end > signOut) return null
    owner = period.accountId
  }
  if (first && end < first.start) return first.accountId
  return owner
}
