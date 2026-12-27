import { type ClientRequest, request as connect, createServer } from 'node:http'
import { setTimeout as delay } from 'node:timers/promises'

export type Dispatch = (request: Request) => Promise<Response>
export type Reply = { status: number; bytes: Buffer; upstreamStatus?: number }
export type Traffic = 'drop' | 'cut' | 'paced'

/** Writes one window without getting ahead of the socket. */
function write(socket: ClientRequest, bytes: Buffer) {
  return new Promise<void>((resolve, reject) =>
    socket.write(bytes, (error) => (error ? reject(error) : resolve())),
  )
}

/** Exercises a single owned request through a disposable, one-shot loopback relay. */
export async function throughRelay(
  dispatch: Dispatch,
  request: Request,
  body: Buffer,
  traffic: Traffic,
  interval: number,
): Promise<Reply> {
  const ticket = `/${crypto.randomUUID()}`
  const forwarded = Promise.withResolvers<void>()
  const upstream = Promise.withResolvers<number>()
  const signal = AbortSignal.timeout(630_000)
  const window = 16_000
  // The handler never uses a destination, method, or authorization supplied by the socket.
  let accepted = false
  const relay = createServer((incoming, outgoing) => {
    if (accepted || incoming.url !== ticket) {
      outgoing.writeHead(404).end()
      return
    }
    accepted = true
    void (async () => {
      const stopped = new AbortController()
      outgoing.once('close', () => stopped.abort())
      let payload: ReadableStream<Uint8Array<ArrayBuffer>> | undefined
      if (body.length) {
        const input = incoming[Symbol.asyncIterator]()
        payload = new ReadableStream({
          async pull(controller) {
            const next = await input.next()
            if (next.done) {
              controller.close()
              return
            }
            const bytes: unknown = next.value
            if (!Buffer.isBuffer(bytes)) throw new Error('relay body')
            controller.enqueue(Uint8Array.from(bytes))
            forwarded.resolve()
          },
          async cancel() {
            await input.return?.()
          },
        })
      }
      const init: RequestInit & { duplex: 'half' } = {
        method: request.method,
        headers: request.headers,
        body: payload,
        duplex: 'half',
        signal: AbortSignal.any([signal, stopped.signal]),
      }
      const response = await dispatch(new Request(request.url, init))
      const bytes = Buffer.from(await response.arrayBuffer())
      upstream.resolve(response.status)
      if (traffic === 'drop') {
        outgoing.destroy()
        return
      }
      outgoing.writeHead(response.status, {
        'Content-Length': bytes.length,
      })
      for (let offset = 0; offset < bytes.length; offset += window) {
        if (traffic === 'paced')
          await delay(interval, undefined, { signal: stopped.signal })
        outgoing.write(bytes.subarray(offset, offset + window))
      }
      outgoing.end()
    })().catch(() => {
      upstream.resolve(0)
      outgoing.destroy()
    })
  })
  await new Promise<void>((resolve, reject) => {
    relay.once('error', reject)
    relay.listen(0, '127.0.0.1', resolve)
  })
  try {
    const address = relay.address()
    if (!address || typeof address === 'string')
      throw new Error('relay address')
    const received = Promise.withResolvers<Reply>()
    const socket = connect(
      {
        host: '127.0.0.1',
        port: address.port,
        path: ticket,
        method: request.method,
        headers: { 'Content-Length': body.length },
        signal,
      },
      (response) => {
        const chunks: Buffer[] = []
        response.on('data', (chunk: Buffer) => chunks.push(chunk))
        response.once('end', () =>
          received.resolve({
            status: response.statusCode ?? 0,
            bytes: Buffer.concat(chunks),
          }),
        )
        response.once('error', () =>
          received.resolve({ status: 0, bytes: Buffer.alloc(0) }),
        )
      },
    )
    socket.once('error', () =>
      received.resolve({ status: 0, bytes: Buffer.alloc(0) }),
    )
    if (traffic === 'cut') {
      await write(socket, body.subarray(0, Math.floor(body.length / 2)))
      const begun = await Promise.race([
        forwarded.promise.then(() => true),
        received.promise.then(() => false),
      ])
      if (!begun) throw new Error('cut before forwarding')
      await delay(400)
      socket.destroy()
    } else {
      for (let offset = 0; offset < body.length; offset += window) {
        if (traffic === 'paced') await delay(interval, undefined, { signal })
        await write(socket, body.subarray(offset, offset + window))
      }
      socket.end()
    }
    const reply = await received.promise
    if (traffic === 'drop') {
      const upstreamStatus = await upstream.promise
      if (reply.status !== 0 || !upstreamStatus)
        throw new Error('response was not lost in the relay')
      return { ...reply, upstreamStatus }
    }
    return reply
  } finally {
    relay.closeAllConnections()
    await new Promise<void>((resolve) => relay.close(() => resolve()))
  }
}
