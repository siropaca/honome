import { evaluateAlerts, workersCounts } from './operations/alerts.ts'
import { cloudRunToken } from './operations/backup-storage.ts'
import { atStage, failureStage } from './operations/failure.ts'

try {
  const {
    CLOUDFLARE_ACCOUNT_ID: account,
    CLOUDFLARE_OBSERVABILITY_TOKEN: key,
    MONITOR_PROJECT: project,
    MONITOR_API_WORKER: apiWorker,
    MONITOR_ERASER_WORKER: eraserWorker,
  } = process.env
  if (!account || !key || !project || !apiWorker || !eraserWorker)
    throw new Error('Monitoring configuration is missing')
  const now = Date.now()
  const token = await atStage('identity', cloudRunToken)
  const alerts = await evaluateAlerts(
    now,
    (...args) =>
      atStage('workers_logs', () => workersCounts(account, key)(...args)),
    (category, since) =>
      atStage('backup_logs', async () => {
        const reply = await fetch(
          'https://logging.googleapis.com/v2/entries:list',
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${token}`,
              'Content-Type': 'application/json',
            },
            signal: AbortSignal.timeout(15_000),
            redirect: 'error',
            body: JSON.stringify({
              resourceNames: [`projects/${project}`],
              filter: `resource.type="cloud_run_job" AND resource.labels.job_name="${category === 'backup_daily' ? 'backup-check' : 'backup-weekly'}" AND jsonPayload.event="${category}" AND jsonPayload.completed=1 AND timestamp>="${new Date(since).toISOString()}"`,
              pageSize: 1,
            }),
          },
        )
        if (!reply.ok) throw new Error('Backup logs unavailable')
        const data: { entries?: unknown[]; nextPageToken?: string } =
          await reply.json()
        if (!data.entries?.length && data.nextPageToken)
          throw new Error('Backup log query incomplete')
        return Boolean(data.entries?.length)
      }),
    apiWorker,
    eraserWorker,
  )
  for (const alert of alerts)
    console.log(JSON.stringify({ event: 'watch_alert', code: '', ...alert }))
  console.log(JSON.stringify({ event: 'watch_completed', completed: 1 }))
} catch (error) {
  console.error(
    JSON.stringify({
      event: 'watch_alert',
      signal: 'watch_failed',
      code: '',
      count: 1,
      stage: failureStage(error, 'configuration'),
    }),
  )
  process.exitCode = 1
}
