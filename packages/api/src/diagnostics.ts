import * as z from 'zod'
import { dateTime } from './dateTime.ts'
import { buildNumber } from './errors.ts'

export const diagnosticLimits = {
  reportsPerRequest: 10,
  bytesPerRequest: 512 * 1024,
} as const

/** A uint64 carried as a decimal string, including its upper bound at runtime. */
const uint64 = z
  .string()
  .regex(/^(0|[1-9][0-9]{0,19})$/)
  .refine((value) => value.length < 20 || value <= '18446744073709551615')

const reportId = z.string().regex(/^[a-f0-9]{64}$/)
const reportText = z
  .string()
  .min(1)
  .refine((value) => !/\p{Surrogate}/u.test(value) && !value.includes('\0'))

const frame = z.strictObject({
  binaryUUID: z.guid(),
  binaryName: reportText,
  offset: uint64,
  architecture: reportText,
})

const thread = z.strictObject({
  attributed: z.boolean(),
  frames: z.array(frame),
})

/** Only the fields allowed on the wire. Frames are grouped by their originating thread. */
export const diagnosticReport = z.strictObject({
  reportId,
  kind: z.literal('crash'),
  deviceModel: reportText,
  osVersion: reportText,
  appVersion: reportText,
  appBuild: buildNumber,
  occurredAt: dateTime,
  exceptionType: uint64.nullable(),
  exceptionCode: uint64.nullable(),
  signal: z.int().nonnegative().nullable(),
  terminationReason: reportText.nullable(),
  threads: z.array(thread),
})

export const diagnosticReportsRequest = z.strictObject({
  reports: z
    .array(diagnosticReport)
    .min(1)
    .max(diagnosticLimits.reportsPerRequest),
})

/** Validates the batch and its reply IDs before checking report contents individually. */
export const diagnosticReportsEnvelope = diagnosticReportsRequest.extend({
  reports: z
    .array(z.looseObject({ reportId }))
    .min(1)
    .max(diagnosticLimits.reportsPerRequest),
})

export const diagnosticReportsResponse = z.looseObject({
  accepted: z.array(reportId),
  duplicate: z.array(reportId),
  rejected: z.array(reportId),
})
