import { constants, createReadStream, createWriteStream } from 'node:fs'
import { copyFile, mkdir, stat } from 'node:fs/promises'
import { join } from 'node:path'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'

export interface BackupReader {
  size(name: string): Promise<number | null>
  download(name: string, file: string): Promise<void>
}
export interface BackupWriter {
  create(name: string, file: string): Promise<void>
}

/** Keeps file tests on the same create-only contract as object storage. */
export function localBackupStorage(
  folder: string,
): BackupReader & BackupWriter {
  return {
    async create(name, file) {
      await mkdir(folder, { recursive: true, mode: 0o700 })
      await copyFile(file, join(folder, name), constants.COPYFILE_EXCL)
    },
    async size(name) {
      try {
        return (await stat(join(folder, name))).size
      } catch (error) {
        if (
          error &&
          typeof error === 'object' &&
          'code' in error &&
          error.code === 'ENOENT'
        )
          return null
        throw error
      }
    },
    async download(name, file) {
      await copyFile(join(folder, name), file, constants.COPYFILE_EXCL)
    },
  }
}

/** Obtains only the Cloud Run service identity's short-lived OAuth token. */
export async function cloudRunToken() {
  const response = await fetch(
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
    {
      headers: { 'Metadata-Flavor': 'Google' },
      signal: AbortSignal.timeout(5_000),
      redirect: 'error',
    },
  )
  if (!response.ok) throw new Error('Cloud identity unavailable')
  const body: { access_token?: unknown } = await response.json()
  if (typeof body.access_token !== 'string')
    throw new Error('Cloud identity unavailable')
  return body.access_token
}

/** Uses GCS's object generation precondition so the writer never overwrites. */
export function cloudBackupStorage(
  bucket: string,
): BackupReader & BackupWriter {
  const object = encodeURIComponent(bucket)
  /** Accesses the object API without ever logging response contents. */
  const get = async (name: string, suffix = '') =>
    fetch(
      `https://storage.googleapis.com/storage/v1/b/${object}/o/${encodeURIComponent(name)}${suffix}`,
      {
        headers: { Authorization: `Bearer ${await cloudRunToken()}` },
        signal: AbortSignal.timeout(20 * 60_000),
        redirect: 'error',
      },
    )
  return {
    async create(name, file) {
      const size = (await stat(file)).size
      const token = await cloudRunToken()
      const url = new URL(
        `https://storage.googleapis.com/upload/storage/v1/b/${object}/o`,
      )
      url.search = new URLSearchParams({
        uploadType: 'media',
        name,
        ifGenerationMatch: '0',
      }).toString()
      const init: RequestInit & { duplex: 'half' } = {
        method: 'POST',
        body: Readable.toWeb(
          createReadStream(file),
        ) as ReadableStream<Uint8Array>,
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/octet-stream',
          'Content-Length': String(size),
        },
        duplex: 'half',
        redirect: 'error',
        signal: AbortSignal.timeout(20 * 60_000),
      }
      const response = await fetch(url, init)
      await response.body?.cancel()
      if (!response.ok) throw new Error('Archive upload failed')
    },
    async size(name) {
      const response = await get(name)
      if (response.status === 404) return null
      if (!response.ok) throw new Error('Archive metadata unavailable')
      const metadata: { size?: unknown } = await response.json()
      const size =
        typeof metadata.size === 'string' ? Number(metadata.size) : NaN
      if (!Number.isSafeInteger(size) || size < 1)
        throw new Error('Invalid archive metadata')
      return size
    },
    async download(name, file) {
      const response = await get(name, '?alt=media')
      if (!response.ok || !response.body) throw new Error('Archive unavailable')
      const reader = response.body.getReader()
      /** Streams response bytes without retaining the archive in memory. */
      async function* chunks() {
        try {
          while (true) {
            const chunk = await reader.read()
            if (chunk.done) return
            yield chunk.value
          }
        } finally {
          await reader.cancel().catch(() => undefined)
        }
      }
      await pipeline(
        Readable.from(chunks()),
        createWriteStream(file, { flags: 'wx', mode: 0o600 }),
      )
    },
  }
}
