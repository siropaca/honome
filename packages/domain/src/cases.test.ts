/**
 * Runs this package's shared cases (packages/domain/cases/<function>.json), the cases the
 * TypeScript, Swift and Kotlin implementations of a rule all pass (docs/tech/README.md
 * "共有の事例"). Every file in the folder is read, and a file whose function has no reader here fails
 * the test, so cases added for one language cannot go unrun in another. Each package runs its
 * own folder, as no package reads another (packages/design/src/cases.test.ts runs design's).
 */
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { test } from 'node:test'
import { adjacentRecordMeals } from './adjacentRecordMeals.ts'
import { effectiveConsent } from './consent.ts'
import {
  clockTime,
  compareRecordDayMeals,
  type DayKey,
  dayHeading,
  dayNote,
  dayOf,
  daysBetween,
  minuteOfDay,
  recordDayClock,
  shortDay,
} from './dates.ts'
import { diagnosticOwner } from './diagnosticOwner.ts'
import { feelingQuestion } from './feelingQuestion.ts'
import { inferPhotoOffsets } from './inferPhotoOffsets.ts'
import {
  displayedMemo,
  finalizeMemo,
  nextItemEditChangedAt,
  normalizeItemName,
  resolveItemEdits,
} from './itemEdits.ts'
import { launchDecision } from './launchDecision.ts'
import {
  type MealMemoEdit,
  mealMemoExcerpt,
  normalizeMealMemo,
  resolveMealMemo,
} from './mealMemos.ts'
import {
  type MealQuestionState,
  mergeMealQuestion,
} from './mergeMealQuestion.ts'
import {
  pairNameChoices,
  type RecordArrangementInput,
  resolveRecordArrangements,
} from './recordArrangements.ts'
import {
  assignPickedPhotos,
  countsAsLatestFromClockSource,
  firstRecordedItem,
  isRecordable,
  latestMealItem,
  type MealItem,
  mealCandidate,
  offeredShops,
  orderPickedMealItems,
  type PickedMealConstraints,
  type PickedPhotoTimeInput,
  pickedPhotoTimes,
  type RecordedItemOrder,
  type RecordPosition,
  shopName,
  showsUnsent,
  unsentItems,
  winningPlace,
} from './recordRules.ts'
import { signInOutcome } from './signInOutcome.ts'
import { addedItemIdTimestamp, uuidV7 } from './uuidV7.ts'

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

/** Each subset is the prefix of some receipt order. */
function checkNameArrival(input: RecordArrangementInput): void {
  const count =
    input.saves.length +
    input.photos.length +
    input.arrangements.length +
    input.edits.length +
    input.removals.length
  for (let mask = 0; mask < 2 ** count; mask++) {
    let index = 0
    /** Keeps the events already received for this snapshot. */
    function received<T>(events: readonly T[]): T[] {
      return events.filter(() => (mask & (1 << index++)) !== 0)
    }
    const snapshot = {
      saves: received(input.saves),
      photos: received(input.photos),
      arrangements: received(input.arrangements),
      edits: received(input.edits),
      removals: received(input.removals),
    }
    for (const dish of resolveRecordArrangements(snapshot).dishes) {
      if (dish.members.every((member) => member.method === 'written')) {
        assert.ok(
          isRecordable({ photoCount: dish.photos.length, name: dish.name }),
          `Unnamed written dish ${dish.itemId} after receiving event subset ${mask}`,
        )
      }
    }
  }
}

/** Verifies that neither photo order nor record order affects the inferred clocks. */
function readPhotoOffsets(
  input: unknown,
): ReturnType<typeof inferPhotoOffsets> {
  const value = input as Parameters<typeof inferPhotoOffsets>[0]
  const result = inferPhotoOffsets(value)
  const photos = [...value.photos].reverse()
  const records = [...value.records].reverse()
  assert.deepEqual(inferPhotoOffsets({ ...value, photos }), result)
  assert.deepEqual(inferPhotoOffsets({ ...value, records }), result)
  return result
}

type MealCaseItem = Omit<
  MealItem,
  'savedAtMs' | 'originalSha256' | 'countsAsLatest'
> & {
  savedAtMs?: number
  originalSha256?: string | null
  countsAsLatest?: boolean
  clockSource?: string
}

/** Supplies the inputs absent from the original version of the camera cases. */
function mealCaseItem(item: MealCaseItem): MealItem {
  const { clockSource, ...fields } = item
  return {
    ...fields,
    savedAtMs: item.savedAtMs ?? item.atMs,
    originalSha256: item.originalSha256 ?? null,
    countsAsLatest:
      item.countsAsLatest ?? countsAsLatestFromClockSource(clockSource),
  }
}

/** Runs the camera rule on both versions of the shared inputs. */
function readMealCandidate(input: unknown): string | null {
  const { items, ...value } = input as Omit<
    Parameters<typeof mealCandidate>[0],
    'items'
  > & {
    items: readonly MealCaseItem[]
  }
  const projected = items.map(mealCaseItem)
  const result = mealCandidate({ ...value, items: projected })
  assert.equal(mealCandidate({ ...value, items: projected.reverse() }), result)
  return result
}

type PickedCasePhoto = {
  readonly id: string
  readonly originalSha256: string
  readonly position: RecordPosition | null
  readonly clock: PickedPhotoTimeInput['photo']
  readonly isInJapan?: boolean
  readonly selectedTimeZone?: string
}

/** Enumerates all permutations of each small shared selection. */
function* permutations<T>(values: readonly T[]): Generator<T[]> {
  if (values.length === 0) {
    yield []
    return
  }
  for (const [index, value] of values.entries()) {
    const rest = [...values.slice(0, index), ...values.slice(index + 1)]
    for (const suffix of permutations(rest)) yield [value, ...suffix]
  }
}

/** Runs the assignment with real clock preparation, in every photo order. */
function readAssignPickedPhotos(
  input: unknown,
): ReturnType<typeof assignPickedPhotos> {
  const { items, photos, fixed, now, opened } = input as {
    readonly items: readonly MealCaseItem[]
    readonly photos: readonly PickedCasePhoto[]
    readonly fixed?: PickedMealConstraints
    readonly now: PickedPhotoTimeInput['opened']
    readonly opened?: PickedPhotoTimeInput['opened']
  }
  const records = items.map(mealCaseItem)

  /** Uses the same clock preparation as the picker before the assignment. */
  function assign(
    selection: readonly PickedCasePhoto[],
    records: readonly MealItem[],
  ) {
    const estimates = inferPhotoOffsets({
      photos: selection.map((photo) => ({
        id: photo.id,
        wallTime: photo.clock.wallTime,
        offsetMinutes: photo.clock.offsetMinutes,
        isInJapan: photo.isInJapan ?? false,
        selectedTimeZone: photo.selectedTimeZone ?? 'Etc/UTC',
      })),
      records,
      nowMs: now.atMs,
    })
    return assignPickedPhotos(
      records,
      selection.map((photo) => {
        const times = pickedPhotoTimes({
          photo: photo.clock,
          opened: opened ?? now,
          nowMs: now.atMs,
          currentOffsetMinutes: now.offsetMinutes,
          inferredOffsetMinutes: estimates[photo.id]?.offsetMinutes ?? null,
        })
        return {
          id: photo.id,
          originalSha256: photo.originalSha256,
          capture: {
            ...times.item,
            atMs: times.comparisonAtMs,
            position: photo.position,
          },
        }
      }),
      fixed ?? {},
    )
  }

  const result = assign(photos, records)
  const reversed = [...records].reverse()
  for (const selection of permutations(photos)) {
    assert.deepEqual(assign(selection, records), result)
    assert.deepEqual(assign(selection, reversed), result)
  }
  return result
}

/** Checks display order and verifies that issuing IDs in that order preserves it. */
function readOrderPickedMealItems(input: unknown): string[] {
  const { existing, added, nowMs } = input as {
    readonly existing: Parameters<typeof orderPickedMealItems>[0]
    readonly added: Parameters<typeof orderPickedMealItems>[1]
    readonly nowMs: number
  }
  const ordered = orderPickedMealItems(existing, added)
  const byId = new Map(added.map((item) => [item.id, item]))
  const generated = existing.map(({ id, atMs }) => ({
    itemId: id,
    atMs,
    label: id,
  }))
  for (const label of ordered) {
    const item = byId.get(label)
    if (!item) continue
    const timestamp = addedItemIdTimestamp({
      nowMs,
      atMs: item.atMs,
      items: generated,
    })
    const bytes = new Uint8Array(10)
    bytes[9] = generated.length
    generated.push({ itemId: uuidV7(timestamp, bytes), atMs: item.atMs, label })
  }
  assert.deepEqual(
    ordered,
    orderPickedMealItems(
      generated.map(({ itemId: id, atMs }) => ({ id, atMs })),
      [],
    ).map((id) => generated.find((item) => item.itemId === id)?.label),
  )
  return ordered
}

/** Checks the latest anchor and its effect on both the camera and the band. */
function readLatestMealItem(input: unknown) {
  const value = input as Parameters<typeof mealCandidate>[0]
  const { items, capture } = value
  const itemId = latestMealItem(items)?.id ?? null
  assert.equal(latestMealItem([...items].reverse())?.id ?? null, itemId)
  return {
    itemId,
    bandMealId: mealCandidate({ items, capture, band: true }),
    cameraMealId: mealCandidate({ items, capture }),
  }
}

/** Checks stable creation order when operation arrival order changes. */
function readFirstRecordedItem(input: unknown): string | null {
  const items = input as readonly RecordedItemOrder[]
  const result = firstRecordedItem(items)?.id ?? null
  assert.equal(firstRecordedItem([...items].reverse())?.id ?? null, result)
  return result
}

/** How each function reads a case's input and answers it. */
const readers: Readonly<Record<string, (input: unknown) => unknown>> = {
  assignPickedPhotos: readAssignPickedPhotos,
  pickedPhotoTimes: (input) => pickedPhotoTimes(input as PickedPhotoTimeInput),
  orderPickedMealItems: readOrderPickedMealItems,
  inferPhotoOffsets: readPhotoOffsets,
  adjacentRecordMeals: (input) => {
    const value = input as Parameters<typeof adjacentRecordMeals>[0]
    const result = adjacentRecordMeals(value)
    assert.deepEqual(
      adjacentRecordMeals({ ...value, meals: [...value.meals].reverse() }),
      result,
    )
    return result
  },
  pairNameChoices: (input) =>
    pairNameChoices(input as Parameters<typeof pairNameChoices>[0]),
  resolveRecordArrangements: (input) => {
    const value = input as RecordArrangementInput & {
      readonly face?: string | null
      readonly checkNameArrival?: boolean
    }
    const result = resolveRecordArrangements(value)
    if (value.face !== undefined) {
      assert.equal(result.dishes[0]?.photos[0]?.photoId ?? null, value.face)
    }
    if (value.checkNameArrival) checkNameArrival(value)
    const reversed = {
      saves: [...value.saves].reverse(),
      photos: [...value.photos].reverse(),
      arrangements: [...value.arrangements].reverse(),
      edits: [...value.edits].reverse(),
      removals: [...value.removals].reverse(),
      mealMemos: [...(value.mealMemos ?? [])].reverse(),
      places: [...(value.places ?? [])].reverse(),
    }
    assert.deepEqual(resolveRecordArrangements(reversed), result)
    // Replay the same operations after lost receipts.
    assert.deepEqual(
      resolveRecordArrangements({
        ...reversed,
        arrangements: [...reversed.arrangements, ...value.arrangements],
        edits: [...reversed.edits, ...value.edits],
        removals: [...reversed.removals, ...value.removals],
        mealMemos: [...reversed.mealMemos, ...(value.mealMemos ?? [])],
        places: [...reversed.places, ...(value.places ?? [])],
      }),
      result,
    )
    // These fixtures leave enough space between distinct stamps to skew the two clocks
    // independently while keeping their logical order and the intentional ties.
    assert.deepEqual(
      resolveRecordArrangements({
        ...value,
        arrangements: value.arrangements.map(skewClock),
        edits: value.edits.map(skewClock),
        mealMemos: value.mealMemos?.map(skewClock),
      }),
      result,
    )
    return result
  },
  displayedMemo: (input) =>
    displayedMemo((input as { text: string | null }).text),
  finalizeMemo: (input) => {
    const { text, previous, repeat, prefix, suffix } = input as {
      text: string
      previous: string | null
      repeat?: number
      prefix?: string
      suffix?: string
    }
    const result = finalizeMemo(
      (prefix ?? '') + text.repeat(repeat ?? 1) + (suffix ?? ''),
      previous,
    )
    return repeat !== undefined && result.kind === 'changed'
      ? {
          kind: result.kind,
          bytes: new TextEncoder().encode(result.value ?? '').length,
        }
      : result
  },
  mealMemos: (input) => {
    const value = input as { text: string } | { edits: MealMemoEdit[] }
    if ('edits' in value) return resolveMealMemo(value.edits)?.op ?? null
    const normalized = normalizeMealMemo(value.text)
    return { value: normalized, excerpt: mealMemoExcerpt(normalized) }
  },
  normalizeItemName: (input) => {
    const { text, unnamedLabel } = input as {
      text: string
      unnamedLabel: string
    }
    return normalizeItemName(text, unnamedLabel)
  },
  resolveItemEdits: (input) =>
    resolveItemEdits(input as Parameters<typeof resolveItemEdits>[0]),
  feelingQuestion: (input) =>
    feelingQuestion(input as Parameters<typeof feelingQuestion>[0]),
  mergeMealQuestion: (input) => {
    const { left, right } = input as {
      left: MealQuestionState | null
      right: MealQuestionState | null
    }
    const merged = mergeMealQuestion(left, right)
    assert.deepEqual(mergeMealQuestion(right, left), merged)
    return merged
  },
  nextItemEditChangedAt: (input) => {
    const { nowMs, observedChangedAt } = input as {
      nowMs: number
      observedChangedAt: readonly (number | null)[]
    }
    return nextItemEditChangedAt(nowMs, observedChangedAt)
  },
  showsUnsent: (input) => {
    const value = input as {
      firstPendingAtMs: number | null
      nowMs: number
      online: boolean
    }
    return showsUnsent(value.firstPendingAtMs, value.nowMs, value.online)
  },
  offeredShops: (input) =>
    offeredShops(input as Parameters<typeof offeredShops>[0]),
  dayOf: (input) => {
    const value = input as { atMs: number; offsetMinutes: number | null }
    return dayOf(new Date(value.atMs), value.offsetMinutes)
  },
  recordDayClock: (input) => {
    const value = input as {
      atMs: number | null
      offsetMinutes: number | null
      wallTime?: string
    }
    return recordDayClock(value.atMs, value.offsetMinutes, value.wallTime)
  },
  recordDayMealOrder: (input) => {
    const values = input as {
      id: string
      atMs: number
      offsetMinutes: number | null
      isCurrent: boolean
    }[]
    return values
      .map((value) => ({
        ...value,
        clock: recordDayClock(value.atMs, value.offsetMinutes),
      }))
      .sort(compareRecordDayMeals)
      .map((value) => value.id)
  },
  isRecordable: (input) =>
    isRecordable(input as Parameters<typeof isRecordable>[0]),
  addedItemIdTimestamp: (input) =>
    addedItemIdTimestamp(input as Parameters<typeof addedItemIdTimestamp>[0]),
  firstRecordedItem: readFirstRecordedItem,
  latestMealItem: readLatestMealItem,
  mealCandidate: readMealCandidate,
  mealCandidateRule4: readMealCandidate,
  winningPlace: (input) =>
    winningPlace(input as Parameters<typeof winningPlace>[0]),
  unsentItems: (input) =>
    unsentItems(input as Parameters<typeof unsentItems>[0]),
  shopName: (input) => shopName(input as string),
  effectiveConsent: (input) => {
    const { purpose, events } = input as {
      purpose: Parameters<typeof effectiveConsent>[0]
      events: Parameters<typeof effectiveConsent>[1]
    }
    return effectiveConsent(purpose, events)
  },
  diagnosticOwner: (input) => {
    const { periods, occurrence } = input as {
      periods: Parameters<typeof diagnosticOwner>[0]
      occurrence: Parameters<typeof diagnosticOwner>[1]
    }
    return diagnosticOwner(periods, occurrence)
  },
  launchDecision: (input) =>
    launchDecision(input as Parameters<typeof launchDecision>[0]),
  signInOutcome: (input) => {
    const { stage, event } = input as {
      stage: Parameters<typeof signInOutcome>[0]
      event: Parameters<typeof signInOutcome>[1]
    }
    return signInOutcome(stage, event)
  },
  uuidV7: (input) => {
    const { timestampMs, randomBytes } = input as {
      timestampMs: number
      randomBytes: number[]
    }
    return uuidV7(timestampMs, randomBytes)
  },
  dayHeading: (input) => {
    const { day, today } = input as { day: DayKey; today: DayKey }
    return dayHeading(day, today)
  },
  shortDay: (input) => {
    const { day, today } = input as { day: DayKey; today: DayKey }
    return shortDay(day, today)
  },
  daysBetween: (input) => {
    const { day, today } = input as { day: DayKey; today: DayKey }
    return daysBetween(day, today)
  },
  clockTime: (input) => {
    const { hour, minute } = input as { hour: number; minute: number }
    return clockTime(new Date(2027, 0, 2, hour, minute))
  },
  dayNote: (input) => {
    const { day, today } = input as { day: DayKey; today: DayKey }
    return dayNote(day, today)
  },
  minuteOfDay: (input) =>
    minuteOfDay(numberOf(input, 'hour'), numberOf(input, 'minute')),
}

/** Skews distinct fixture clocks while preserving their order. */
function skewClock<T extends { readonly changedAt: number }>(record: T): T {
  const offset = record.changedAt % 200 === 0 ? 4 : -4
  return { ...record, changedAt: record.changedAt + offset }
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
  .filter((name) => name.endsWith('.json'))
  .sort()
  .map((name) => join(casesDir, name))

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
