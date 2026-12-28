import { ApiError } from './errors.ts'

/** Waits for an operation only while its request or connection is still active. */
export async function withinDeadline<T>(
  signal: AbortSignal | undefined,
  work: () => Promise<T>,
): Promise<T> {
  if (!signal) return work()
  if (signal.aborted) throw new ApiError({ code: 'unavailable' })

  const aborted = Promise.withResolvers<T>()
  const stop = () => aborted.reject(new ApiError({ code: 'unavailable' }))
  signal.addEventListener('abort', stop, { once: true })
  try {
    return await Promise.race([aborted.promise, work()])
  } finally {
    signal.removeEventListener('abort', stop)
  }
}

/** Bounds preview work independently of original transfers. */
export async function withPhotoPreviewDeadline<T>(
  connection: AbortSignal,
  work: (signal: AbortSignal) => Promise<T>,
) {
  const abort = new AbortController()
  const timer = setTimeout(() => abort.abort(), 30_000)
  const signal = AbortSignal.any([connection, abort.signal])
  try {
    return await withinDeadline(signal, () => work(signal))
  } finally {
    clearTimeout(timer)
  }
}

/** Starts prepare with the metadata deadline and allows an authenticated full reread to extend it. */
export function prepareDeadline(connection: AbortSignal, faultDelayMs: number) {
  const abort = new AbortController()
  const start = performance.now()
  const signal = AbortSignal.any([connection, abort.signal])
  const expire = () => abort.abort()
  let timer = setTimeout(expire, 12_000 + faultDelayMs)
  return {
    signal,
    extendForReread() {
      if (signal.aborted) return
      clearTimeout(timer)
      timer = setTimeout(
        expire,
        Math.max(0, 225_000 + faultDelayMs - (performance.now() - start)),
      )
    },
    close() {
      clearTimeout(timer)
    },
  }
}
