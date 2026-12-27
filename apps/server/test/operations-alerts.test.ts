import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  evaluateAlerts,
  minute,
  repeatedRejections,
  workersCounts,
} from '../scripts/operations/alerts.ts'

test('rejections must have the same public code in all three windows', () => {
  const matching = new Map([
    ['invalid_request', 2],
    ['content_mismatch', 1],
    ['server_error', 6],
    ['private fixture', 4],
    ['upgrade_required', 4],
  ])
  assert.deepEqual(
    repeatedRejections([
      matching,
      matching,
      new Map([...matching, ['content_mismatch', 0]]),
    ]),
    [{ signal: 'record_rejection', code: 'invalid_request', count: 6 }],
  )
})

test('the watch uses closed windows, separate job deadlines and aggregate-only responses', async () => {
  const now = 187_654 * minute
  const end = Math.floor((now / minute - 5) / 15) * 15 * minute
  const queried = new Map<string, Array<[number, number]>>()
  const reader = workersCounts(
    '0'.repeat(32),
    'local fixture',
    async (_url, init) => {
      const { timeframe, parameters, view, chartType, dry, granularity } =
        JSON.parse(String(init?.body))
      assert.equal(view, 'calculations')
      assert.equal(dry, true)
      const event = String(parameters.filters[1].value)
      assert.equal(
        chartType,
        event === 'record_rejection' ? 'timeseries' : 'aggregate',
      )
      if (event === 'record_rejection') assert.equal(granularity, 15 * minute)
      const window: [number, number] = [timeframe.from, timeframe.to + 1]
      queried.set(event, [...(queried.get(event) ?? []), window])
      const hasSuccessFilter = parameters.filters.some(
        ({ key, value }: { key: string; value: unknown }) =>
          key === 'completed' && value === 1,
      )
      const aggregate = (value: number) => ({ value, sampleInterval: 1 })
      const calculations = hasSuccessFilter
        ? [{ aggregates: [aggregate(event === 'usage_expiry' ? 0 : 1)] }]
        : event === 'photo_erasure'
          ? [2, 1, 3, 4].map((value) => ({ aggregates: [aggregate(value)] }))
          : [
              {
                series: [6, 5, 4, 2].map((slot) => ({
                  time:
                    slot === 6
                      ? String(end - slot * 15 * minute)
                      : new Date(end - slot * 15 * minute + 1000).toISOString(),
                  data: [
                    {
                      ...aggregate(3),
                      groups: [{ key: 'code', value: 'content_mismatch' }],
                    },
                    {
                      ...aggregate(1),
                      groups: [{ key: 'code', value: 'private fixture' }],
                    },
                    ...(slot === 6
                      ? []
                      : [
                          {
                            ...aggregate(1),
                            groups: [{ key: 'code', value: 'invalid_request' }],
                          },
                        ]),
                  ],
                })),
              },
            ]
      return Response.json({ success: true, result: { calculations } })
    },
  )
  const backupChecks = new Map<string, number>()
  const alerts = await evaluateAlerts(
    now,
    reader,
    async (event, since) => {
      backupChecks.set(event, since)
      return event === 'backup_weekly'
    },
    'api',
    'eraser',
  )
  assert.deepEqual(queried.get('daily_cleanup'), [
    [now - 26 * 60 * minute, now],
  ])
  assert.deepEqual(queried.get('usage_expiry'), [[now - 26 * 60 * minute, now]])
  assert.deepEqual(queried.get('photo_erasure')?.[0], [now - 180 * minute, now])
  assert.equal(backupChecks.get('backup_daily'), now - 26 * 60 * minute)
  assert.equal(backupChecks.get('backup_weekly'), now - 8 * 24 * 60 * minute)
  assert.deepEqual(queried.get('record_rejection'), [[end - 90 * minute, end]])
  assert.deepEqual(
    alerts.sort((a, b) => a.signal.localeCompare(b.signal)),
    [
      { signal: 'backup_daily_absent' },
      { signal: 'corruptObjects', count: 4 },
      { signal: 'dueWithin12h', count: 2 },
      { signal: 'missingObjects', count: 3 },
      { signal: 'overdue', count: 1 },
      { signal: 'record_rejection', code: 'content_mismatch', count: 9 },
      { signal: 'usage_expiry_absent' },
    ],
  )
})

test('sampled counts fail the watch instead of reporting an estimate', async () => {
  const reader = workersCounts('0'.repeat(32), 'local fixture', async () =>
    Response.json({
      success: true,
      result: {
        calculations: [{ aggregates: [{ value: 10, sampleInterval: 2 }] }],
      },
    }),
  )
  await assert.rejects(
    reader('api', 'daily_cleanup', 0, minute),
    /sampled telemetry/,
  )
})

test('invalid and out-of-range time series fail the watch', async () => {
  const now = 187_654 * minute
  const end = Math.floor((now / minute - 5) / 15) * 15 * minute
  for (const time of [
    'unreadable',
    String(end - 90 * minute - 1),
    new Date(end).toISOString(),
  ]) {
    const reader = workersCounts(
      '0'.repeat(32),
      'local fixture',
      async (_url, init) => {
        const { chartType, parameters } = JSON.parse(String(init?.body))
        const row =
          chartType === 'timeseries'
            ? { series: [{ time, data: [] }] }
            : { aggregates: [] }
        return Response.json({
          success: true,
          result: { calculations: parameters.calculations.map(() => row) },
        })
      },
    )
    await assert.rejects(
      evaluateAlerts(now, reader, async () => true, 'api', 'eraser'),
      /workers_logs/,
    )
  }
})
