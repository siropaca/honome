import { copy } from '@honome/copy'
import { useLayoutEffect, useSyncExternalStore } from 'react'
import { type Meal, readRecords, updateRecords } from './records'

/** A connection problem, or a sync failure whose cause is unknown. */
export type Connection = 'offline' | 'down'
export type SyncCause = Connection | 'unknown'

/** Whether a photo is on its way, elsewhere, or gone. An absent entry is available. */
export type PhotoWait = 'loading' | Connection | 'elsewhere' | 'lost'

type Progress =
  | { readonly kind: 'done' | 'running' }
  | { readonly kind: 'waiting'; readonly cause: Connection }
  | { readonly kind: 'stuck'; readonly cause: SyncCause; readonly days: number }

/** The sync conditions that can coexist while clicking through a scene. */
export interface SyncState {
  readonly total: number
  readonly progress?: Progress
  readonly expired?: { readonly days: number }
  readonly elsewhere?: { readonly count: number; readonly muted?: boolean }
  readonly incompatible?: number
  readonly photos?: ReadonlyMap<string, PhotoWait>
  readonly photoDelay?: Connection
  readonly listDelay?: Connection
  readonly unsavedLost?: boolean
  readonly asksElsewhere?: boolean
}

/** The account used in the ordinary settings scene. */
export const defaultSync: SyncState = { progress: { kind: 'done' }, total: 412 }

let sync = defaultSync
let retry: ReturnType<typeof setTimeout> | undefined
const listeners = new Set<() => void>()

/** Reads the current state and subscribes to the mock's changes. */
export function useSync(): SyncState {
  return useSyncExternalStore(subscribe, read, read)
}

/** Reads the current snapshot. */
function read(): SyncState {
  return sync
}

/** Registers a listener for changes to the snapshot. */
function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

/** Publishes the next snapshot. */
function setSync(next: SyncState): void {
  sync = next
  for (const listener of listeners) listener()
}

/** Installs a direct entry once. An ordinary settings page keeps the state of the tab below. */
export function useSyncScene(scene: SyncState | undefined): void {
  useLayoutEffect(() => {
    if (!scene) return
    clearTimeout(retry)
    setSync(scene)
  }, [])
}

/** Clears the one-time message about an unsaved photo. */
export function dismissUnsavedLost(): void {
  setSync({ ...sync, unsavedLost: false })
}

/** Opens or closes the OS confirmation from the settings row. */
export function askToMuteElsewhere(asking: boolean): void {
  setSync({ ...sync, asksElsewhere: asking })
}

/** Changes only whether the notice and its settings action are shown. */
export function muteElsewhere(): void {
  if (sync.elsewhere)
    setSync({
      ...sync,
      asksElsewhere: false,
      elsewhere: { ...sync.elsewhere, muted: true },
    })
}

/** Formats the time without progress using the units shown in the two screens. */
export function stuckTitle(days: number): string {
  const { sync } = copy
  const duration =
    days >= 60
      ? `${Math.floor(days / 30)}${sync.months}`
      : days >= 7
        ? `${Math.floor(days / 7)}${sync.weeks}`
        : `${days}${sync.days}`
  return `${duration}${sync.stuck}`
}

/** Whether the login ran out so long ago that the dishes waiting for it are at risk. */
export function expiredLate(state: SyncState, unsent: number): boolean {
  return (state.expired?.days ?? 0) > 3 && unsent > 0
}

/** The notice under the login title, with the current number of local dishes when needed. */
export function expiredNote(state: SyncState, unsent: number): string {
  const { sync } = copy
  if (!unsent) return sync.expiredNote
  return expiredLate(state, unsent)
    ? `${unsent}${sync.onlyHere}`
    : `${sync.expiredWaitingBefore}${unsent}${sync.expiredWaitingAfter}`
}

/** The reason given in Settings for the current connection or sync failure. */
export function syncCause(cause: SyncCause): string {
  const { sync } = copy
  if (cause === 'offline') return sync.offlineWhy
  if (cause === 'down') return sync.downWhy
  return sync.unknownWhy
}

/** Explains what the list is waiting for. */
export function listDelayNote(cause: Connection): string {
  return cause === 'offline' ? copy.sync.listOffline : copy.sync.listDown
}

/** Explains when a delayed photo can be read. */
export function photoDelayNote(cause: Connection): string {
  return cause === 'offline' ? copy.sync.photoOffline : copy.sync.photoDown
}

/** Marks the local records as synced when the mock retry finishes. */
function finishSync(): void {
  const { meal, past } = readRecords()
  function synced(item: Meal): Meal {
    return {
      ...item,
      dishes: item.dishes.map((dish) =>
        dish.sync === 'sent' ? dish : { ...dish, sync: 'sent' },
      ),
    }
  }
  updateRecords({
    online: true,
    answering: true,
    meal: meal && synced(meal),
    past: past.map(synced),
  })
  setSync({
    ...sync,
    progress:
      sync.elsewhere || sync.incompatible ? undefined : { kind: 'done' },
  })
}

/** Shows the in-progress state long enough to see it when retrying in Settings. */
export function retrySync(): void {
  if (sync.progress?.kind !== 'stuck' || sync.progress.cause !== 'unknown')
    return
  setSync({ ...sync, progress: { kind: 'running' } })
  retry = setTimeout(finishSync, 1600)
}

/** Resumes the mock after choosing the earlier account in the Google sign-in flow. */
export function resumeAfterLogin(): void {
  if (!sync.expired) return
  setSync({ ...sync, expired: undefined })
  finishSync()
}

/** Completes the simulated App Store action with the compatible records available. */
export function resumeAfterUpdate(): void {
  if (!sync.incompatible) return
  setSync({
    ...sync,
    incompatible: undefined,
    progress:
      sync.expired || sync.elsewhere
        ? sync.progress
        : (sync.progress ?? { kind: 'done' }),
  })
}
