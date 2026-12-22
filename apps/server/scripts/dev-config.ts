import { developmentPaths, headers, remoteConfig } from '@honome/api'

const [key, input] = process.argv.slice(2)
const target =
  key === 'min_build.ios'
    ? developmentPaths.minBuild
    : key === 'paid_gate.enabled'
      ? developmentPaths.paidGate
      : undefined
try {
  if (
    !target ||
    (key !== 'min_build.ios' && key !== 'paid_gate.enabled') ||
    input === undefined
  ) {
    throw new Error('Missing config key or value')
  }
  const value: unknown = JSON.parse(input)
  const parsed = remoteConfig[key].nullable().parse(value)
  const port = process.env.HONOME_SERVER_PORT ?? '8787'
  const response = await fetch(new URL(target, `http://127.0.0.1:${port}`), {
    method: 'PUT',
    headers: {
      [headers.platform]: 'ios',
      [headers.build]: '1',
      [headers.channel]: 'direct',
      [headers.authorization]: `Bearer ${process.env.DEV_ADMIN_TOKEN ?? 'honome-local-admin'}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ value: parsed }),
  })
  if (response.status !== 204) throw new Error('Configuration rejected')
  console.log('開発用の設定を更新しました。')
} catch {
  console.error(
    '開発用の設定を更新できませんでした。使い方  task server:dev-config -- <キー> <値またはnull>',
  )
  process.exitCode = 1
}
