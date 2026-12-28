import { createServer } from 'node:http'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { createApp } from '../src/app.ts'
import {
  clientIdList,
  developmentVerifier,
  googleVerifier,
} from '../src/auth/google.ts'
import { minute } from '../src/auth/tokens.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { type Deps, systemClock, systemRandom } from '../src/deps.ts'
import { memoryPhotoStore } from './memory-photos.ts'
import { startPGlite } from './pglite.ts'
import { localAudience, localKey } from './test-issuer.ts'

const port = Number(process.env.HONOME_SERVER_PORT ?? 8787)
try {
  await start(port)
} catch {
  console.error('手元のサーバーを起動できませんでした。')
  process.exitCode = 1
}

/** Starts the HTTP bridge and an isolated, in-memory database. */
async function start(port: number): Promise<void> {
  const engine = await startPGlite()
  try {
    await migrate(engine.db)
    await registerDocuments(engine.db)
    const { verification } = await localKey()
    const deps: Deps = {
      db: engine.db,
      photos: memoryPhotoStore(),
      clock: systemClock,
      random: systemRandom,
      google: developmentVerifier(
        // With no client ID given, every Google token is refused before any key is fetched.
        googleVerifier({
          clock: systemClock,
          clientIds: clientIdList(process.env.GOOGLE_CLIENT_IDS),
        }),
        {
          clock: systemClock,
          clientIds: [localAudience],
          jwks: { keys: [verification] },
        },
      ),
      config: {
        environment: 'development',
        updateUrl: null,
        adminToken: process.env.DEV_ADMIN_TOKEN ?? 'honome-local-admin',
      },
      rateLimiter: localRateLimiter(),
      logger: (entry) => console.log(JSON.stringify(entry)),
    }
    const app = createApp(deps)
    const server = createServer(async (incoming, outgoing) => {
      try {
        const method = incoming.method ?? 'GET'
        const headers = new Headers()
        for (const [key, value] of Object.entries(incoming.headers)) {
          if (value !== undefined)
            headers.set(
              key,
              typeof value === 'string' ? value : value.join(', '),
            )
        }
        const init: RequestInit & { duplex?: 'half' } = { method, headers }
        if (method !== 'GET' && method !== 'HEAD') {
          init.body = Readable.toWeb(
            incoming,
          ) as unknown as ReadableStream<Uint8Array>
          init.duplex = 'half'
        }
        const request = new Request(
          new URL(incoming.url ?? '/', 'http://localhost'),
          init,
        )
        const response = await app.fetch(request, {
          ip: incoming.socket.remoteAddress,
        })
        outgoing.writeHead(
          response.status,
          Object.fromEntries(response.headers),
        )
        if (response.body) {
          await pipeline(
            Readable.fromWeb(
              response.body as Parameters<typeof Readable.fromWeb>[0],
            ),
            outgoing,
          )
        } else {
          outgoing.end()
        }
      } catch {
        if (outgoing.headersSent) outgoing.destroy()
        else {
          outgoing.statusCode = 500
          outgoing.end()
        }
      }
    })
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject)
      server.listen(port, '127.0.0.1', resolve)
    })
    console.log(`手元のサーバーを起動しました http://localhost:${port}`)
    /** Closes the listener, then releases the embedded database. */
    function stop(): void {
      server.close(() => {
        void engine.close()
      })
    }
    process.once('SIGINT', stop)
    process.once('SIGTERM', stop)
  } catch (error) {
    await engine.close()
    throw error
  }
}

/** Mirrors the Worker budgets for a single local process. */
function localRateLimiter(): Deps['rateLimiter'] {
  const counts = new Map<string, number>()
  let window = -1
  return {
    allow: async (bucket, key) => {
      const time = Math.floor(Date.now() / minute)
      if (time !== window) {
        counts.clear()
        window = time
      }
      const id = `${bucket}:${key}`
      const used = (counts.get(id) ?? 0) + 1
      counts.set(id, used)
      return (
        used <=
        {
          auth: 20,
          diagnostics: 10,
          recordRead: 240,
          recordWrite: 240,
          photoTransfer: 120,
          photoPreview: 600,
          usage: 10,
        }[bucket]
      )
    },
  }
}
