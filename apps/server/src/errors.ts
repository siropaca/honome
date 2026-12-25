import {
  type ErrorCode,
  errorStatuses,
  problemMediaType,
  type RecordOperationProblem,
} from '@honome/api'

type ProblemDetail =
  | { code: 'client_too_old'; minBuild: number; updateUrl: string | null }
  | { code: 'other_account'; chosenEmail: string }
  | { code: 'sync_reset'; epoch: string }
  | Pick<RecordOperationProblem, 'code' | 'op'>
  | {
      code: Exclude<
        ErrorCode,
        'client_too_old' | 'other_account' | 'sync_reset'
      >
    }

export class ApiError extends Error {
  readonly detail: ProblemDetail

  constructor(detail: ProblemDetail) {
    super(detail.code)
    this.detail = detail
  }
}

/** Fails with a public code that needs no problem extensions. */
export function fail(
  code: Exclude<
    ProblemDetail['code'],
    'client_too_old' | 'other_account' | 'sync_reset'
  >,
): never {
  throw new ApiError({ code })
}

/** Fails an individual commit operation and identifies the original request. */
export function failRecordOperation(
  code: RecordOperationProblem['code'],
  op: string,
): never {
  throw new ApiError({ code, op })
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
    (code === '' &&
      error instanceof Error &&
      /^(?:Connection terminated(?: unexpectedly| due to connection timeout)?|Connection ended unexpectedly|Client has encountered a connection error and is not queryable|Client was closed and is not queryable|Query read timeout|timeout exceeded when trying to connect)$/.test(
        error.message,
      )) ||
    /^(57P0[123]|58000|53300|55P03|57014|ECONNRESET|ECONNREFUSED|ECONNABORTED|ERR_STREAM_DESTROYED|ERR_STREAM_WRITE_AFTER_END|ERR_SOCKET_CLOSED|EPIPE|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|ENETUNREACH|EHOSTUNREACH)$/.test(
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
