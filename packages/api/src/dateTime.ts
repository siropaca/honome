import * as z from 'zod'

const range = /^(?!0000-).*(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))$/

/**
 * Offset-aware timestamps supported by both the API and Postgres. The range is a refinement
 * because a second pattern would drop the date-time format from the exported contract.
 */
export const dateTime = z.iso
  .datetime({ offset: true })
  .refine((value) => range.test(value))
