import * as z from 'zod'
import {
  binaryTransfer,
  clientHeaders,
  developmentPaths,
  headers,
  photoTransferHeaders,
  reauthAttemptRequest,
  remoteConfig,
  routes,
  welcomeAttemptRequest,
} from './contract.ts'
import { diagnosticLimits } from './diagnostics.ts'
import {
  errorCode,
  errorStatuses,
  problem,
  problemExtensions,
  problemMediaType,
  recordOperationProblem,
} from './errors.ts'

import { recordBodies, recordLimits } from './records.ts'

/** Writes the transport shape, including strict request objects and extensible response objects. */
function schema(value: z.ZodType | null): z.core.JSONSchema.JSONSchema | null {
  return value === null ? null : z.toJSONSchema(value, { io: 'input' })
}

/** Exports the v1 contract as data for code generation and released-build snapshots. */
export function apiJsonSchema() {
  return {
    version: 'v1',
    headers,
    clientHeaders: schema(clientHeaders),
    developmentPaths,
    diagnosticLimits,
    binaryTransfer,
    photoTransferHeaders: schema(photoTransferHeaders),
    recordLimits,
    recordBodies: Object.fromEntries(
      Object.entries(recordBodies).map(([key, value]) => [key, schema(value)]),
    ),
    remoteConfig: Object.fromEntries(
      Object.entries(remoteConfig).map(([key, value]) => [key, schema(value)]),
    ),
    error: {
      mediaType: problemMediaType,
      statuses: errorStatuses,
      code: schema(errorCode),
      body: schema(problem),
      recordOperation: schema(recordOperationProblem),
      extensions: Object.fromEntries(
        Object.entries(problemExtensions).map(([key, value]) => [
          key,
          schema(value),
        ]),
      ),
    },
    attemptRequests: {
      welcome: schema(welcomeAttemptRequest),
      reauth: schema(reauthAttemptRequest),
    },
    routes: Object.fromEntries(
      Object.entries(routes).map(([name, { request, response, ...route }]) => [
        name,
        { ...route, request: schema(request), response: schema(response) },
      ]),
    ),
  }
}
