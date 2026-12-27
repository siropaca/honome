import { errorStatuses } from '@honome/api'
import * as z from 'zod'
import { OperationFailure } from './failure.ts'

export const minute = 60_000
const bucketMs = 15 * minute
const signalWindow = 65 * minute

type Filter = {
  key: string
  type: 'number' | 'string'
  operation: 'eq' | 'gt'
  value: number | string
}
type Calculation =
  | { operator: 'count' }
  | { operator: 'max'; key: string; keyType: 'number' }
const point = z.object({
  value: z.number().nonnegative(),
  sampleInterval: z.number().optional(),
  groups: z.array(z.object({ key: z.string(), value: z.unknown() })).optional(),
})
const responseSchema = z.object({
  success: z.literal(true),
  result: z.object({
    calculations: z.array(
      z.object({
        aggregates: z.array(point).optional(),
        series: z
          .array(z.object({ time: z.string(), data: z.array(point) }))
          .optional(),
      }),
    ),
  }),
})

/** Places an epoch-millisecond or ISO timestamp in a bucket of the requested range. */
function rejectionBucket(time: string, from: number, to: number): number {
  const at = /^\d+$/.test(time) ? Number(time) : Date.parse(time)
  if (!Number.isSafeInteger(at) || at < from || at >= to)
    throw new OperationFailure('workers_logs')
  return Math.floor((at - from) / bucketMs)
}

/** Queries only grouped counts from the official Workers Logs API. */
export function workersCounts(
  account: string,
  token: string,
  remote: typeof fetch = fetch,
) {
  if (!/^[a-f0-9]{32}$/i.test(account))
    throw new Error('Invalid telemetry configuration')
  return async (
    worker: string,
    event: string,
    from: number,
    to: number,
    filters: Filter[] = [],
    calculations: Calculation[] = [{ operator: 'count' }],
    groupByCode = false,
  ) => {
    const response = await remote(
      `https://api.cloudflare.com/client/v4/accounts/${account}/workers/observability/telemetry/query`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        signal: AbortSignal.timeout(15_000),
        redirect: 'error',
        body: JSON.stringify({
          queryId: 'honome-operations',
          timeframe: { from, to: to - 1 },
          view: 'calculations',
          chartType: groupByCode ? 'timeseries' : 'aggregate',
          ...(groupByCode ? { granularity: bucketMs } : { ignoreSeries: true }),
          limit: 100,
          dry: true,
          parameters: {
            filterCombination: 'and',
            filters: [
              {
                key: '$metadata.service',
                type: 'string',
                operation: 'eq',
                value: worker,
              },
              { key: 'event', type: 'string', operation: 'eq', value: event },
              ...filters,
            ],
            calculations,
            ...(groupByCode
              ? { groupBys: [{ type: 'string', value: 'code' }] }
              : {}),
          },
        }),
      },
    )
    if (!response.ok) throw new Error('Workers telemetry unavailable')
    const { result } = responseSchema.parse(await response.json())
    if (result.calculations.length !== calculations.length)
      throw new Error('Incomplete telemetry')
    return result.calculations.map(({ aggregates, series }) => {
      const rows = groupByCode
        ? series?.flatMap(({ time, data }) => {
            const bucket = rejectionBucket(time, from, to)
            return data.map((entry) => ({ ...entry, bucket }))
          })
        : aggregates?.map((entry) => ({ ...entry, bucket: undefined }))
      if (
        !rows ||
        rows.some((row) => row.value > 0 && row.sampleInterval !== 1)
      )
        throw new Error('Incomplete or sampled telemetry')
      return rows
    })
  }
}

type Category =
  | 'photo_erasure'
  | 'daily_cleanup'
  | 'usage_expiry'
  | 'backup_daily'
  | 'backup_weekly'
interface Alert {
  signal: string
  count?: number
  code?: string
}
const completed: Filter = {
  key: 'completed',
  type: 'number',
  operation: 'eq',
  value: 1,
}

/** Counts only known standard error codes found in all three closed 15-minute buckets. */
export function repeatedRejections(
  windows: ReadonlyArray<ReadonlyMap<string, number>>,
): Alert[] {
  if (windows.length !== 3) return []
  return [...windows[0].keys()].flatMap((code) => {
    if (!Object.hasOwn(errorStatuses, code)) return []
    const status = errorStatuses[code as keyof typeof errorStatuses]
    const counts = windows.map((window) => window.get(code) ?? 0)
    if (status < 400 || status >= 500 || counts.some((value) => value < 1))
      return []
    return [
      {
        signal: 'record_rejection',
        code,
        count: counts.reduce((sum, value) => sum + value, 0),
      },
    ]
  })
}

/** Evaluates elapsed time in the job, including thresholds beyond Monitoring's absence limit. */
export async function evaluateAlerts(
  now: number,
  cloudflare: ReturnType<typeof workersCounts>,
  backupSuccess: (
    category: 'backup_daily' | 'backup_weekly',
    since: number,
  ) => Promise<boolean>,
  apiWorker: string,
  eraserWorker: string,
): Promise<Alert[]> {
  const alerts: Alert[] = []
  const policy: Array<{ event: Category; hours: number; worker?: string }> = [
    { event: 'photo_erasure', hours: 3, worker: eraserWorker },
    { event: 'daily_cleanup', hours: 26, worker: apiWorker },
    { event: 'usage_expiry', hours: 26, worker: apiWorker },
    { event: 'backup_daily', hours: 26 },
    { event: 'backup_weekly', hours: 8 * 24 },
  ]
  await Promise.all(
    policy.map(async ({ event, hours, worker }) => {
      const since = now - hours * 60 * minute
      const succeeded = worker
        ? (await cloudflare(worker, event, since, now, [completed]))[0].some(
            (row) => row.value > 0,
          )
        : await backupSuccess(event as 'backup_daily' | 'backup_weekly', since)
      if (!succeeded) alerts.push({ signal: `${event}_absent` })
    }),
  )
  const photos = [
    'dueWithin12h',
    'overdue',
    'missingObjects',
    'corruptObjects',
  ] as const
  const metrics = await cloudflare(
    eraserWorker,
    'photo_erasure',
    now - signalWindow,
    now,
    [],
    photos.map((key) => ({ operator: 'max', key, keyType: 'number' })),
  )
  for (const [index, key] of photos.entries()) {
    const count = metrics[index][0]?.value ?? 0
    if (count) alerts.push({ signal: key, count })
  }
  // Four new buckets plus the previous two catch runs that cross the hourly boundary.
  const end = Math.floor((now - 5 * minute) / bucketMs) * bucketMs
  const start = end - 6 * bucketMs
  const [values] = await cloudflare(
    apiWorker,
    'record_rejection',
    start,
    end,
    [],
    undefined,
    true,
  )
  const windows = Array.from({ length: 6 }, () => new Map<string, number>())
  for (const value of values) {
    if (value.bucket === undefined) throw new OperationFailure('workers_logs')
    const code = value.groups?.find((group) => group.key === 'code')?.value
    if (typeof code === 'string' && Object.hasOwn(errorStatuses, code)) {
      const window = windows[value.bucket]
      window.set(code, (window.get(code) ?? 0) + value.value)
    }
  }
  const rejections = new Map<string | undefined, Alert>()
  for (let index = 0; index < 4; index++) {
    for (const alert of repeatedRejections(windows.slice(index, index + 3)))
      rejections.set(alert.code, alert)
  }
  return [...alerts, ...rejections.values()]
}
