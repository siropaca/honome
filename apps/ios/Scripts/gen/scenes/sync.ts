/** A connection problem, or a sync failure whose cause is unknown. */
export type Connection = 'offline' | 'down'
type SyncCause = Connection | 'unknown'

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
  /** Dishes taken off the record that HONOME has not heard of yet. */
  readonly removed?: number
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
