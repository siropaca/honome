import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { mockVersion } from '@honome/fixtures'
import { mealMemoExcerpt } from '../../../../packages/domain/src/mealMemos.ts'
import {
  type DaysStart,
  daysScenes,
  exampleMeals,
} from '../../../spec/src/mock/dayScenes.ts'
import {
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
          id: dish.photo.key,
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
