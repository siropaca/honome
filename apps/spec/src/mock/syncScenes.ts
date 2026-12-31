import { daysScenes as previousDays } from './dayScenes.ts'
import { withSync } from './meals.ts'
import { type Meal, mealKey, type Records } from './records.ts'
import {
  type Connection,
  defaultSync,
  type PhotoWait,
  type SyncState,
} from './sync.ts'

/** A directly openable sync pattern and the records it starts with. */
interface SyncScene {
  readonly records: Partial<Records>
  readonly sync: SyncState
}

const history = previousDays.list.records
const shortHistory = {
  meal: previousDays['loading-photos'].records.meal,
  past: previousDays['loading-photos'].records.past,
}

/** Gives the existing sample dishes a local-only copy until the scene is resolved. */
function withWaiting(
  count: number,
  records: Partial<Records> = shortHistory,
): Partial<Records> {
  const { meal, past = [] } = records
  let left = count
  function mark(item: Meal): Meal {
    const result = withSync(item, left, 'waiting')
    left = Math.max(0, left - item.dishes.length)
    return result
  }
  const current = meal && mark(meal)
  const earlier = past.map(mark)
  // A longer queue continues into the already supplied older records.
  for (const item of history.past?.slice(shortHistory.past?.length ?? 0) ??
    []) {
    if (left === 0) break
    earlier.push(mark(item))
  }
  return { meal: current, past: earlier, online: false }
}

/** A state as it looks with the same list and settings data. */
function scene(
  sync: Partial<SyncState>,
  records: Partial<Records> = shortHistory,
): SyncScene {
  return { records, sync: { total: defaultSync.total, ...sync } }
}

const waitingOffline = scene(
  { progress: { kind: 'waiting', cause: 'offline' } },
  withWaiting(3),
)
const waitingDown = scene(
  { progress: { kind: 'waiting', cause: 'down' } },
  withWaiting(3),
)
const stuck = scene(
  { progress: { kind: 'stuck', cause: 'unknown', days: 21 } },
  withWaiting(23),
)
const expired = scene({ expired: { days: 0 } }, withWaiting(2))
const elsewhere = scene({
  elsewhere: { count: 38 },
  photos: new Map(
    (shortHistory.past?.[1]?.dishes ?? []).map(({ id }) => [id, 'elsewhere']),
  ),
})
const update = scene({ incompatible: 3 })

/** The first three prints include the other iPhone and both kinds of lost photo. */
const sampleMeal = previousDays['meal-sheet'].records.meal
const awayMeal = sampleMeal && {
  ...sampleMeal,
  dishes: sampleMeal.dishes.slice(-3).map((dish, index) => ({
    ...dish,
    name: index === 2 ? '季節の野菜と白身魚の香草焼き' : undefined,
  })),
}
const awayPhotos = new Map<string, PhotoWait>(
  (awayMeal?.dishes ?? []).map((dish, index) => [
    dish.id,
    index === 1 ? 'elsewhere' : 'lost',
  ]),
)

/** Shows an unavailable print at the top, with a dish that may still be edited. */
function detail(reason: PhotoWait, unnamed = false): SyncScene {
  const records = previousDays['detail-loading'].records
  const meal = records.past?.[0]
  if (!meal) return scene({})
  const base = meal.dishes.find((dish) => Boolean(dish.name && dish.memo))
  if (!base) return scene({})
  const dish = unnamed ? { ...base, name: undefined } : base
  const item = { ...meal, dishes: [dish] }
  return scene(
    { photos: new Map([[dish.id, reason]]) },
    {
      meal: records.meal,
      online: reason !== 'offline' && reason !== 'down',
      past: [item, ...(records.past?.slice(1) ?? [])],
      mealSelection: {
        mealId: mealKey(item),
        ...(reason === 'lost' ? { dishId: dish.id, pinned: true } : {}),
      },
    },
  )
}

/** The records are on the phone but the photos cannot be read yet. */
function delayedPhotos(connection: Connection): SyncScene {
  return scene(
    {
      photoDelay: connection,
      photos: new Map(
        [history.meal, ...(history.past ?? [])].flatMap(
          (meal) =>
            meal?.dishes.map((dish) => [dish.id, connection] as const) ?? [],
        ),
      ),
    },
    { ...history, online: false },
  )
}

/** Sync patterns in 日々, each opening at a settled position. */
export const syncScenes = {
  'sync-later': waitingOffline,
  'sync-later-down': waitingDown,
  'sync-stuck': stuck,
  'sync-stuck-long-place': scene(
    stuck.sync,
    withWaiting(23, previousDays['long-place'].records),
  ),
  'sync-expired': expired,
  'sync-expired-none': scene({ expired: { days: 0 } }, withWaiting(0)),
  'sync-expired-late': scene({ expired: { days: 4 } }, expired.records),
  'sync-elsewhere': elsewhere,
  'sync-update': update,
  'photos-away': scene(
    { photos: awayPhotos },
    { ...shortHistory, meal: awayMeal },
  ),
  'photos-offline': delayedPhotos('offline'),
  'photos-down': delayedPhotos('down'),
  'detail-elsewhere': detail('elsewhere'),
  'detail-lost': detail('lost'),
  'detail-lost-unnamed': detail('lost', true),
  'detail-offline': detail('offline'),
  'detail-down': detail('down'),
  'list-offline': scene(
    { listDelay: 'offline' },
    { restoring: true, online: false },
  ),
  'list-down': scene({ listDelay: 'down' }, { restoring: true, online: false }),
  'unsaved-lost': scene({ unsavedLost: true }, history),
  'sync-stuck-asks': scene(
    stuck.sync,
    withWaiting(23, previousDays['strip-asks'].records),
  ),
} satisfies Record<string, SyncScene>

/** The ordinary days patterns and the stage 5 sync patterns use the same route. */
export const daysScenes = { ...previousDays, ...syncScenes }

/** Sync patterns in Settings. Entering from 日々 instead keeps the live state. */
export const syncSettingsScenes = {
  'sync-done': scene({ progress: { kind: 'done' } }, history),
  'sync-none': scene({ progress: { kind: 'done' }, total: 0 }, {}),
  'sync-running': scene({ progress: { kind: 'running' } }, withWaiting(12)),
  'sync-waiting': waitingOffline,
  'sync-waiting-down': waitingDown,
  'sync-removed': scene({ ...waitingOffline.sync, removed: 2 }, withWaiting(0)),
  'sync-stuck': stuck,
  'sync-stuck-offline': scene(
    { progress: { kind: 'stuck', cause: 'offline', days: 21 } },
    stuck.records,
  ),
  'sync-stuck-down': scene(
    { progress: { kind: 'stuck', cause: 'down', days: 21 } },
    stuck.records,
  ),
  'sync-expired': expired,
  'sync-elsewhere': elsewhere,
  'sync-elsewhere-ask': scene({ ...elsewhere.sync, asksElsewhere: true }),
  'sync-update': update,
  'sync-many': scene({ ...expired.sync, ...elsewhere.sync }, expired.records),
} satisfies Record<string, SyncScene>

/** Selects the sync data for a direct days entry, if it has any. */
export function syncOfDays(state: string | undefined): SyncState | undefined {
  return state && Object.hasOwn(syncScenes, state)
    ? syncScenes[state as keyof typeof syncScenes].sync
    : undefined
}
