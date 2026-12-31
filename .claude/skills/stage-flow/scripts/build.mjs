// Build a stage page (段のカルテ) from docs/stages/<stage>/stage.json and tech.html.
//
// Usage:
//   node .claude/skills/stage-flow/scripts/build.mjs <stage number | stage folder> [--manifest]
//
// Writes index.html into the stage folder. With --manifest, prints the files to publish
// (index.html and the screenshots it uses) as JSON for the artifact publisher.

import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

/** What a line of the scope can be about: spec, design, tech, business. */
const DO_KINDS = ['spec', 'design', 'tech', 'biz']

/** The name of the stage page (段のカルテ), decided by the maker. */
export const PAGE_NAME = '段のカルテ'

const here = path.dirname(fileURLToPath(import.meta.url))
export const repoRoot = path.resolve(here, '../../../..')

const PHASES = ['scope', 'mock', 'tech', 'impl', 'device']
const STATUSES = ['todo', 'doing', 'review', 'ok']
/** Phases whose screens go through checklist.md before they are shown. */
const CHECKED = ['mock', 'impl', 'device']
const CAPTION_MAX = 40
const STAGE_SLOT = '<script id="stage" type="application/json">{}</script>'
/** Text from templates/tech.html that must not reach a published page. */
const TECH_PLACEHOLDERS = [
  '決めたことを言い切る見出し',
  '作り手に何が起きるかを 1〜2 文で書く',
  '図が言っていること',
  '要点の説明を 2〜4 文で書く',
]
/** A length written as a number and a unit. The maker reads how it looks, not sizes. */
const SIZE_UNIT = /\d\s*(pt|mm|px)(?![a-z])/i

/**
 * Resolves a stage argument to its folder: a number looks in docs/stages, then docs/records/stages.
 * @param {string} arg stage number or folder path
 * @returns {string} absolute folder path
 */
export function stageDir(arg) {
  if (!arg) throw new Error('stage number or folder is required')
  if (!/^\d+$/.test(arg)) return path.resolve(arg)
  for (const base of ['docs/stages', 'docs/records/stages']) {
    const dir = path.join(repoRoot, base, arg)
    // A closed stage can leave its untracked shots behind in docs/stages.
    if (existsSync(path.join(dir, 'stage.json'))) return dir
  }
  throw new Error(
    `no folder for stage ${arg} in docs/stages or docs/records/stages`,
  )
}

/**
 * Reads stage.json of a stage folder.
 * @param {string} dir stage folder
 * @returns {Record<string, any>} the stage data
 */
export function readStage(dir) {
  return JSON.parse(readFileSync(path.join(dir, 'stage.json'), 'utf8'))
}

/**
 * A pattern of the mock, as stage.json writes it (mock.groups[].shots[]).
 * @typedef {object} Shot
 * @property {string} id the pattern's id, also the name of its shots
 * @property {string} [path] the path the pattern opens at, with its query (`/library?theme=dark`)
 * @property {string} [device] a key of DEVICES
 * @property {string} [theme] light or dark
 * @property {number} [wait] more time to give the screen before it is taken, in milliseconds
 * @property {string} [caption] one line shown under the shots
 * @property {string[]} [tap] the testIDs of what is pressed to go on, ringed on the mock's shot.
 *   A flow is shown from the screen it is entered at, so one shot can stand in several flows,
 *   each time with its own caption and tap
 */

/**
 * Screen sizes in points, from docs/adr/0005-devices-and-layouts.md. Both shooters take their
 * shots at SCALE times these: shoot.mjs from the spec mock, apps/ios/Scripts/shoot-ios.ts from
 * the iOS app.
 * @type {Readonly<Record<string, { readonly width: number, readonly height: number }>>}
 */
export const DEVICES = {
  phone: { width: 393, height: 852 },
  pro: { width: 402, height: 874 },
  se: { width: 375, height: 667 },
  max: { width: 440, height: 956 },
  'duo-outer': { width: 466, height: 678 },
  'duo-open': { width: 669, height: 951 },
  'duo-book': { width: 951, height: 669 },
}
/** How many pixels a shot has for each point of its device. */
export const SCALE = 2
/** The text sizes of the spec mock (apps/spec/src/theme/textSize.ts); `l` is the default. */
export const TEXT_SIZES = [
  'xs',
  's',
  'm',
  'l',
  'xl',
  'xxl',
  'xxxl',
  'ax1',
  'ax2',
  'ax3',
  'ax4',
  'ax5',
]
/** The themes a shot can ask for; light is the default. */
export const THEMES = ['light', 'dark']

/**
 * What a shot asks of the screen it is taken on. Read in one place (shotSettings) for both
 * shooters, so that the mock and the iOS app are taken the same way.
 * @typedef {object} ShotSettings
 * @property {string} id the pattern's id
 * @property {string} path the path with its query, opened as it is
 * @property {string} route the path without its query (`/library`)
 * @property {string} device a key of DEVICES
 * @property {string} theme light or dark
 * @property {string} text a text size of TEXT_SIZES
 * @property {number | undefined} wait the time to give the screen before it is taken, in
 *   milliseconds, when the shot sets it
 * @property {string[]} taps the testIDs pressed on it, in any of the flows it stands in
 */

/**
 * Reads what a shot asks of the screen: its device, theme and text size. The device and the
 * theme may be written as the shot's field, in the path's query, or both (stage.json writes
 * both, so that the mock page and the shooter agree); when both are written they must agree.
 * The text size is read from the query alone (`text=xxxl`).
 * @param {Shot} shot a shot of stage.json, with a path
 * @returns {ShotSettings} the settings
 * @throws {Error} when a value is unknown, or the field and the query disagree
 */
export function shotSettings(shot) {
  if (!shot.path) throw new Error(`${shot.id}: no path`)
  const mark = shot.path.indexOf('?')
  const route = mark < 0 ? shot.path : shot.path.slice(0, mark)
  const query = new URLSearchParams(mark < 0 ? '' : shot.path.slice(mark + 1))
  /**
   * Reads a setting written as a field, in the query, or both.
   * @param {'device' | 'theme'} key the setting
   * @param {string} fallback the value when neither writes it
   * @returns {string} the value
   */
  const either = (key, fallback) => {
    const field = shot[key]
    const queried = query.get(key) ?? undefined
    if (field !== undefined && queried !== undefined && field !== queried)
      throw new Error(
        `${shot.id}: ${key} is "${field}" but the path says ${key}=${queried}`,
      )
    return field ?? queried ?? fallback
  }
  const device = either('device', 'phone')
  if (!Object.hasOwn(DEVICES, device))
    throw new Error(`${shot.id}: unknown device "${device}"`)
  const theme = either('theme', 'light')
  if (!THEMES.includes(theme))
    throw new Error(`${shot.id}: unknown theme "${theme}"`)
  const text = query.get('text') ?? 'l'
  if (!TEXT_SIZES.includes(text))
    throw new Error(`${shot.id}: unknown text size "${text}"`)
  return {
    id: shot.id,
    path: shot.path,
    route,
    device,
    theme,
    text,
    wait: shot.wait,
    taps: shot.tap ?? [],
  }
}

/**
 * Lists every shot of the mock in order.
 * @param {Record<string, any>} stage stage data
 * @returns {Shot[]} shots
 */
export function allShots(stage) {
  return (stage.mock?.groups ?? []).flatMap((g) => g.shots ?? [])
}

/**
 * The shots to take, in the order of stage.json: every shot with a path, or only those of the
 * ids given. A shot that stands in several flows is taken once.
 * @param {Record<string, any>} stage stage data
 * @param {readonly string[]} ids the ids to take; none takes every shot
 * @returns {ShotSettings[]} the shots and what they ask of the screen
 * @throws {Error} when an id names no shot with a path, a shot's settings cannot be read, or
 *   there is nothing to take
 */
export function pickShots(stage, ids) {
  const shots = allShots(stage).filter((s) => s.path)
  const missing = ids.filter((id) => !shots.some((s) => s.id === id))
  if (missing.length)
    throw new Error(`no shot with a path named ${missing.join(', ')}`)
  /** @type {Map<string, ShotSettings>} */
  const picked = new Map()
  for (const shot of shots) {
    if (ids.length && !ids.includes(shot.id)) continue
    const settings = shotSettings(shot)
    const before = picked.get(shot.id)
    picked.set(shot.id, {
      ...settings,
      taps: [...new Set([...(before?.taps ?? []), ...settings.taps])],
    })
  }
  if (!picked.size) throw new Error('no shots with a path in stage.json')
  return [...picked.values()]
}

/** Where the shooter writes the places of what is pressed, by shot and testID. */
export const TAPS_FILE = path.join('shots', 'mock', 'taps.json')

/**
 * Reads where the pressed parts lie on the mock's shots.
 * @param {string} dir stage folder
 * @returns {Record<string, Record<string, number[]>>} by shot id and testID: left, top, width and
 *   height, in percent of the screen
 */
export function readTaps(dir) {
  const file = path.join(dir, TAPS_FILE)
  return existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {}
}

/**
 * Reads a shooter's command line: the stage (its number or folder), then the ids of the shots
 * to take (none takes them all), and the options. Both shooters read it the same way
 * (`<stage> [id ...]`). An option the shooter does not know is refused, so that a misspelt one
 * does not quietly take every shot.
 * @param {readonly string[]} args the arguments
 * @param {{ values?: readonly string[], flags?: readonly string[] }} [known] the options that
 *   take a value (`--base <url>`), and those that do not (`--no-build`)
 * @returns {{ stage: string, ids: string[], values: Record<string, string>, flags: string[] }}
 *   what it asks for
 * @throws {Error} when the stage is missing, an option is unknown, or a value is missing
 */
export function parseShootArgs(args, known = {}) {
  const values = known.values ?? []
  const flags = known.flags ?? []
  const options = [...values, ...flags]
  const usage = `usage: <stage> [id ...]${options.map((o) => ` [${o}${values.includes(o) ? ' <value>' : ''}]`).join('')}`
  /** @type {{ stage: string, ids: string[], values: Record<string, string>, flags: string[] }} */
  const read = { stage: '', ids: [], values: {}, flags: [] }
  const rest = [...args]
  while (rest.length) {
    const arg = rest.shift() ?? ''
    if (values.includes(arg)) {
      const value = rest.shift()
      if (value === undefined || value.startsWith('--'))
        throw new Error(`${arg} needs a value\n${usage}`)
      read.values[arg] = value
    } else if (flags.includes(arg)) {
      read.flags.push(arg)
    } else if (arg.startsWith('-')) {
      throw new Error(`unknown option ${arg}\n${usage}`)
    } else if (!read.stage) {
      read.stage = arg
    } else {
      read.ids.push(arg)
    }
  }
  if (!read.stage) throw new Error(usage)
  return read
}

/**
 * Finds the phases that are shown without having gone through the checklist of past remarks, and
 * screens that were changed after they went through it.
 *
 * @param {object} stage
 * @returns {string[]} warnings
 */
export function checkChecklist(stage) {
  const warnings = CHECKED.filter(
    (key) => stage[key]?.status === 'review' && !stage[key].checked,
  ).map(
    (key) =>
      `${key} is shown but has no checked date (go through checklist.md first)`,
  )
  const { mock } = stage
  if (
    mock?.status === 'review' &&
    mock.checked &&
    mock.commit !== mock.checkedCommit
  ) {
    warnings.push(
      'mock was changed after it was checked (go through checklist.md again, then set checkedCommit)',
    )
  }
  return warnings
}

/**
 * Checks the stage data and returns problems as warnings.
 * @param {Record<string, any>} stage stage data
 * @param {string} dir stage folder
 * @returns {string[]} warnings
 */
function check(stage, dir) {
  const warn = []
  if (![...PHASES, 'done'].includes(stage.phase))
    warn.push(`phase must be one of ${PHASES.join(', ')}, done`)
  for (const key of PHASES) {
    const s = stage[key]?.status ?? 'todo'
    if (!STATUSES.includes(s))
      warn.push(`${key}.status "${s}" is not one of ${STATUSES.join(', ')}`)
    if (s === 'ok' && !stage[key]?.ok)
      warn.push(`${key} is ok but has no ok date`)
  }
  const seen = new Map()
  const taps = readTaps(dir)
  for (const shot of allShots(stage)) {
    if (shot.path) {
      try {
        shotSettings(shot)
      } catch (error) {
        warn.push(error instanceof Error ? error.message : String(error))
      }
    }
    if (!/^[a-z0-9-]+$/.test(shot.id ?? ''))
      warn.push(
        `shot id "${shot.id}" must be lowercase letters, digits and hyphens`,
      )
    if (seen.has(shot.id) && seen.get(shot.id) !== shot.path)
      warn.push(`shot id "${shot.id}" is used for two paths`)
    seen.set(shot.id, shot.path)
    for (const tap of shot.tap ?? [])
      if (!taps[shot.id]?.[tap])
        warn.push(`"${tap}" was not found on "${shot.id}"; shoot it again`)
    if ([...(shot.caption ?? '')].length > CAPTION_MAX)
      warn.push(
        `caption of "${shot.id}" is longer than ${CAPTION_MAX} characters`,
      )
    for (const kind of ['mock', 'impl']) {
      const status = stage[kind]?.status ?? 'todo'
      const skipped = kind === 'impl' && Boolean(stage.impl?.skip?.[shot.id])
      if (
        status !== 'todo' &&
        status !== 'doing' &&
        !skipped &&
        !existsSync(path.join(dir, 'shots', kind, `${shot.id}.jpg`))
      ) {
        warn.push(`missing shots/${kind}/${shot.id}.jpg`)
      }
    }
  }
  const ids = new Set(allShots(stage).map((s) => s.id))
  for (const id of Object.keys(stage.impl?.skip ?? {}))
    if (!ids.has(id)) warn.push(`impl.skip has an unknown shot id "${id}"`)
  for (const key of PHASES) {
    for (const a of stage[key]?.asks ?? []) {
      if (!a.q?.endsWith('？'))
        warn.push(`question in ${key} should end with "？": ${a.q}`)
      if (stage[key]?.status === 'ok' && !a.answer)
        warn.push(`${key} is ok but this question has no answer: ${a.q}`)
      const keys = (a.options ?? []).map((o) => o.key)
      if (a.pick && !keys.includes(a.pick))
        warn.push(`pick "${a.pick}" is not an option of: ${a.q}`)
    }
    for (const q of stage[key]?.asks ?? []) {
      for (const o of q.options ?? []) {
        if (o.image && !existsSync(path.join(dir, o.image)))
          warn.push(`missing ${o.image} (an option of "${q.q}")`)
        if (SIZE_UNIT.test(o.text ?? ''))
          warn.push(
            `write how it looks, not a size, in an option of "${q.q}": ${o.key}`,
          )
      }
      if (SIZE_UNIT.test(q.q ?? ''))
        warn.push(`write how it looks, not a size, in: ${q.q}`)
    }
    for (const r of stage[key]?.requests ?? []) {
      const text = typeof r === 'string' ? r : r?.text
      if (!text) warn.push(`a request in ${key} has no text`)
    }
  }
  warn.push(
    ...checkPhases(stage),
    ...checkChecklist(stage),
    ...checkDeviceChecks(stage.device?.checks),
  )
  if (shown(stage, 'scope')) {
    for (const k of ['title', 'goal']) if (!stage[k]) warn.push(`${k} is empty`)
    const n = stage.scope?.do?.length ?? 0
    if (n < 1) warn.push('scope.do is empty')
    else if (n > 8) warn.push(`scope.do has ${n} lines (keep it to 5-8)`)
    for (const d of stage.scope?.do ?? []) {
      const kinds = typeof d === 'string' ? [] : (d.kinds ?? [])
      const text = typeof d === 'string' ? d : d.text
      if (!kinds.length) warn.push(`scope.do has no kinds: ${text}`)
      for (const k of kinds)
        if (!DO_KINDS.includes(k))
          warn.push(`unknown kind "${k}" in scope.do: ${text}`)
    }
    if ((stage.scope?.swaps?.length ?? 0) > 3)
      warn.push('scope.swaps has more than 3 stages')
    if (!stage.scope?.recommend) warn.push('scope.recommend is empty')
  }
  if (shown(stage, 'mock') && /:8081\b/.test(stage.mock?.base ?? ''))
    warn.push(
      'mock.base points at the v0.1 prototype (8081), not the spec mock',
    )
  if (shown(stage, 'tech')) {
    const techPath = path.join(dir, 'tech.html')
    const tech = existsSync(techPath) ? readFileSync(techPath, 'utf8') : ''
    if (!tech) warn.push('tech is shown but tech.html is missing')
    const body = tech.replace(/<!--[\s\S]*?-->/g, '')
    for (const t of TECH_PLACEHOLDERS)
      if (body.includes(t)) warn.push(`tech.html still has template text: ${t}`)
    const points = body.match(/<section class="points">([\s\S]*?)<\/section>/)
    const nPoints = points ? (points[1].match(/<li[\s>]/g) ?? []).length : 0
    const nDetails = (body.match(/<section class="detail"/g) ?? []).length
    if (!nPoints) warn.push('tech.html has no points (section class="points")')
    else if (nPoints !== nDetails)
      warn.push(
        `tech.html has ${nPoints} points but ${nDetails} detail sections`,
      )
    const words = body.replace(/<[^>]*>/g, ' ')
    const size = words.match(new RegExp(`.{0,12}${SIZE_UNIT.source}`, 'i'))
    if (size)
      warn.push(
        `write how it looks, not a size, in tech.html: ${size[0].trim()}`,
      )
    for (const image of techImages(dir))
      if (!existsSync(path.join(dir, image)))
        warn.push(`missing ${image} (an image in tech.html)`)
  }
  return warn
}

/**
 * Checks the text and recorded result of each on-device check.
 * @param {Array<{ text?: unknown, result?: unknown } | null>} checks device checks
 * @returns {string[]} warnings
 */
export function checkDeviceChecks(checks = []) {
  const warn = []
  checks.forEach((check, i) => {
    const name = `device check ${i + 1}`
    if (typeof check?.text !== 'string' || !check.text.trim())
      warn.push(`${name} has no text`)
    if (!['', 'ok', 'ng'].includes(check?.result))
      warn.push(
        `${name} result must be "", "ok" or "ng": ${JSON.stringify(check?.result)}`,
      )
  })
  return warn
}

/**
 * Tells whether a phase is shown to the maker (in review or ok).
 * @param {Record<string, any>} stage stage data
 * @param {string} key phase key
 * @returns {boolean} true when the phase is in review or ok
 */
function shown(stage, key) {
  return ['review', 'ok'].includes(stage[key]?.status)
}

/**
 * Checks that the current phase and the phase statuses agree. A stage that went back to an earlier
 * phase keeps the statuses of the phases after it, with the reason in `note` (SKILL.md "工程に戻る
 * とき"), so the phases after the current one need not be todo then.
 * @param {Record<string, any>} stage stage data
 * @returns {string[]} warnings
 */
export function checkPhases(stage) {
  const warn = []
  const at =
    stage.phase === 'done' ? PHASES.length : PHASES.indexOf(stage.phase)
  if (at < 0) return warn
  PHASES.forEach((key, i) => {
    const s = stage[key]?.status ?? 'todo'
    if (i < at && s !== 'ok')
      warn.push(`${key} comes before phase ${stage.phase} but is not ok`)
    if (i === at && s === 'todo')
      warn.push(`phase is ${key} but ${key}.status is todo`)
    if (i > at && s !== 'todo' && !stage.note)
      warn.push(
        `${key} comes after phase ${stage.phase} but is not todo (when the stage went back, write why in note)`,
      )
  })
  return warn
}

/**
 * Renders index.html for a stage folder.
 * @param {string} dir stage folder
 * @returns {{ html: string, warnings: string[] }} page and warnings
 */
export function build(dir) {
  const stage = readStage(dir)
  const techPath = path.join(dir, 'tech.html')
  const techShown = (stage.tech?.status ?? 'todo') !== 'todo'
  const tech =
    techShown && existsSync(techPath)
      ? readFileSync(techPath, 'utf8').replace(/<!--[\s\S]*?-->/g, '')
      : ''
  const template = readFileSync(path.join(here, 'page.html'), 'utf8')
  const title = `段 ${stage.stage} ${stage.title}`
  const search = `HONOME の${PAGE_NAME}。段 ${stage.stage}「${stage.title}」の範囲、仕様のモックのスクショ、技術の要点、実装のスクショ、実機で試したことを、工程ごとのタブで見る。`
  const html = template
    .replaceAll('{{TITLE}}', escapeAttr(title))
    .replaceAll('{{SEARCH}}', escapeAttr(search))
    .replace('{{TECH_HTML}}', () => tech.trim())
    .replace(STAGE_SLOT, () => {
      const json = JSON.stringify({
        ...stage,
        pageName: PAGE_NAME,
        taps: readTaps(dir),
        devices: DEVICES,
      })
      return `<script id="stage" type="application/json">${json.replaceAll('<', '\\u003c')}</script>`
    })
  return { html, warnings: check(stage, dir) }
}

/**
 * Escapes text for an HTML attribute or element.
 * @param {string} text raw text
 * @returns {string} escaped text
 */
function escapeAttr(text) {
  return text.replace(
    /[&<>"]/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c],
  )
}

/**
 * Lists the pictures that the options of the asks show (paths in the stage folder).
 * @param {object} stage stage.json
 * @returns {string[]} image paths
 */
export function askImages(stage) {
  return PHASES.flatMap((key) =>
    (stage[key]?.asks ?? []).flatMap((q) =>
      (q.options ?? []).map((o) => o.image).filter(Boolean),
    ),
  )
}

/**
 * Lists the pictures that tech.html shows (paths in the stage folder).
 * @param {string} dir stage folder
 * @returns {string[]} image paths
 */
export function techImages(dir) {
  const file = path.join(dir, 'tech.html')
  if (!existsSync(file)) return []
  const body = readFileSync(file, 'utf8').replace(/<!--[\s\S]*?-->/g, '')
  return [...body.matchAll(/<img[^>]*\ssrc="(shots\/[^"]+)"/g)].map((m) => m[1])
}

/**
 * Lists the files to publish: index.html and the screenshots that exist.
 * @param {string} dir stage folder
 * @returns {Array<{ as: string, path: string }>} files
 */
export function manifest(dir) {
  const stage = readStage(dir)
  const files = [{ as: 'index.html', path: path.join(dir, 'index.html') }]
  // What only the PM checks (a group marked `hidden`) is taken, but not published.
  const shown = (stage.mock?.groups ?? []).filter((g) => !g.hidden)
  for (const shot of shown.flatMap((g) => g.shots ?? [])) {
    for (const kind of ['mock', 'impl']) {
      const file = path.join(dir, 'shots', kind, `${shot.id}.jpg`)
      const as = `shots/${kind}/${shot.id}.jpg`
      if (existsSync(file) && !files.some((f) => f.as === as))
        files.push({ as, path: file })
    }
  }
  const techShown = (stage.tech?.status ?? 'todo') !== 'todo'
  for (const image of [
    ...askImages(stage),
    ...(techShown ? techImages(dir) : []),
  ]) {
    const file = path.join(dir, image)
    if (existsSync(file) && !files.some((f) => f.as === image))
      files.push({ as: image, path: file })
  }
  return files
}

/** Runs the command line. */
function main() {
  const args = process.argv.slice(2)
  const dir = stageDir(args.find((a) => !a.startsWith('--')))
  const { html, warnings } = build(dir)
  writeFileSync(path.join(dir, 'index.html'), html)
  for (const w of warnings) console.error(`warning: ${w}`)
  if (args.includes('--manifest'))
    console.log(JSON.stringify(manifest(dir), null, 2))
  else console.log(path.join(dir, 'index.html'))
}

if (
  process.argv[1] &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)
)
  main()
