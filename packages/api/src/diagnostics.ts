import * as z from 'zod'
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

const frame = z.strictObject({
  binaryUUID: z.guid(),
  binaryName: z.string().min(1),
  offset: uint64,
  architecture: z.string().min(1),
})

/** Only the fields allowed on the wire. The sender selects the crash frames before encoding. */
export const diagnosticReport = z.strictObject({
  reportId,
  kind: z.literal('crash'),
  deviceModel: z.string().min(1),
  osVersion: z.string().min(1),
  appVersion: z.string().min(1),
  appBuild: buildNumber,
  occurredAt: z.iso.datetime({ offset: true }),
  exceptionType: uint64.nullable(),
  exceptionCode: uint64.nullable(),
  signal: z.int().nonnegative().nullable(),
  terminationReason: z.string().min(1).nullable(),
  frames: z.array(frame),
})

export const diagnosticReportsRequest = z.strictObject({
  reports: z
    .array(diagnosticReport)
    .min(1)
    .max(diagnosticLimits.reportsPerRequest),
})

export const diagnosticReportsResponse = z.looseObject({
  accepted: z.array(reportId),
  duplicate: z.array(reportId),
  rejected: z.array(reportId),
})
