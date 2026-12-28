import * as z from 'zod'
import { dateTime } from './dateTime.ts'
import {
  diagnosticReportsRequest,
  diagnosticReportsResponse,
} from './diagnostics.ts'
import { buildNumber, email, updateUrl } from './errors.ts'
import { recordUUID4, recordUUID7 } from './recordIds.ts'
import {
  photoMediaType,
  photosPrepareRequest,
  photosPrepareResponse,
  photosReadRequest,
  recordLimits,
  recordsChangesRequest,
  recordsChangesResponse,
  recordsCommitRequest,
  recordsCommitResponse,
  recordsHeadRequest,
  recordsHeadResponse,
  recordsQuestionsRequest,
  recordsQuestionsResponse,
  usageEventsRequest,
  usageEventsResponse,
} from './records.ts'

export const headers = {
  platform: 'X-HONOME-Platform',
  build: 'X-HONOME-Build',
  channel: 'X-HONOME-Channel',
  requestId: 'X-Request-Id',
  authorization: 'Authorization',
  owner: 'X-HONOME-Owner',
  epoch: 'X-HONOME-Epoch',
  photoId: 'X-HONOME-Photo-Id',
  saveId: 'X-HONOME-Save-Id',
  preview: 'X-HONOME-Preview',
  retryAfter: 'Retry-After',
  developmentFault: 'X-HONOME-Fault',
} as const

/** Parsed client headers. Before validation, replace a missing or invalid request ID. */
export const clientHeaders = z.object({
  [headers.platform]: z.literal('ios'),
  [headers.build]: z
    .string()
    .regex(/^[1-9][0-9]*$/)
    .refine((value) => buildNumber.safeParse(Number(value)).success),
  [headers.channel]: z.enum(['direct', 'store']),
  [headers.requestId]: z.guid(),
})

export const remoteConfig = {
  'min_build.ios': buildNumber,
  'paid_gate.enabled': z.boolean(),
} as const
export type RemoteConfigKey = keyof typeof remoteConfig

/** Body-less responses are represented in the contract by a null schema, with status 204. */
export const appStatusResponse = z.looseObject({
  client: z.enum(['ok', 'too_old']),
  minBuild: buildNumber,
  updateUrl,
})

const account = z.looseObject({ id: z.uuidv4(), email })
const sessionId = z.uuidv7()
// A 32-byte value has 43 base64url characters. Its final character carries only four bits.
const bytes32 = '[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]'
const base64url32 = z.string().regex(new RegExp(`^${bytes32}$`))
const refreshToken = z.string().regex(new RegExp(`^hnm_rt_${bytes32}$`))

const attempt = { attemptId: z.uuidv7(), secretHash: base64url32 }
export const welcomeAttemptRequest = z.strictObject({
  ...attempt,
  intent: z.literal('welcome'),
  consent: z.strictObject({ bundle: z.string().min(1), agreedAt: dateTime }),
})
export const reauthAttemptRequest = z.strictObject({
  ...attempt,
  intent: z.literal('reauth'),
  expectedAccountId: account.shape.id,
})
export const authAttemptsRequest = z.discriminatedUnion('intent', [
  welcomeAttemptRequest,
  reauthAttemptRequest,
])
export const authAttemptsResponse = z.looseObject({
  nonce: z.string().min(1),
  expiresAt: dateTime,
})

export const authGoogleRequest = z.strictObject({
  attemptId: attempt.attemptId,
  attemptSecret: base64url32,
  idToken: z.string().min(1),
})

export const session = z.looseObject({
  id: sessionId,
  accessToken: z.string().regex(new RegExp(`^hnm_at_${bytes32}$`)),
  accessTokenExpiresAt: dateTime,
  refreshToken,
})
export const authGoogleResponse = z.looseObject({
  account: account.extend({ createdNow: z.boolean() }),
  session,
})

export const authRefreshRequest = z.strictObject({ refreshToken })
export const authRevokeRequest = z.strictObject({
  refreshTokens: z.array(refreshToken).min(1),
})
export const meResponse = z.looseObject({
  account,
  session: z.looseObject({ id: sessionId }),
  features: z.looseObject({ premium: z.boolean() }),
  consents: z
    .looseObject({
      privacy: z.looseObject({
        allowed: z.boolean(),
        confirmedOrdinal: z.int().nonnegative().nullable(),
      }),
    })
    .optional(),
})

interface Route {
  readonly method: 'GET' | 'POST' | 'PUT'
  readonly path: `/v1/${string}`
  readonly auth: 'none' | 'accessToken' | 'attemptSecret'
  readonly minimumBuild: boolean
  readonly timeoutSeconds: number
  readonly status: 200 | 201 | 204
  readonly request: z.ZodType | null
  readonly response: z.ZodType | null
}

/** The public HTTP contract. The keys also name the files in examples/. */
export const routes = {
  health: {
    method: 'GET',
    path: '/v1/health',
    auth: 'none',
    minimumBuild: false,
    timeoutSeconds: 30,
    status: 200,
    request: null,
    response: z.looseObject({ ok: z.literal(true) }),
  },
  'app-status': {
    method: 'GET',
    path: '/v1/app/status',
    auth: 'none',
    minimumBuild: false,
    timeoutSeconds: 10,
    status: 200,
    request: null,
    response: appStatusResponse,
  },
  'auth-attempts': {
    method: 'POST',
    path: '/v1/auth/attempts',
    auth: 'none',
    minimumBuild: true,
    timeoutSeconds: 15,
    status: 200,
    request: authAttemptsRequest,
    response: authAttemptsResponse,
  },
  'auth-google': {
    method: 'POST',
    path: '/v1/auth/google',
    auth: 'attemptSecret',
    minimumBuild: true,
    timeoutSeconds: 15,
    status: 200,
    request: authGoogleRequest,
    response: authGoogleResponse,
  },
  'auth-refresh': {
    method: 'POST',
    path: '/v1/auth/refresh',
    auth: 'none',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: authRefreshRequest,
    response: session,
  },
  'auth-revoke': {
    method: 'POST',
    path: '/v1/auth/revoke',
    auth: 'none',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 204,
    request: authRevokeRequest,
    response: null,
  },
  me: {
    method: 'GET',
    path: '/v1/me',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: null,
    response: meResponse,
  },
  'diagnostics-reports': {
    method: 'POST',
    path: '/v1/diagnostics/reports',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: diagnosticReportsRequest,
    response: diagnosticReportsResponse,
  },
  'records-head': {
    method: 'POST',
    path: '/v1/records/head',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: recordsHeadRequest,
    response: recordsHeadResponse,
  },
  'records-changes': {
    method: 'POST',
    path: '/v1/records/changes',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: recordsChangesRequest,
    response: recordsChangesResponse,
  },
  'records-questions': {
    method: 'POST',
    path: '/v1/records/questions',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: recordsQuestionsRequest,
    response: recordsQuestionsResponse,
  },
  'records-commit': {
    method: 'POST',
    path: '/v1/records/commit',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: recordsCommitRequest,
    response: recordsCommitResponse,
  },
  'photos-prepare': {
    method: 'POST',
    path: '/v1/photos/prepare',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: photosPrepareRequest,
    response: photosPrepareResponse,
  },
  'photos-content': {
    method: 'PUT',
    path: '/v1/photos/content',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 630,
    status: 201,
    request: null,
    response: null,
  },
  'photos-read': {
    method: 'POST',
    path: '/v1/photos/read',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 630,
    status: 200,
    request: photosReadRequest,
    response: null,
  },
  'usage-events': {
    method: 'POST',
    path: '/v1/usage/events',
    auth: 'accessToken',
    minimumBuild: true,
    timeoutSeconds: 30,
    status: 200,
    request: usageEventsRequest,
    response: usageEventsResponse,
  },
} as const satisfies Record<string, Route>

export type RouteName = keyof typeof routes

/** The development-only paths whose request and response bodies are left to the server work. */
export const developmentPaths = {
  config: '/v1/dev/config/*',
  minBuild: '/v1/dev/config/min_build.ios',
  paidGate: '/v1/dev/config/paid_gate.enabled',
  gated: '/v1/dev/gated',
  revokeCurrentSession: '/v1/dev/sessions/current/revoke',
  currentEmail: '/v1/dev/accounts/current/email',
  lab: '/v1/lab/*',
} as const

const photoLength = z.string().regex(/^[1-9][0-9]*$/)

/** Canonical headers for a reserved upload and for a successful original response. */
export const photoTransferHeaders = z.object({
  [headers.owner]: recordUUID4,
  [headers.epoch]: recordUUID4,
  [headers.photoId]: recordUUID7,
  [headers.saveId]: recordUUID7,
  'Content-Type': photoMediaType,
  'Content-Length': photoLength.refine(
    (value) => Number(value) <= recordLimits.photoBytes,
  ),
})

/** Reads standard HTTP casing through Headers and distinguishes invalid metadata from size limits. */
export function readPhotoTransferHeaders(input: Headers) {
  const size = photoLength.safeParse(input.get('Content-Length'))
  if (size.success && Number(size.data) > recordLimits.photoBytes)
    return { ok: false, code: 'payload_too_large' } as const
  const values = Object.fromEntries(
    Object.keys(photoTransferHeaders.shape).map((key) => [key, input.get(key)]),
  )
  const parsed = photoTransferHeaders.safeParse(values)
  return parsed.success
    ? ({ ok: true, value: parsed.data } as const)
    : ({ ok: false, code: 'invalid_request' } as const)
}

/** Binary transport metadata. A null JSON schema does not imply an absent binary body. */
export const binaryTransfer = {
  headers: [headers.owner, headers.epoch, headers.photoId, headers.saveId],
  mediaTypes: photoMediaType.options,
  upload: {
    route: 'photos-content',
    alreadyPresentStatus: 412,
    alreadyPresentBody: null,
  },
  download: {
    route: 'photos-read',
  },
} as const
