import { type RemoteConfigKey, remoteConfig } from '@honome/api'
import { minute, timeId } from './auth/tokens.ts'
import type { Deps } from './deps.ts'

interface Values {
  minBuild: number
  paidGate: boolean
}
interface ConfigRow {
  key: string
  value: unknown
  expires_at: Date | null
}

export interface ConfigReader {
  /** Loads current configuration, optionally bypassing the isolate cache. */
  read(fresh?: boolean): Promise<Values>
  /** Invalidates this isolate's previous view after a development write. */
  invalidate(): void
}

/** Reads production values and, in development, overlays unexpired development settings. */
export function configReader(deps: Deps): ConfigReader {
  let cached: { values: Values; until: number } | undefined
  let generation = 0
  return {
    read: async (fresh = false) => {
      const now = deps.clock.now()
      if (!fresh && cached && cached.until > now) return cached.values
      const version = generation
      const keys = Object.keys(remoteConfig)
      if (deps.config.environment === 'development')
        keys.push(...keys.map(overrideKey))
      const rows = await deps.db.query<ConfigRow>(
        'select key, value, expires_at from remote_config where key = any($1::text[])',
        [keys],
      )
      let until = now + minute
      const active = new Map<string, unknown>()
      for (const row of rows) {
        const expiration = row.expires_at?.getTime()
        if (expiration !== undefined) {
          if (expiration <= now) continue
          until = Math.min(until, expiration)
        }
        active.set(row.key, row.value)
      }
      const values = {
        minBuild: remoteConfig['min_build.ios'].parse(
          active.get(overrideKey('min_build.ios')) ??
            active.get('min_build.ios') ??
            1,
        ),
        paidGate: remoteConfig['paid_gate.enabled'].parse(
          active.get(overrideKey('paid_gate.enabled')) ??
            active.get('paid_gate.enabled') ??
            false,
        ),
      }
      if (!fresh && generation === version) cached = { values, until }
      return values
    },
    invalidate: () => {
      generation++
      cached = undefined
    },
  }
}

/** Uses a dedicated row so expiration restores the previously configured value. */
function overrideKey(key: string): string {
  return `development:${key}`
}

/** Writes or clears a 15-minute development override, recording the operation atomically. */
export async function overrideConfig(
  deps: Deps,
  key: RemoteConfigKey,
  value: number | boolean | null,
): Promise<void> {
  const now = deps.clock.now()
  const stored = overrideKey(key)
  await deps.db.transaction(async (sql) => {
    if (value === null) {
      await sql.query('delete from remote_config where key = $1', [stored])
    } else {
      await sql.query(
        `insert into remote_config (key, value, expires_at, updated_at, updated_by)
         values ($1, $2, $3, $4, 'development')
         on conflict (key) do update set value = excluded.value, expires_at = excluded.expires_at,
           updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
        [
          stored,
          JSON.stringify(value),
          new Date(now + 15 * minute),
          new Date(now),
        ],
      )
    }
    await sql.query(
      `insert into remote_config_history (id, key, value, changed_at, changed_by)
       values ($1, $2, $3, $4, 'development')`,
      [timeId(now, deps.random), stored, JSON.stringify(value), new Date(now)],
    )
  })
}
