/**
 * Writes the iOS app's files from the shared libraries (packages/): colors, tokens, words, the
 * names under the icons, custom symbols, the logo, the layers of the app icons, the paper's grain
 * and the bundled fonts. packages/ hands out plain data; turning it into what Xcode reads happens here, on the
 * side of the app that uses it (docs/tech/ios.md "packages から Swift へ"). The written
 * files are committed, so building the app needs no Node. Runs on Node's own type stripping,
 * with no dependencies.
 *
 *   node apps/ios/Scripts/gen-ios.ts            Writes everything again (`task gen:ios`): first
 *                                               into a folder of its own, and only when all of
 *                                               it was written, in place of the generated
 *                                               folders. The custom symbols need a Mac with
 *                                               Xcode; without one the run fails and changes
 *                                               nothing.
 *   node apps/ios/Scripts/gen-ios.ts --check    Checks the generated files that git is about to
 *                                               commit (`task gen:ios:check`, for CI and the
 *                                               hook): writes the staged sources out to a folder
 *                                               of its own (git checkout-index), runs this tool
 *                                               there, and compares what it writes with the
 *                                               index. The custom symbols are checked by their
 *                                               input hash, the fonts by their declared hash.
 *                                               Writes nothing in the working tree,
 *                                               and reads none of its unstaged changes.
 *   node apps/ios/Scripts/gen-ios.ts --measure  Measures SF Symbols' `circle` again into
 *                                               symbol-weights.json (`task gen:ios:measure`).
 */
import { execFileSync, spawnSync } from 'node:child_process'
import {
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readlinkSync,
  realpathSync,
  rmSync,
  symlinkSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, relative, resolve, sep } from 'node:path'
import { writeAccountData } from './gen/account-data.ts'
import { writeAPI } from './gen/api.ts'
import { writeCameraGlyphs, writeIconNames } from './gen/camera-glyphs.ts'
import { writeColors } from './gen/colors.ts'
import { fontProblems, fontsFolder, writeFonts } from './gen/fonts.ts'
import { writeGrain } from './gen/grain.ts'
import {
  iconFillProblem,
  writeIconLayers,
  writeLockup,
  writeLogoSymbol,
  writeWordmark,
} from './gen/logo.ts'
import {
  appIcons,
  emptyFolder,
  generatedFolders,
  type Outputs,
  outputs,
  outputsUnder,
  ownedFolders,
  repoRoot,
  writeOut,
} from './gen/output.ts'
import { writeScenes } from './gen/scenes/writeScenes.ts'
import { writeAppNames, writeStrings } from './gen/strings.ts'
import {
  checkSymbols,
  customSymbols,
  measureWeights,
  symbolsSwift,
  writeSymbols,
} from './gen/symbols.ts'
import { writeTokens } from './gen/tokens.ts'
import { contentsJson } from './gen/xcode-json.ts'

/**
 * Writes everything that Node alone can write.
 * @param out - Where to write.
 */
function writePlain(out: Outputs): void {
  const assets = join(out.appGenerated, 'Assets.xcassets')
  writeOut(join(assets, 'Contents.json'), contentsJson())
  writeColors(assets)
  writeCameraGlyphs(assets)
  writeIconNames(out.appGenerated)
  writeWordmark(assets)
  writeLockup(assets)
  writeLogoSymbol(assets)
  writeGrain(assets)
  writeStrings(out.appGenerated)
  writeOut(
    join(out.appGenerated, 'WriteScenes.json'),
    JSON.stringify(writeScenes, null, 2) + '\n',
  )
  writeAppNames(out.configGenerated)
  writeOut(
    join(out.appGenerated, 'Symbols.swift'),
    symbolsSwift(customSymbols()),
  )
  writeTokens(out.packageGenerated)
  writeAPI(out.apiGenerated)
  writeAccountData(out)
  writeIconLayers(out.iconAssets.production, { band: false })
  writeIconLayers(out.iconAssets.development, { band: true })
}

/**
 * Checks the hand-made parts the generated files depend on: the fill of each app icon.
 * @returns What is wrong.
 */
function handMadeProblems(): string[] {
  return Object.values(appIcons).flatMap((icon) => iconFillProblem(icon) ?? [])
}

/**
 * Writes everything into a folder of its own, then puts each generated folder in place of the
 * repository's. A run that fails on the way (no Xcode for the symbols) leaves the repository's
 * folders as they were.
 */
function writeAll(): void {
  const stage = mkdtempSync(join(tmpdir(), 'honome-gen-'))
  try {
    const staged = outputsUnder(stage)
    writePlain(staged)
    writeFonts(staged.packageGenerated)
    writeSymbols(customSymbols(), staged.symbolsCatalog)
    const from = ownedFolders(staged)
    const to = ownedFolders(outputs)
    for (const [i, folder] of to.entries()) {
      rmSync(folder, { recursive: true, force: true })
      cpSync(from[i] as string, folder, { recursive: true })
    }
  } finally {
    rmSync(stage, { recursive: true, force: true })
  }
}

/**
 * Writes the plain files again where this copy of the tool stands, keeping the custom symbols
 * and the fonts, and reports what is wrong with the hand-made parts, the symbols and the fonts.
 * Run by `--check` in the staged copy of the repository, never in the working tree.
 * @returns The problems.
 */
function writeInPlace(): string[] {
  emptyFolder(outputs.appGenerated, [
    relative(outputs.appGenerated, outputs.symbolsCatalog),
  ])
  emptyFolder(outputs.packageGenerated, [fontsFolder])
  for (const folder of ownedFolders(outputs).slice(2)) emptyFolder(folder)
  writePlain(outputs)
  const problems = handMadeProblems()
  const symbols = checkSymbols(customSymbols())
  if (symbols) problems.push(symbols)
  problems.push(...fontProblems(outputs.packageGenerated))
  return problems
}

/**
 * Gives a copy of the repository the node_modules of the workspace's packages, so that the
 * copy's workspace packages resolve to the copy (pnpm links them by relative paths) and
 * everything else to the installed packages.
 * @param copy - The copy.
 */
function linkModules(copy: string): void {
  for (const group of ['apps', 'packages']) {
    for (const dir of readdirSync(join(repoRoot, group))) {
      const real = join(repoRoot, group, dir, 'node_modules')
      if (!existsSync(real) || !existsSync(join(copy, group, dir))) continue
      linkEntries(real, join(copy, group, dir, 'node_modules'))
    }
  }
}

/**
 * Links the entries of a node_modules folder into a copy of it (one level of scopes deep).
 * @param real - The repository's folder.
 * @param target - The copy's folder.
 */
function linkEntries(real: string, target: string): void {
  mkdirSync(target, { recursive: true })
  for (const name of readdirSync(real)) {
    const entry = join(real, name)
    const stat = lstatSync(entry)
    if (name.startsWith('@') && stat.isDirectory()) {
      linkEntries(entry, join(target, name))
      continue
    }
    const resolved = realpathSync(entry)
    const inside = relative(repoRoot, resolved)
    const workspace =
      stat.isSymbolicLink() &&
      !inside.startsWith('..') &&
      !inside.split(sep).includes('node_modules')
    symlinkSync(
      workspace
        ? resolve(dirname(join(target, name)), readlinkSync(entry))
        : resolved,
      join(target, name),
    )
  }
}

/**
 * Lists the files under folders, as paths from a root.
 * @param root - The root.
 * @param folders - The folders, from the root.
 * @returns The paths, with `/`.
 */
function filesUnder(root: string, folders: readonly string[]): string[] {
  const out: string[] = []
  const walk = (folder: string) => {
    if (!existsSync(join(root, folder))) return
    for (const name of readdirSync(join(root, folder))) {
      const path = `${folder}/${name}`
      if (lstatSync(join(root, path)).isDirectory()) walk(path)
      else out.push(path)
    }
  }
  for (const folder of folders) walk(folder)
  return out.sort()
}

/**
 * Compares the generated folders of a copy of the repository with the index.
 * @param copy - The copy.
 * @returns One line per file that differs: M (changed), A (not in the index), D (only in it).
 */
function differencesFromIndex(copy: string): string[] {
  const folders = generatedFolders.map((f) =>
    relative(repoRoot, f).split(sep).join('/'),
  )
  const indexed = new Map<string, string>()
  const listed = execFileSync(
    'git',
    ['ls-files', '-s', '-z', '--', ...folders],
    {
      cwd: repoRoot,
      encoding: 'utf8',
    },
  )
  for (const line of listed.split('\0').filter((l) => l !== '')) {
    const [meta, path] = line.split('\t')
    indexed.set(path as string, (meta as string).split(' ')[1] as string)
  }
  const made = filesUnder(copy, folders)
  const hashes = made.length
    ? execFileSync('git', ['hash-object', '--no-filters', '--stdin-paths'], {
        cwd: repoRoot,
        input: made.map((p) => join(copy, p)).join('\n'),
        encoding: 'utf8',
      })
        .trim()
        .split('\n')
    : []
  const lines: string[] = []
  for (const [i, path] of made.entries()) {
    const want = indexed.get(path)
    if (want === undefined) lines.push(`A ${path}`)
    else if (want !== hashes[i]) lines.push(`M ${path}`)
    indexed.delete(path)
  }
  for (const path of indexed.keys()) lines.push(`D ${path}`)
  return lines.sort((a, b) => a.slice(2).localeCompare(b.slice(2)))
}

/**
 * Checks the staged generated files against the staged sources, in a copy of the index.
 * @returns The problems.
 */
function checkStaged(): string[] {
  const copy = mkdtempSync(join(tmpdir(), 'honome-gen-check-'))
  try {
    execFileSync('git', ['checkout-index', '--all', `--prefix=${copy}/`], {
      cwd: repoRoot,
    })
    linkModules(copy)
    const run = spawnSync(
      process.execPath,
      [join(copy, 'apps/ios/Scripts/gen-ios.ts'), '--write-in-place'],
      { encoding: 'utf8' },
    )
    const problems = run.stdout
      .split('\n')
      .filter((l) => l.trim() !== '')
      .map((l) => l.replace(/^problem: /, ''))
    if (run.status !== 0 && problems.length === 0) {
      problems.push(`the staged generator failed:\n${run.stderr}`)
    }
    const differences = differencesFromIndex(copy)
    if (differences.length > 0) {
      problems.push(
        `the generated files differ from their sources (change packages/ and run \`task gen:ios\`, then stage the generated files too):\n${differences.join('\n')}`,
      )
    }
    return problems
  } finally {
    rmSync(copy, { recursive: true, force: true })
  }
}

/**
 * Runs the generator.
 * @param args - The command line arguments.
 * @returns The exit code.
 */
function main(args: readonly string[]): number {
  const mode = args[0] ?? '--write'
  if (mode === '--measure') {
    measureWeights()
    console.log('wrote apps/ios/Scripts/symbol-weights.json')
    return 0
  }
  if (mode === '--write') {
    writeAll()
    for (const p of handMadeProblems()) console.warn(`gen:ios: ${p}`)
    console.log(
      `wrote ${generatedFolders.map((f) => relative(repoRoot, f)).join(', ')}`,
    )
    return 0
  }
  if (mode === '--write-in-place') {
    const problems = writeInPlace()
    for (const p of problems) console.log(`problem: ${p}`)
    return problems.length === 0 ? 0 : 1
  }
  if (mode === '--check') {
    const problems = checkStaged()
    for (const p of problems) console.error(`gen:ios:check: ${p}`)
    if (problems.length === 0) console.log('gen:ios:check: up to date')
    return problems.length === 0 ? 0 : 1
  }
  console.error(`unknown option ${mode}`)
  return 2
}

process.exitCode = main(process.argv.slice(2))
