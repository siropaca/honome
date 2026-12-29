// Close a stage: move docs/stages/<stage> to docs/records/stages/<stage>, shrink the
// screenshots so they can be kept in git, and rebuild the stage page there.
//
// Usage:
//   node .claude/skills/stage-flow/scripts/close.mjs <stage number>
//
// Shrinking uses macOS sips (no extra dependency). Each shot is resized so its longer side
// is at most MAX_SIDE pixels and saved as JPEG at QUALITY.

import { execFileSync } from 'node:child_process'
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  writeFileSync,
} from 'node:fs'
import path from 'node:path'
import { build, readStage, repoRoot } from './build.mjs'
import { checkRetro } from './retro.mjs'

const MAX_SIDE = 960
const QUALITY = 70

/**
 * Shrinks every JPEG in a folder in place.
 * @param {string} dir folder of screenshots
 * @returns {number} how many files were shrunk
 */
function shrinkAll(dir) {
  if (!existsSync(dir)) return 0
  const files = readdirSync(dir).filter((f) => f.endsWith('.jpg'))
  for (const f of files) {
    const file = path.join(dir, f)
    execFileSync(
      'sips',
      [
        '-Z',
        String(MAX_SIDE),
        '-s',
        'format',
        'jpeg',
        '-s',
        'formatOptions',
        String(QUALITY),
        file,
        '--out',
        file,
      ],
      { stdio: 'ignore', timeout: 30000 },
    )
  }
  return files.length
}

/**
 * Deepens the relative links of the stage's documents by one folder, as docs/records/stages/<n>
 * is one level below docs/stages/<n>.
 * @param {string} dir the moved stage folder
 */
function deepenLinks(dir) {
  for (const f of readdirSync(dir).filter((f) => /\.(md|html)$/.test(f))) {
    const file = path.join(dir, f)
    const text = readFileSync(file, 'utf8')
    const moved = text.replace(/(\]\(<?|href=")\.\.\/\.\.\//g, '$1../../../')
    if (moved !== text) writeFileSync(file, moved)
  }
}

/** Runs the CLI. */
function main() {
  const arg = process.argv[2]
  if (!/^\d+$/.test(arg ?? ''))
    throw new Error('usage: close.mjs <stage number>')
  const from = path.join(repoRoot, 'docs/stages', arg)
  const to = path.join(repoRoot, 'docs/records/stages', arg)
  if (!existsSync(from))
    throw new Error(`no folder ${path.relative(repoRoot, from)}`)
  if (existsSync(to))
    throw new Error(`${path.relative(repoRoot, to)} already exists`)
  const retro = path.join(from, 'retro.md')
  const problems = checkRetro(
    existsSync(retro) ? readFileSync(retro, 'utf8') : null,
  )
  if (problems.length) throw new Error(problems.join('\n'))
  const stage = readStage(from)
  if (stage.phase !== 'done')
    console.warn(`warning: phase is ${stage.phase}, not done`)
  mkdirSync(path.dirname(to), { recursive: true })
  renameSync(from, to)
  deepenLinks(to)
  const shrunk = ['mock', 'impl'].reduce(
    (n, kind) => n + shrinkAll(path.join(to, 'shots', kind)),
    0,
  )
  const { html, warnings } = build(to)
  writeFileSync(path.join(to, 'index.html'), html)
  for (const w of warnings) console.warn(`warning: ${w}`)
  console.log(`moved to ${path.relative(repoRoot, to)}, shrank ${shrunk} shots`)
  console.log(
    'next: run task fix (deeper links shift the tables), add a line to docs/records/README.md and move "いま" in docs/schedule.md',
  )
}

main()
