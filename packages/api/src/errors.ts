import * as z from 'zod'
import { recordUUID4, recordUUID7 } from './recordIds.ts'

/** Response status for each v1 problem code. Server failures may use any 5xx status. */
export const errorStatuses = {
  invalid_request: 400,
  access_token_invalid: 401,
  session_revoked: 401,
  session_expired: 401,
  google_token_invalid: 401,
  email_not_verified: 403,
  entitlement_required: 403,
  client_too_old: 403,
  owner_mismatch: 403,
  attempt_unknown: 404,
  account_not_found: 404,
  record_not_found: 404,
  photo_missing: 404,
  other_account: 409,
  request_mismatch: 409,
  sync_reset: 409,
  photo_corrupt: 409,
  retired: 409,
  busy: 409,
  attempt_expired: 410,
  photo_erased: 410,
  payload_too_large: 413,
  unknown_document: 422,
  content_mismatch: 422,
  preview_unavailable: 422,
  rate_limited: 429,
  server_error: 500,
  unavailable: 503,
} as const

export type ErrorCode = keyof typeof errorStatuses

export const errorCode = z.enum(Object.keys(errorStatuses) as ErrorCode[])
export const buildNumber = z.int().min(1).max(2_147_483_647)
export const updateUrl = z.url({ protocol: /^https$/ }).nullable()
/** Preserves Google-verified addresses without imposing a second mailbox grammar. */
export const email = z
  .string()
  .min(3)
  .max(254)
  .regex(/^\S+@\S+$/)
  .refine(
    (value) =>
      !/\p{Surrogate}/u.test(value) &&
      [...value].every((character) => {
        const code = character.charCodeAt(0)
        return code >= 32 && (code < 127 || code >= 160)
      }),
  )

export const problemMediaType = 'application/problem+json'

/** The fields every v1 client can read, including for an unknown problem code. */
export const problemEnvelope = z.looseObject({
  type: z.string().regex(/^urn:honome:error:[a-z][a-z_0-9]*$/),
  title: z.string().min(1),
  status: z.int().min(400).max(599),
  code: z.string().regex(/^[a-z][a-z_0-9]*$/),
})

export const problemExtensions = {
  client_too_old: z.looseObject({ minBuild: buildNumber, updateUrl }),
  other_account: z.looseObject({ chosenEmail: email }),
  sync_reset: z.looseObject({ epoch: recordUUID4 }),
} as const

/** The server's known problems; the envelope is also available to older readers. */
export const problem = problemEnvelope
  .extend({ code: errorCode })
  .superRefine((value, context) => {
    if (value.type !== `urn:honome:error:${value.code}`) {
      context.addIssue({
        code: 'custom',
        path: ['type'],
        message: 'Type must match code',
      })
    }
    const expected = errorStatuses[value.code]
    if (expected >= 500 ? value.status < 500 : value.status !== expected) {
      context.addIssue({
        code: 'custom',
        path: ['status'],
        message: 'Status must match code',
      })
    }
    if (
      value.code === 'client_too_old' ||
      value.code === 'other_account' ||
      value.code === 'sync_reset'
    ) {
      const result = problemExtensions[value.code].safeParse(value)
      if (!result.success) {
        for (const issue of result.error.issues) {
          context.addIssue({
            code: 'custom',
            path: issue.path,
            message: issue.message,
          })
        }
      }
    }
  })

/** A conflict or content failure attributable to one operation in a commit. */
export const recordOperationProblem = problem.safeExtend({
  code: z.enum(['request_mismatch', 'retired', 'busy', 'content_mismatch']),
  op: recordUUID7,
})

export type ApiProblem = z.infer<typeof problem>

export type RecordOperationProblem = z.infer<typeof recordOperationProblem>
