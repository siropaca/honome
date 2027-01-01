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
import {
  openArrangement,
  partsOf,
  placesToChoose,
} from '../../../spec/src/mock/arrange.ts'
import { arrangeScenes } from '../../../spec/src/mock/arrangeScenes.ts'
import {
  type DaysStart,
  daysScenes,
  exampleMeals,
} from '../../../spec/src/mock/dayScenes.ts'
import { dishEditScenes } from '../../../spec/src/mock/dishEditScenes.ts'
import {
  type Dish,
  type Meal,
  mealKey,
  type Records,
} from '../../../spec/src/mock/records.ts'
import { daysScenes as removalScenes } from '../../../spec/src/mock/removeScenes.ts'
import type { SyncState } from '../../../spec/src/mock/sync.ts'
import {
  syncScenes,
  syncSettingsScenes,
} from '../../../spec/src/mock/syncScenes.ts'
import {
  dayWords,
  groupDays,
  receivedPhotos,
} from '../../../spec/src/screens/days/dayGroups.ts'
import {
  mealPlaceName,
  mealTime,
} from '../../../spec/src/screens/record/placeWords.ts'
import { iosRoot, writeOut } from './output.ts'

/** The samples of the iOS app have a photo in every dish until it can show one without. */
function photoKey(dish: Dish) {
  if (!dish.photo) throw new Error(`No photo in the sample dish ${dish.id}`)
  return dish.photo.key
}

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
    area: meal.area,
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
        photo: {
          id: photoKey(dish),
          state:
            wait === 'loading' || (!wait && received && !received.has(dish.id))
              ? 'waiting'
              : (wait ?? 'ready'),
          aspectRatio: dish.aspectRatio ?? 3 / 4,
        },
      }
    }),
  }
}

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

type StageSixShot = { id: string; path: string; caption: string }

function stageSixSurface(records: Partial<Records>, start?: DaysStart) {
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

function stageSixPending(
  surface: ReturnType<typeof stageSixSurface>,
  multiplePhotos: boolean,
) {
  switch (surface) {
    case 'arrange':
    case 'mealMenu':
    case 'dishMenu':
      return undefined
    case 'dishRemoval':
      return multiplePhotos ? 'multiplePhotoRemoval' : undefined
    default:
      return multiplePhotos ? 'multiplePhotos' : undefined
  }
}

function stageSixArrangement(
  records: Partial<Records>,
  start = records.arranging,
) {
  if (!start) return undefined
  const arrangement = openArrangement(
    { meal: records.meal ?? null, past: records.past ?? [] },
    start.mealId,
  )
  if (!arrangement) throw new Error(`Missing arrangement meal ${start.mealId}`)
  const offsetMinutes = 9 * 60
  const { y, m, d } = arrangement.date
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
  const neighbor = (id: string | null) => {
    const meal = arrangement.meals.find((meal) => mealKey(meal) === id)
    return meal
      ? {
          id: mealKey(meal),
          asksForPlace: placesToChoose(arrangement, meal).length > 0,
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
      dishes.flatMap((dish) =>
        dish.morePhotos?.length
          ? [
              [
                dish.id,
                partsOf(dish).map((part) => ({
                  id: part.id,
                  name: part.name,
                  photo: { id: photoKey(part), state: 'ready', aspectRatio: 1 },
                })),
              ],
            ]
          : [],
      ),
    ),
  }
}

function stageSixScene(records: Partial<Records>, start?: DaysStart) {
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
  const focusedDishID =
    records.removing ??
    records.editing ??
    records.dishMenu ??
    records.mealSelection?.dishId
  const multiplePhotos = dishes.some(
    (dish) => dish.id === focusedDishID && dish.morePhotos?.length,
  )
  const surface = stageSixSurface(records, start)
  const entryIDs = new Set([
    records.mealSelection?.mealId,
    records.mealRemoval?.mealId,
    bandMealID,
  ])
  const arrangementEntries = Object.fromEntries(
    [...entryIDs].flatMap((mealId) =>
      mealId && meals.some((meal) => mealKey(meal) === mealId)
        ? [[mealId, stageSixArrangement(records, { mealId })]]
        : [],
    ),
  )

  return {
    surface,
    waitingFor: stageSixPending(surface, multiplePhotos),
    content: scene(
      {
        ...records,
        mealRemoval: placeMealID ? undefined : records.mealRemoval,
      },
      start,
      false,
      true,
    ),
    bandMealID,
    arranging: stageSixArrangement(records),
    arrangementEntries,
    placePicker: placeMealID
      ? {
          mealID: placeMealID,
          fromSheet: sheetPlace,
          shops: records.shops ?? [],
          area: records.area,
        }
      : undefined,
    cardStart: records.cardStart,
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

export function stageSixDaysFixtures() {
  const stage = readStage(stageDir('6')) as {
    mock: { groups: { hidden?: boolean; shots: StageSixShot[] }[] }
  }
  const groups = stage.mock.groups.map(({ hidden, shots }) => ({
    hidden: hidden ?? false,
    shots: shots.map(({ id, path, caption }) => ({ id, path, caption })),
  }))
  const patterns: Record<
    string,
    { records: Partial<Records>; start?: DaysStart }
  > = {
    ...arrangeScenes,
    ...dishEditScenes,
  }
  const scenes: Record<string, ReturnType<typeof stageSixScene>> = {}
  for (const { shots } of groups) {
    for (const { id, path } of shots) {
      const route = new URL(path, 'https://example.test').pathname
      if (Object.hasOwn(scenes, route)) continue
      const pattern =
        route.startsWith('/days/') && patterns[route.slice('/days/'.length)]
      if (!pattern) throw new Error(`No stage 6 days scene for ${id}: ${path}`)
      scenes[route] = stageSixScene(pattern.records, pattern.start)
    }
  }
  return { groups, scenes }
}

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
    Object.entries(syncSettingsScenes)
      .filter(([key]) => key !== 'sync-waiting-down')
      .map(([key, fixture]) => [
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

export function daysScenesSwift(): string {
  const json = daysScenesJSON().trim()
  const example = JSON.stringify(JSON.parse(json).example)
  const stageSix = JSON.stringify(stageSixDaysFixtures())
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
