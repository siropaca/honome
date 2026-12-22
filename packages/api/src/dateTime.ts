import * as z from 'zod'

/** Offset-aware timestamps supported by both the API and Postgres. */
export const dateTime = z.iso
  .datetime({ offset: true })
  .regex(/^(?!0000-).*(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))$/)
