import { readFile, writeFile } from 'node:fs/promises'
import { createServer as httpServer } from 'node:http'
import { registerHooks } from 'node:module'
import { pathToFileURL } from 'node:url'

const [serverPath, portFile, mode, jpegFile] = process.argv.slice(2)
const localServer = pathToFileURL(serverPath)
const photoStore = new URL('./memory-photos.ts', localServer)
const { memoryPhotoStore: originalStore } = await import(photoStore.href)

export function createServer(...args) {
  const server = httpServer(...args)
  server.once('listening', () =>
    writeFile(portFile, String(server.address().port)),
  )
  return server
}

export function memoryPhotoStore() {
  const store = originalStore()
  return {
    ...store,
    preview: async (target, expected) => {
      const found = await store.inspect(target)
      if (!found) return { state: 'missing' }
      if (
        found.sha256 !== expected.sha256 ||
        found.byteCount !== expected.byteCount
      ) {
        return { state: 'corrupt' }
      }
      if (mode === 'unavailable') return { state: 'unavailable' }
      return {
        state: 'ready',
        bytes: Uint8Array.from(await readFile(jpegFile)).buffer,
      }
    },
  }
}

const bindings = new URL(import.meta.url)
// The second import supplies test bindings without starting the listener again.
if (!bindings.searchParams.has('bindings')) {
  bindings.searchParams.set('bindings', '1')
  registerHooks({
    resolve(specifier, context, nextResolve) {
      const resolved = nextResolve(specifier, context)
      if (
        context.parentURL === localServer.href &&
        (resolved.url === 'node:http' ||
          (mode !== 'unbound' && resolved.url === photoStore.href))
      ) {
        return { url: bindings.href, shortCircuit: true }
      }
      return resolved
    },
  })
  process.env.HONOME_SERVER_PORT = '0'
  await import(localServer.href)
}
