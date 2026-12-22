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
