import { type ErrorCode, errorStatuses, problemMediaType } from '@honome/api'

type ProblemDetail =
  | { code: 'client_too_old'; minBuild: number; updateUrl: string | null }
  | { code: 'other_account'; chosenEmail: string }
  | { code: Exclude<ErrorCode, 'client_too_old' | 'other_account'> }

export class ApiError extends Error {
  readonly detail: ProblemDetail

  constructor(detail: ProblemDetail) {
    super(detail.code)
    this.detail = detail
  }
}

/** Fails with a public code that needs no problem extensions. */
export function fail(
  code: Exclude<ProblemDetail['code'], 'client_too_old' | 'other_account'>,
): never {
  throw new ApiError({ code })
}

/** Reads a database or network error code without exposing its other fields. */
export function systemErrorCode(error: unknown): string {
  return typeof error === 'object' &&
    error !== null &&
    'code' in error &&
    typeof error.code === 'string'
    ? error.code
    : ''
}

/** Maps connection/timeout errors and unexpected failures to the public envelope. */
export function publicError(error: unknown): ApiError {
  if (error instanceof ApiError) return error
  const code = systemErrorCode(error)
  const unavailable =
    code.startsWith('08') ||
    /^(57P0[123]|53300|55P03|57014|ECONNRESET|ECONNREFUSED|EPIPE|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|ENETUNREACH|EHOSTUNREACH)$/.test(
      code,
    )
  return new ApiError({ code: unavailable ? 'unavailable' : 'server_error' })
}

/** Produces a problem without incorporating exception messages or database values. */
export function problemResponse(
  detail: ProblemDetail,
  requestId: string,
): Response {
  const status = errorStatuses[detail.code]
  const headers = new Headers({
    'Content-Type': problemMediaType,
    'X-Request-Id': requestId,
    'Cache-Control': 'no-store',
  })
  if (detail.code === 'rate_limited') headers.set('Retry-After', '60')
  return Response.json(
    {
      type: `urn:honome:error:${detail.code}`,
      title: detail.code.replaceAll('_', ' '),
      status,
      ...detail,
    },
    { status, headers },
  )
}
