// Take the screenshots of a stage's patterns from the spec mock (Expo on the web) with headless
// Chrome over the DevTools protocol. Needs no extra packages: Node's fetch and WebSocket only.
//
// Usage:
//   node .claude/skills/stage-flow/scripts/shoot.mjs <stage number | stage folder> [id ...] [--base <url>]
//
// Each shot in stage.json mock.groups[].shots[] (or only the ids given) is opened at
// <base><shot.path> and saved as shots/mock/<id>.jpg. What a shot asks of the screen (device,
// theme, text size) is read by build.mjs's shotSettings, as the iOS shooter reads it; wait (ms)
// gives the page more time.
// The base is --base, else mock.base in stage.json. There is no default: the v0.1 prototype
// also runs on 8081, and shooting it by mistake is easy.
// Screenshots of the iOS app (shots/impl) are taken by apps/ios/Scripts/shoot-ios.ts, at the
// same sizes.

import { spawn } from 'node:child_process'
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  DEVICES,
  parseShootArgs,
  pickShots,
  readStage,
  readTaps,
  SCALE,
  stageDir,
  TAPS_FILE,
} from './build.mjs'

const CHROME =
  process.env.CHROME ??
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

// Expo's development server draws a mark in the corner while it reconnects; it is not of the app.
const HIDE_DEV_MARK = `document.head.appendChild(document.createElement('style')).textContent =
  '.__expo_fast_refresh { display: none !important; }'`

/**
 * Waits for the given time.
 * @param {number} ms milliseconds
 * @returns {Promise<void>} resolves after the time
 */
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

/**
 * Starts headless Chrome with a throwaway profile and returns its DevTools port.
 * @returns {Promise<{ port: number, stop: () => Promise<void> }>} the port and a stopper
 */
async function launch() {
  const profile = mkdtempSync(path.join(tmpdir(), 'stage-shoot-'))
  const proc = spawn(
    CHROME,
    [
      '--headless=new',
      '--remote-debugging-port=0',
      `--user-data-dir=${profile}`,
      '--hide-scrollbars',
      '--no-first-run',
      '--no-default-browser-check',
      'about:blank',
    ],
    { stdio: 'ignore' },
  )
  const exited = new Promise((resolve) => proc.once('exit', resolve))
  const stop = async () => {
    proc.kill()
    await Promise.race([exited, sleep(5000)])
    rmSync(profile, {
      recursive: true,
      force: true,
      maxRetries: 5,
      retryDelay: 200,
    })
  }
  const file = path.join(profile, 'DevToolsActivePort')
  for (let i = 0; i < 150; i++) {
    if (existsSync(file)) {
      const port = Number(readFileSync(file, 'utf8').split('\n')[0])
      if (port) return { port, stop }
    }
    await sleep(100)
  }
  await stop()
  throw new Error(`Chrome did not start (${CHROME})`)
}

/** How many shots are taken side by side, each in a tab of its own. */
const TABS = 4

/**
 * Opens a tab and returns a small DevTools client for it.
 * @param {number} port DevTools port
 * @returns {Promise<{ send: (method: string, params?: object) => Promise<any>, on: (method: string, fn: (params: any) => void) => () => void, close: () => void }>} client
 */
async function connect(port) {
  const opened = await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, {
    method: 'PUT',
  })
  const page = await opened.json()
  const ws = new WebSocket(page.webSocketDebuggerUrl)
  await new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve, { once: true })
    ws.addEventListener('error', reject, { once: true })
  })
  let next = 0
  const pending = new Map()
  const listeners = new Map()
  ws.addEventListener('message', (event) => {
    const msg = JSON.parse(event.data)
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id)
      pending.delete(msg.id)
      if (msg.error) reject(new Error(msg.error.message))
      else resolve(msg.result)
    } else if (msg.method) {
      for (const fn of listeners.get(msg.method) ?? []) fn(msg.params)
    }
  })
  return {
    send(method, params = {}) {
      next += 1
      const id = next
      ws.send(JSON.stringify({ id, method, params }))
      return new Promise((resolve, reject) =>
        pending.set(id, { resolve, reject }),
      )
    },
    on(method, fn) {
      const list = listeners.get(method) ?? []
      list.push(fn)
      listeners.set(method, list)
      return () =>
        listeners.set(
          method,
          (listeners.get(method) ?? []).filter((f) => f !== fn),
        )
    },
    close() {
      ws.close()
    },
  }
}

/**
 * Waits until no network request has been in flight for a while.
 * @param {Set<string>} inflight request ids in flight
 * @param {number} quiet milliseconds without requests
 * @param {number} limit milliseconds to give up after
 * @returns {Promise<void>} resolves when idle or at the limit
 */
async function networkIdle(inflight, quiet = 600, limit = 20000) {
  const start = Date.now()
  let idleSince = Date.now()
  while (Date.now() - start < limit) {
    if (inflight.size > 0) idleSince = Date.now()
    else if (Date.now() - idleSince >= quiet) return
    await sleep(100)
  }
}

/**
 * Finds where the parts that are pressed lie on the open page.
 * @param {Awaited<ReturnType<typeof connect>>} cdp client
 * @param {readonly string[]} taps testIDs
 * @returns {Promise<Record<string, number[]>>} left, top, width and height in percent of the
 *   screen, by testID; what is not on the screen is left out
 */
async function findTaps(cdp, taps) {
  const { result } = await cdp.send('Runtime.evaluate', {
    returnByValue: true,
    expression: `Object.fromEntries(${JSON.stringify(taps)}.flatMap((id) => {
      for (const part of document.querySelectorAll('[data-testid="' + id + '"]')) {
        const r = part.getBoundingClientRect()
        const mid = [r.left + r.width / 2, r.top + r.height / 2]
        if (!r.width || mid[0] < 0 || mid[1] < 0 || mid[0] > innerWidth || mid[1] > innerHeight) continue
        return [[id, [r.left / innerWidth, r.top / innerHeight, r.width / innerWidth, r.height / innerHeight].map((n) => Math.round(n * 1e4) / 100)]]
      }
      return []
    }))`,
  })
  return result.value ?? {}
}

/**
 * Opens one shot and saves it as a JPEG.
 * @param {Awaited<ReturnType<typeof connect>>} cdp client
 * @param {Set<string>} inflight request ids in flight
 * @param {string} url page to open
 * @param {import('./build.mjs').ShotSettings} shot what the shot asks of the screen
 * @param {string} out output file
 * @returns {Promise<Record<string, number[]>>} where what is pressed lies (findTaps)
 */
async function shootOne(cdp, inflight, url, shot, out) {
  const device = DEVICES[shot.device]
  await cdp.send('Emulation.setDeviceMetricsOverride', {
    ...device,
    deviceScaleFactor: SCALE,
    mobile: true,
  })
  await cdp.send('Emulation.setEmulatedMedia', {
    features: [
      { name: 'prefers-color-scheme', value: shot.theme },
      // Motion is turned down so that every shot shows the settled screen.
      { name: 'prefers-reduced-motion', value: 'reduce' },
    ],
  })
  const loaded = new Promise((resolve) => {
    const off = cdp.on('Page.loadEventFired', () => {
      off()
      resolve()
    })
  })
  await cdp.send('Page.navigate', { url })
  await Promise.race([loaded, sleep(30000)])
  await networkIdle(inflight)
  await cdp.send('Runtime.evaluate', {
    expression: 'document.fonts.ready.then(() => true)',
    awaitPromise: true,
  })
  await cdp.send('Runtime.evaluate', { expression: HIDE_DEV_MARK })
  await sleep(shot.wait ?? 800)
  const { data } = await cdp.send('Page.captureScreenshot', {
    format: 'jpeg',
    quality: 82,
  })
  writeFileSync(out, Buffer.from(data, 'base64'))
  return findTaps(cdp, shot.taps)
}

/** Runs the command line. */
async function main() {
  const args = parseShootArgs(process.argv.slice(2), { values: ['--base'] })
  const dir = stageDir(args.stage)
  const stage = readStage(dir)
  const base = (args.values['--base'] || stage.mock?.base || '').replace(
    /\/$/,
    '',
  )
  if (!base)
    throw new Error(
      'set mock.base in stage.json (the spec mock URL) or pass --base',
    )
  const shots = pickShots(stage, args.ids)
  const outDir = path.join(dir, 'shots', 'mock')
  mkdirSync(outDir, { recursive: true })

  const chrome = await launch()
  const places = readTaps(dir)
  const waiting = [...shots]
  /** Takes shots in a tab until none is waiting. */
  async function shootInTab() {
    const cdp = await connect(chrome.port)
    const inflight = new Set()
    cdp.on('Network.requestWillBeSent', (p) => inflight.add(p.requestId))
    cdp.on('Network.loadingFinished', (p) => inflight.delete(p.requestId))
    cdp.on('Network.loadingFailed', (p) => inflight.delete(p.requestId))
    await cdp.send('Page.enable')
    await cdp.send('Network.enable')
    await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true })
    // A field being written in has its caret, as on the phone.
    await cdp.send('Emulation.setFocusEmulationEnabled', { enabled: true })
    for (let shot = waiting.shift(); shot; shot = waiting.shift()) {
      const out = path.join(outDir, `${shot.id}.jpg`)
      const url = `${base}${shot.path}`
      inflight.clear()
      places[shot.id] = await shootOne(cdp, inflight, url, shot, out)
      console.log(`shots/mock/${shot.id}.jpg`)
    }
    cdp.close()
  }
  try {
    const tabs = Math.min(TABS, shots.length)
    await Promise.all(Array.from({ length: tabs }, shootInTab))
    writeFileSync(path.join(dir, TAPS_FILE), JSON.stringify(places))
  } finally {
    await chrome.stop()
  }
}

if (
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  main().catch((error) => {
    console.error(error.message)
    process.exit(1)
  })
}
