import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { mockVersion } from '@honome/fixtures'
import {
  readStage,
  stageDir,
} from '../../../../.claude/skills/stage-flow/scripts/build.mjs'
import { adjacentRecordMeals } from '../../../../packages/domain/src/adjacentRecordMeals.ts'
import { dayStartHour } from '../../../../packages/domain/src/dates.ts'
import { mealMemoExcerpt } from '../../../../packages/domain/src/mealMemos.ts'
import { pairNameChoices } from '../../../../packages/domain/src/recordArrangements.ts'
import { iosRoot, writeOut } from './output.ts'
import { openArrangement, partsOf, placesToChoose } from './scenes/arrange.ts'
import { arrangeScenes } from './scenes/arrangeScenes.ts'
import { dayWords, groupDays, receivedPhotos } from './scenes/dayGroups.ts'
import { type DaysStart, daysScenes, exampleMeals } from './scenes/dayScenes.ts'
import { dishEditScenes } from './scenes/dishEditScenes.ts'
import {
  pickDaysScenes,
  pickLibraries,
  pickScenes,
} from './scenes/pickScenes.ts'
import { mealPlaceName, mealTime } from './scenes/placeWords.ts'
import {
  type Dish,
  type DishImage,
  type Meal,
  mealKey,
  type Records,
} from './scenes/records.ts'
import { removalScenes } from './scenes/removeScenes.ts'
import { slipScenes, slipSettingsScenes } from './scenes/slipScenes.ts'
import type { SyncState } from './scenes/sync.ts'
import { syncScenes, syncSettingsScenes } from './scenes/syncScenes.ts'
import { writeDayScenes } from './scenes/writeDayScenes.ts'

/** Serializes the declared image independently of the photo's delivery state. */
function dishPhoto(dish: DishImage, aspectRatio: number, state = 'ready') {
  return dish.written
    ? { state: 'none' as const }
    : { id: dish.photo.key, state, aspectRatio }
}

/** Returns the original dishes only for a grouped fixture. */
function groupedParts(dish: Dish) {
  const parts = partsOf(dish)
  return parts.length > 1 ? parts : undefined
}

/** Serializes a meal and the photo state of each dish it contains. */
function mealRow(
  meal: Meal,
  received?: ReadonlySet<string>,
  sync?: SyncState,
  stageFive = false,
) {
  return {
    id: mealKey(meal),
    place: mealPlaceName(meal),
    placeKind: meal.place.type,
    current: meal.now,
    time: mealTime(meal),
    memo: meal.memo,
    area:
      meal.dishes.every((dish) => dish.written) && meal.place.type === 'shop'
        ? undefined
        : meal.area,
    asks: meal.asks,
    memoExcerpt: mealMemoExcerpt(meal.memo ?? null) ?? undefined,
    dishes: [...meal.dishes].reverse().map((dish) => {
      const wait = sync?.photos?.get(dish.id)
      return {
        id: dish.id,
        time: dish.time,
        name: dish.name,
        memo: dish.memo,
        feeling: dish.declined ? 'declined' : dish.feeling,
        unsent: dish.sync === 'waiting' || undefined,
        inRoll: stageFive ? dish.inRoll : undefined,
        memberCount: groupedParts(dish)?.length,
        hasWrittenWithoutPhoto:
          groupedParts(dish)?.some((part) => part.written) || undefined,
        photo: dishPhoto(
          dish,
          dish.aspectRatio ?? 3 / 4,
          wait === 'loading' || (!wait && received && !received.has(dish.id))
            ? 'waiting'
            : (wait ?? 'ready'),
        ),
      }
    }),
  }
}

/** Builds the list, synchronization state and starting controls for a fixture. */
function scene(
  records: Partial<Records>,
  start?: DaysStart,
  thumbOverPhoto = false,
  stageFive = false,
  sync?: SyncState,
) {
  const meals = records.meal
    ? [records.meal, ...(records.past ?? [])]
    : (records.past ?? [])
  const groups = groupDays(meals)
  const received = receivedPhotos(groups, records.photosReceived)
  const selected = records.mealSelection
  return {
    state: records.restoring ? 'loading' : groups.length ? 'records' : 'empty',
    days: groups.map(({ day, key, meals }) => ({
      id: key,
      title: dayWords(day),
      meals: meals.map((meal) => mealRow(meal, received, sync, stageFive)),
    })),
    photoDelay: sync?.photoDelay,
    sync: sync && {
      total: sync.total,
      progress: sync.progress,
      expired: sync.expired,
      removed: sync.removed,
      elsewhere: sync.elsewhere,
      incompatible: sync.incompatible,
      listDelay: sync.listDelay,
      unsavedLost: sync.unsavedLost,
      asksElsewhere: sync.asksElsewhere,
      canChangePhone:
        sync.progress?.kind === 'done' &&
        !sync.elsewhere &&
        !sync.incompatible &&
        !sync.expired,
    },
    start: {
      dayID: start?.dayKey,
      thumb: start?.monthThumb,
      thumbOverPhoto: thumbOverPhoto || undefined,
      trayEnd: start?.trayEnd,
      mealID: selected?.mealId,
      dishID: selected?.dishId,
      pinned: selected?.pinned,
      sheet: records.open === 'meal',
      viewer: start?.viewer,
      memo: start?.memo,
      editing: records.editing,
      field: records.cardStart?.writing,
      cardScrollEnd: records.cardStart?.scrolled,
      menu: records.dishMenu,
      feeling: records.feelingOpen,
      removalEnabled: stageFive || undefined,
      mealRemoval: stageFive ? records.mealRemoval : undefined,
      removing: stageFive ? records.removing : undefined,
      removedMeal: stageFive && records.said === 'removed' ? true : undefined,
    },
  }
}

const removals = [
  'detail-menu',
  'remove-meal',
  'remove-meal-one',
  'remove-meal-many',
  'remove-meal-not-in-roll',
  'remove-meal-some-in-roll',
  'remove-meal-no-place',
  'removed-meal',
  'removed-all',
  'dish-remove-menu',
  'dish-remove-ask',
  'dish-remove-last',
  'earlier-remove-menu',
  'earlier-remove-ask',
] as const
const photos = [
  'photos-away',
  'photos-offline',
  'detail-elsewhere',
  'detail-lost',
  'detail-lost-unnamed',
  'detail-offline',
] as const

type FixtureShot = { id: string; path: string; caption: string }

/** Chooses the surface the editing pattern opens on. */
function fixtureSurface(records: Partial<Records>, start?: DaysStart) {
  if (records.arranging) return 'arrange'
  if (records.open === 'mealPlace' || records.mealRemoval?.layer === 'place')
    return 'placePicker'
  if (records.mealRemoval?.layer === 'menu') return 'mealMenu'
  if (records.removing) return 'dishRemoval'
  if (records.dishMenu) return 'dishMenu'
  if (records.editing) return 'dishCard'
  if (start?.memo) return 'memoCard'
  if (start?.viewer) return 'photoViewer'
  if (records.open === 'meal') return 'sheet'
  return records.mealSelection ? 'review' : 'list'
}

/** Serializes the choices and adjacent meals available in an arrangement. */
function fixtureArrangement(
  records: Partial<Records>,
  start = records.arranging,
  recorded: ReadonlySet<string> = new Set(),
) {
  if (!start) return undefined
  const arrangement = openArrangement(
    { meal: records.meal ?? null, past: records.past ?? [] },
    start.mealId,
  )
  if (!arrangement) throw new Error(`Missing arrangement meal ${start.mealId}`)
  const offsetMinutes = 9 * 60
  const { y, m, d } = arrangement.date
  /** Converts a fixture clock time to an instant using the record day's cutoff. */
  const atMs = (time: string) => {
    const [hour = 0, minute = 0] = time.split(':').map(Number)
    const date = d + (hour < dayStartHour ? 1 : 0)
    return Date.UTC(y, m - 1, date, hour, minute) - offsetMinutes * 60_000
  }
  const { previous, next } = adjacentRecordMeals({
    mealId: start.mealId,
    complete: true,
    meals: arrangement.meals.map((meal) => ({
      mealId: mealKey(meal),
      atMs: atMs(mealTime(meal)),
      offsetMinutes,
    })),
  })
  /** Builds the adjacent-meal entry and indicates whether it needs a place choice. */
  const neighbor = (id: string | null) => {
    const meal = arrangement.meals.find((meal) => mealKey(meal) === id)
    return meal
      ? {
          id: mealKey(meal),
          // A meal recorded before keeps its place.
          asksForPlace:
            !recorded.has(mealKey(meal)) &&
            placesToChoose(arrangement, meal).length > 0,
          recorded: recorded.has(mealKey(meal)) || undefined,
        }
      : undefined
  }
  const dishes = arrangement.opened.dishes
  const { choices } = pairNameChoices(
    dishes.map((dish) => ({
      itemId: dish.id,
      atMs: atMs(dish.time),
      name: dish.name ?? null,
      nameOp: null,
    })),
  )
  return {
    ...start,
    before: neighbor(previous),
    after: neighbor(next),
    names: choices.map(({ name }) => ({
      name,
      dishes: dishes
        .filter((dish) => dish.name === name)
        .map((dish) => dish.id),
    })),
    parts: Object.fromEntries(
      dishes.flatMap((dish) => {
        const parts = groupedParts(dish)
        return parts
          ? [
              [
                dish.id,
                parts.map((part) => ({
                  id: part.id,
                  name: part.name,
                  photo: dishPhoto(part, 1),
                })),
              ],
            ]
          : []
      }),
    ),
  }
}

/** Builds a stage 6 fixture, including the state of its editing surface. */
function daysFixture(
  records: Partial<Records>,
  start?: DaysStart,
  sync?: SyncState,
  writeResult?: FixturePattern['writeResult'],
  addedCount?: number,
  addedMeals?: number,
) {
  const meals = [
    ...(records.meal ? [records.meal] : []),
    ...(records.past ?? []),
  ]
  const dishes = meals.flatMap((meal) => meal.dishes)
  const bandMealID = records.meal ? mealKey(records.meal) : undefined
  const sheetPlace = records.open === 'mealPlace'
  const placeMealID = sheetPlace
    ? bandMealID
    : records.mealRemoval?.layer === 'place'
      ? records.mealRemoval.mealId
      : undefined
  const surface = fixtureSurface(records, start)
  const entryIDs = new Set([
    records.mealSelection?.mealId,
    records.mealRemoval?.mealId,
    bandMealID,
  ])
  const arrangementEntries = Object.fromEntries(
    [...entryIDs].flatMap((mealId) =>
      mealId && meals.some((meal) => mealKey(meal) === mealId)
        ? [[mealId, fixtureArrangement(records, { mealId })]]
        : [],
    ),
  )

  return {
    surface,
    content: scene(
      {
        ...records,
        mealRemoval: placeMealID ? undefined : records.mealRemoval,
      },
      start,
      false,
      true,
      sync,
    ),
    bandMealID,
    writeResult,
    addedCount,
    addedMeals,
    arranging: fixtureArrangement(records),
    arrangementEntries,
    placePicker: placeMealID
      ? {
          mealID: placeMealID,
          fromSheet: sheetPlace,
          shops: records.shops ?? [],
          area: records.area,
        }
      : undefined,
    cardStart: records.cardStart && {
      ...records.cardStart,
      picked: records.cardStart.picked?.key,
    },
    outcome:
      typeof records.said === 'object'
        ? (records.said ?? undefined)
        : undefined,
    photoIndex: start?.photoShown,
    morePhotos: Object.fromEntries(
      dishes.flatMap((dish) =>
        dish.morePhotos?.length
          ? [
              [
                dish.id,
                dish.morePhotos.map((photo, index) => ({
                  id: photo.key,
                  time: dish.moreTimes?.[index] ?? dish.time,
                })),
              ] as const,
            ]
          : [],
      ),
    ),
  }
}

type FixturePattern = {
  records: Partial<Records>
  start?: DaysStart
  sync?: SyncState
  writeResult?: 'added' | 'kept'
}

/** Builds editable days fixtures for the supported patterns of a stage. */
function stagedDaysFixtures(
  stage: 6 | 7,
  patterns: Record<string, FixturePattern>,
) {
  const manifest = readStage(stageDir(String(stage))) as {
    mock: { groups: { hidden?: boolean; shots: FixtureShot[] }[] }
  }
  const scenes: Record<string, ReturnType<typeof daysFixture>> = {}
  const groups = manifest.mock.groups.map(({ hidden, shots }) => ({
    hidden: hidden ?? false,
    shots: shots
      .filter(({ path }) => !path.startsWith('/write/'))
      .map(({ id, path, caption }) => ({ id, path, caption })),
  }))
  for (const { shots } of groups) {
    for (const { id, path } of shots) {
      const route = new URL(path, 'https://example.test').pathname
      if (Object.hasOwn(scenes, route)) continue
      const pattern = patterns[route]
      if (!pattern)
        throw new Error(`No stage ${stage} days scene for ${id}: ${path}`)
      scenes[route] = daysFixture(
        pattern.records,
        pattern.start,
        pattern.sync,
        pattern.writeResult,
      )
    }
  }
  return { groups, scenes }
}

/** Builds stage 6 fixtures for every route in its manifest. */
export function stageSixDaysFixtures() {
  return stagedDaysFixtures(
    6,
    Object.fromEntries(
      Object.entries({ ...arrangeScenes, ...dishEditScenes }).map(
        ([name, pattern]) => [`/days/${name}`, pattern],
      ),
    ),
  )
}

/** Builds stage 7 fixtures for viewing, arranging, editing and removing existing dishes. */
export function stageSevenDaysFixtures() {
  return stagedDaysFixtures(
    7,
    Object.fromEntries([
      ...Object.entries({ ...slipScenes, ...writeDayScenes }).map(
        ([name, pattern]) => [`/days/${name}`, pattern] as const,
      ),
      ...Object.entries(slipSettingsScenes).map(
        ([name, pattern]) => [`/settings/${name}`, pattern] as const,
      ),
    ]),
  )
}

/**
 * Builds stage 8 fixtures: 日々 around the choice of photos, the page of the photos chosen, and the
 * photos chosen in the stand-in for iOS's picker. Named here, not read from the stage's manifest,
 * which is committed only once the stage's design is agreed.
 */
export function stageEightFixtures() {
  return {
    scenes: Object.fromEntries(
      Object.entries(pickDaysScenes).map(
        ([
          name,
          { records, start, sync, writeResult, addedCount, addedMeals },
        ]) => [
          `/days/${name}`,
          daysFixture(
            records,
            start,
            sync,
            writeResult,
            addedCount,
            addedMeals,
          ),
        ],
      ),
    ),
    picks: Object.fromEntries(
      Object.entries(pickScenes).map(
        ([name, { meals, beside = [], ...pick }]) => {
          const past = [...meals, ...beside]
          const records = { past, arranging: pick.arranging }
          const recorded = new Set(beside.map(mealKey))
          return [
            name,
            {
              ...pick,
              content: scene({ past }),
              recordedBeside: beside.length ? [...recorded] : undefined,
              arranging: fixtureArrangement(records, pick.arranging, recorded),
              arrangements: Object.fromEntries(
                meals.map((meal) => [
                  mealKey(meal),
                  fixtureArrangement(
                    records,
                    { mealId: mealKey(meal) },
                    recorded,
                  ),
                ]),
              ),
            },
          ]
        },
      ),
    ),
    libraries: Object.fromEntries(
      Object.entries(pickLibraries).map(
        ([name, { chosen, beside, among, ...over }]) => [
          name,
          {
            ...over,
            chosen: chosen.map(({ key }) => key),
            beside: beside?.map(({ key }) => key),
            among: among?.map(({ key }) => key),
          },
        ],
      ),
    ),
  }
}

/** Serializes the days, removal and sync fixtures for the iOS app. */
export function daysScenesJSON(): string {
  const scenes = Object.fromEntries(
    Object.entries(daysScenes).map(([name, value]) => {
      const pattern: { records: Partial<Records>; start?: DaysStart } = value
      return [
        name,
        scene(pattern.records, pattern.start, name === 'month-on-photo'),
      ]
    }),
  )
  for (const key of removals) {
    scenes[key] = scene(removalScenes[key].records, undefined, false, true)
  }
  for (const key of photos) {
    const fixture = syncScenes[key]
    scenes[key] = scene(fixture.records, undefined, false, true, fixture.sync)
  }
  const daysSyncKeys = [
    'sync-later',
    'sync-stuck',
    'sync-stuck-long-place',
    'sync-stuck-asks',
    'sync-expired',
    'sync-expired-none',
    'sync-expired-late',
    'sync-elsewhere',
    'sync-update',
    'list-offline',
    'list-down',
    'unsaved-lost',
  ] as const
  for (const key of daysSyncKeys) {
    const fixture = syncScenes[key]
    scenes[key] = scene(fixture.records, undefined, false, false, fixture.sync)
  }
  const settings = Object.fromEntries(
    Object.entries(syncSettingsScenes).map(([key, fixture]) => [
      key,
      scene(fixture.records, undefined, false, false, fixture.sync),
    ]),
  )
  const example = groupDays(exampleMeals).map(({ key, day, meals }) => ({
    id: key,
    title: dayWords(day),
    meals: meals.map((meal) => mealRow(meal)),
  }))
  return `${JSON.stringify({ scenes, settings, example })}\n`
}

export const daysSceneFile = join(
  iosRoot,
  'HONOME/Internal/Generated/DaysPatternData.swift',
)

/** Wraps the fixture JSON in its generated Swift declarations. */
export function daysScenesSwift(): string {
  const json = daysScenesJSON().trim()
  const example = JSON.stringify(JSON.parse(json).example)
  const stageSix = JSON.stringify(stageSixDaysFixtures())
  const stageSeven = JSON.stringify(stageSevenDaysFixtures())
  const stageEight = JSON.stringify(stageEightFixtures())
  return `// Generated by apps/ios/Scripts/gen/days-scenes.ts.
nonisolated enum DaysExampleData {
  static let json = ##"""
    ${example}
    """##
}

#if INTERNAL
  nonisolated enum DaysPatternData {
    static let updateVersion = ${JSON.stringify(mockVersion)}
    static let json = ##"""
      ${json}
      """##
    static let stageSixJSON = ##"""
      ${stageSix}
      """##
    static let stageSevenJSON = ##"""
      ${stageSeven}
      """##
    static let stageEightJSON = ##"""
      ${stageEight}
      """##
  }
#endif
`
}

// Compare the development fixture separately because it is outside the release generator's folders.
if (process.argv[1]?.endsWith('/days-scenes.ts')) {
  if (process.argv.includes('--check')) {
    if (readFileSync(daysSceneFile, 'utf8') !== daysScenesSwift()) {
      console.error('Run node apps/ios/Scripts/gen/days-scenes.ts')
      process.exitCode = 1
    }
  } else {
    writeOut(daysSceneFile, daysScenesSwift())
  }
}
