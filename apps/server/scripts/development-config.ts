const required = [
  'CLOUDFLARE_ACCOUNT_ID',
  'CLOUDFLARE_API_TOKEN',
  'DEV_HYPERDRIVE_ID',
  'DEV_PHOTO_ERASER_HYPERDRIVE_ID',
  'DEV_USAGE_ERASER_HYPERDRIVE_ID',
  'DEV_GOOGLE_CLIENT_IDS',
  'DATABASE_URL',
] as const

/** Checks prerequisites before performing any remote work. */
export function deploymentReady(env: NodeJS.ProcessEnv): boolean {
  return required.every((name) => Boolean(env[name]?.trim()))
}

/** Builds the development-only binding graph for Wrangler. */
export function developmentConfigs(
  hyperdriveId: string,
  eraserHyperdriveId: string,
  usageHyperdriveId: string,
) {
  const ids = [hyperdriveId, eraserHyperdriveId, usageHyperdriveId]
  if (
    new Set(ids).size !== ids.length ||
    !ids.every((id) => /^[0-9a-f]{32}$/.test(id))
  )
    throw new Error('Invalid Hyperdrive ID')
  const common = {
    compatibility_date: '2026-12-22',
    compatibility_flags: ['nodejs_compat'],
    observability: { logs: { enabled: true, invocation_logs: false } },
  }
  return [
    [
      'photos',
      {
        ...common,
        name: 'honome-photos-dev',
        main: '../../src/photo-worker.ts',
        workers_dev: false,
        preview_urls: false,
        r2_buckets: [{ binding: 'PHOTOS', bucket_name: 'honome-dev-photos' }],
        triggers: { crons: [] },
      },
    ],
    [
      'api',
      {
        ...common,
        name: 'honome-api',
        main: '../../src/workers.ts',
        workers_dev: true,
        preview_urls: false,
        placement: { mode: 'targeted', region: 'aws:ap-northeast-1' },
        vars: { ENVIRONMENT: 'development' },
        hyperdrive: [{ binding: 'DATABASE', id: hyperdriveId }],
        services: [{ binding: 'PHOTO_WORKER', service: 'honome-photos-dev' }],
        ratelimits: [
          ['AUTH_LIMIT', '101', 20],
          ['DIAGNOSTICS_LIMIT', '102', 10],
          ['RECORD_READ_LIMIT', '103', 240],
          ['RECORD_WRITE_LIMIT', '104', 240],
          ['PHOTO_TRANSFER_LIMIT', '105', 120],
          ['USAGE_LIMIT', '106', 10],
        ].map(([name, namespace_id, limit]) => ({
          name,
          namespace_id,
          simple: { limit, period: 60 },
        })),
        triggers: { crons: ['0 19 * * *'] },
      },
    ],
    [
      'eraser',
      {
        ...common,
        name: 'honome-photo-eraser-dev',
        main: '../../src/photo-eraser-worker.ts',
        workers_dev: false,
        preview_urls: false,
        hyperdrive: [{ binding: 'DATABASE', id: eraserHyperdriveId }],
        r2_buckets: [{ binding: 'PHOTOS', bucket_name: 'honome-dev-photos' }],
        triggers: { crons: [] },
      },
    ],
    [
      'usageExpiry',
      {
        ...common,
        name: 'honome-usage-eraser-dev',
        main: '../../src/usage-eraser-worker.ts',
        workers_dev: false,
        preview_urls: false,
        hyperdrive: [{ binding: 'DATABASE', id: usageHyperdriveId }],
        triggers: { crons: ['23 19 * * *'] },
      },
    ],
  ] as const
}
