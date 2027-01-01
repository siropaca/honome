// Close a stage: move docs/stages/<stage> to docs/records/stages/<stage>, write its decisions as
// README.md, and delete the screenshots and the built page. stage.json stays: it lists the
// patterns by id, which shoot-ios.ts opens.
//
// Usage:
//   node .claude/skills/stage-flow/scripts/close.mjs <stage number>

import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { readStage, repoRoot } from './build.mjs'
import { checkRetro } from './retro.mjs'

/** What only the page of a stage needs: gone once the stage is closed (作り手の判断、2027-01-02). */
const materials = ['shots', 'index.html', 'tech.html']

/**
 * Writes the decisions of a stage as a short document, from what its page showed: the goal, when
 * each step was agreed, what was in and out of the scope, the questions with their answers, and
 * what the phone showed.
 * @param {any} stage the stage.json
 * @returns {string} Markdown
 */
export function digest(stage) {
  const steps = [
    ['scope', '範囲'],
    ['mock', 'デザイン'],
    ['tech', '技術'],
    ['impl', '実装'],
    ['device', '実機'],
  ]
  const lines = [
    `# 段 ${stage.stage}「${stage.title}」の記録`,
    '',
    stage.goal,
    '',
    `閉じた段の控え。絵と書き出したカルテは残さない。仕様は [\`spec.md\`](spec.md)、技術は [\`tech.md\`](tech.md)。公開した[段のカルテ](${stage.artifact})。`,
    '',
    '| 工程 | OK |',
    '| --- | --- |',
    ...steps.map(([key, name]) => `| ${name} | ${stage[key]?.ok || '–'} |`),
    '',
    '## やったこと',
    '',
    ...(stage.scope?.do ?? []).map((d) => `- ${d.text}`),
  ]
  const dont = stage.scope?.dont ?? []
  if (dont.length)
    lines.push(
      '',
      '## やらなかったこと',
      '',
      ...dont.map((d) => `- ${d.text}${d.stage ? ` (${d.stage})` : ''}`),
    )
  const asks = steps.flatMap(([key, name]) =>
    (stage[key]?.asks ?? []).map((ask) => ({ ...ask, name })),
  )
  if (asks.length) {
    lines.push('', '## 作り手が決めたこと')
    for (const ask of asks) {
      lines.push('', `**${ask.q}** (${ask.name})`, '')
      for (const o of ask.options ?? []) lines.push(`- ${o.key}. ${o.text}`)
      lines.push('', `答え: ${ask.answer || 'なし'}`)
    }
  }
  const issues = stage.device?.issues ?? []
  if (issues.length)
    lines.push(
      '',
      '## 実機で見つかったこと',
      '',
      ...issues.map((i) => `- ${i.text}${i.next ? ` → ${i.next}` : ''}`),
    )
  return `${lines.join('\n')}\n`
}

/**
 * Turns the folder of a closed stage into its record: the digest in, the materials out.
 * @param {string} dir the stage folder
 */
export function keepDocuments(dir) {
  writeFileSync(path.join(dir, 'README.md'), digest(readStage(dir)))
  for (const name of materials)
    rmSync(path.join(dir, name), { recursive: true, force: true })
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
  keepDocuments(to)
  console.log(`moved to ${path.relative(repoRoot, to)}`)
  console.log(
    'next: run task fix (deeper links shift the tables), add a line to docs/records/README.md and move "いま" in docs/schedule.md',
  )
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main()
