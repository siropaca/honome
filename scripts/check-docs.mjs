/**
 * Checks the links of the living documents: every relative link of a tracked Markdown file points
 * to a file that exists, and the section named after it (`[x](x.md#a)`, or 「…」 as in
 * "[`x.md`](x.md) の「見出し」") is a heading or a bold term of that file. Records
 * (docs/records) and templates are left as they were written; ADRs and the change notes
 * (docs/changes) may name sections that were since renamed, so only their files are checked.
 *
 *   node scripts/check-docs.mjs    (`task check`, CI)
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join, normalize } from 'node:path'
import { fileURLToPath } from 'node:url'

/**
 * The anchor GitHub gives a heading.
 * @param {string} heading - The text of a heading, without its `#`.
 * @returns {string} The anchor.
 */
export function anchor(heading) {
  return heading
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    .trim()
    .toLowerCase()
    .replace(/[^\p{L}\p{M}\p{N}\-_ ]/gu, '')
    .replaceAll(' ', '-')
}

/**
 * Finds the broken links of one document.
 * @param {string} file - Its path from the root.
 * @param {(path: string) => string | null} read - Reads a file, or returns null when there is
 *   none ('' for a folder or a file that is not Markdown).
 * @returns {string[]} What is broken, one line each.
 */
export function brokenLinks(file, read) {
  const source = (read(file) ?? '').replace(/```[\s\S]*?```/g, '')
  const filesOnly = /^docs\/(adr|changes)\//.test(file)
  const found = []
  const links = /\]\(<?([^)>\s]+)>?\)(?:\s*の「([^」]{2,60})」)?/g
  for (const [, url = '', section] of source.matchAll(links)) {
    if (/^[a-z]+:|[<…]/.test(url)) continue
    const [path = '', hash] = url.split('#')
    const target = path ? normalize(join(dirname(file), path)) : file
    const text = read(target)
    if (text === null) {
      found.push(`${file}: ${url} がない`)
      continue
    }
    if (filesOnly || !target.endsWith('.md')) continue
    const headings = [...text.matchAll(/^#+ (.*)$/gm)].map(([, h = '']) => h)
    if (hash && !headings.some((h) => anchor(h) === decodeURI(hash)))
      found.push(`${file}: ${url} の節がない`)
    const named = section?.replaceAll('`', '')
    if (
      named &&
      !headings.some((h) => h.replaceAll('`', '').includes(named)) &&
      !text.includes(`**${section}`)
    )
      found.push(`${file}: ${path} に「${section}」がない`)
  }
  return found
}

/** Checks every tracked document and exits with 1 when a link is broken. */
function main() {
  // What git holds or is about to, not what this Mac happens to have: an empty or ignored folder is not there
  // for anyone else.
  const tracked = execFileSync(
    'git',
    ['ls-files', '-z', '--cached', '--others', '--exclude-standard'],
    { encoding: 'utf8' },
  )
    .split('\0')
    .filter((f) => f && existsSync(f))
  const known = new Set(['.'])
  for (const f of tracked)
    for (let p = f; p !== '.'; p = dirname(p)) known.add(p)
  const files = tracked
    .filter((f) => f.endsWith('.md'))
    .filter((f) => !/^docs\/records\/|\/templates\//.test(f))
  const texts = new Map()
  const read = (path) => {
    if (!texts.has(path)) {
      const text = !known.has(path.replace(/\/$/, ''))
        ? null
        : path.endsWith('.md')
          ? readFileSync(path, 'utf8')
          : ''
      texts.set(path, text)
    }
    return texts.get(path)
  }
  const found = files.flatMap((f) => brokenLinks(f, read))
  for (const line of found) console.error(line)
  if (found.length > 0) process.exitCode = 1
  else console.log(`文書 ${files.length} 件のリンクはつながっている`)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main()
