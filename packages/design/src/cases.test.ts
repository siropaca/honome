/**
 * Runs this package's shared cases (packages/design/cases/<function>.json), the cases the
 * TypeScript, Swift and Kotlin implementations of a rule all pass (docs/tech/README.md
 * "共有の事例"). Every file in the folder is read, and a file whose function has no reader here fails
 * the test, so cases added for one language cannot go unrun in another. Each package runs its
 * own folder, as no package reads another (packages/domain/src/cases.test.ts runs domain's).
 */
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { test } from 'node:test'
import { scaledSpace } from './layout.ts'
import { noticeEmail } from './noticeEmail.ts'
import { restEnd, settledFrame, welcomeFrame } from './welcomeFilm.ts'

/** One case: what goes in and what must come out. */
interface SharedCase {
  readonly name: string
  readonly input: unknown
  readonly expected: unknown
}

/** One file of cases, all for one function. */
interface CaseFile {
  readonly function: string
  readonly cases: readonly SharedCase[]
}

/**
 * Reads a number from the input of a case.
 * @param input - The case's input.
 * @param key - The name of the number.
 * @returns The number.
 */
function numberOf(input: unknown, key: string): number {
  const value =
    typeof input === 'object' && input !== null
      ? (input as Record<string, unknown>)[key]
      : undefined
  if (typeof value !== 'number') throw new Error(`input.${key} is not a number`)
  return value
}

/** Reads the time inputs in milliseconds and evaluates the frame in seconds. */
function filmFrame(input: unknown): ReturnType<typeof welcomeFrame> {
  const { tMs, pauseMs, resumeFromMs } = input as {
    tMs: number
    pauseMs?: number
    resumeFromMs?: number
  }
  const resumedAt = resumeFromMs === undefined ? undefined : resumeFromMs / 1000
  const pin =
    resumedAt === undefined
      ? undefined
      : { until: restEnd(resumedAt), frame: settledFrame(resumedAt) }
  return welcomeFrame(
    tMs / 1000,
    pauseMs === undefined ? undefined : pauseMs / 1000,
    pin,
  )
}

/** How each function reads a case's input and answers it. */
const readers: Readonly<Record<string, (input: unknown) => unknown>> = {
  noticeEmail: (input) => {
    assert.equal(typeof input, 'string')
    return noticeEmail(input as string)
  },
  welcomeFrame: filmFrame,
  scaledSpace: (input) =>
    scaledSpace(
      numberOf(input, 'space'),
      numberOf(input, 'body') / numberOf(input, 'defaultBody'),
    ),
}

/**
 * Finds a key named `in` anywhere in a value: it is a reserved word in Kotlin, so cases never
 * use it.
 * @param value - Part of a case file.
 * @returns Whether the key is used.
 */
function usesIn(value: unknown): boolean {
  if (Array.isArray(value)) return value.some(usesIn)
  if (typeof value !== 'object' || value === null) return false
  return Object.entries(value).some(([k, v]) => k === 'in' || usesIn(v))
}

/**
 * Checks the shape of a case file.
 * @param path - Where the file is, for the messages.
 * @param data - The parsed file.
 * @returns The file as cases.
 */
function asCaseFile(path: string, data: unknown): CaseFile {
  const file = data as Partial<CaseFile>
  assert.equal(typeof file.function, 'string', `${path}: function`)
  assert.ok(Array.isArray(file.cases), `${path}: cases`)
  for (const c of file.cases ?? []) {
    assert.equal(typeof c.name, 'string', `${path}: name`)
    assert.ok('input' in c && 'expected' in c, `${path}: ${c.name}`)
  }
  assert.ok(!usesIn(data), `${path}: a key is named "in"`)
  return file as CaseFile
}

const casesDir = resolve(import.meta.dirname, '../cases')
const caseFiles = readdirSync(casesDir)
  .filter((n) => n.endsWith('.json'))
  .sort()
  .map((n) => join(casesDir, n))

test('there are shared cases to run', () => {
  assert.ok(caseFiles.length > 0)
})

for (const path of caseFiles) {
  const file = asCaseFile(path, JSON.parse(readFileSync(path, 'utf8')))
  const read = readers[file.function]
  test(`${file.function}: a reader runs its cases`, () => {
    assert.ok(read, `no reader for ${file.function} (${path})`)
    assert.ok(
      path.endsWith(`${file.function}.json`),
      `${path} is named after another function`,
    )
  })
  if (!read) continue
  const names = new Set<string>()
  for (const c of file.cases) {
    test(`${file.function}: ${c.name}`, () => {
      assert.ok(!names.has(c.name), 'two cases share a name')
      names.add(c.name)
      assert.deepEqual(read(c.input), c.expected)
    })
  }
}
