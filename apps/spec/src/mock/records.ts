import { toastMs } from '@honome/design'
import type { Feeling } from '@honome/domain'
import type { SamplePhoto } from '@honome/fixtures'
import { useSyncExternalStore } from 'react'
import { nameToKeep } from './dishEdit.ts'
import { cameraRoll } from './meals.ts'

/**
 * The records of the mock while it is clicked through, in memory only: the meal of いまの食事の帯,
 * the photo taken and not kept yet, what the person allowed, and what stands in the way (no room,
 * no connection). Every pattern of stage 2 opens by setting this whole state (recordScenes.ts).
 */

/** Where a meal is (place.md "場所とは"). */
export type Place =
  | { readonly type: 'shop'; readonly name: string }
  | { readonly type: 'home' }
  | { readonly type: 'area'; readonly name: string }
  | { readonly type: 'none' }

/**
 * How far a dish has come. How sending goes on is told apart further in stage 5.
 */
export type Sync =
  /** On HONOME's server. */
  | 'sent'
  /**
   * On its way, connected: 未送信 is not shown, or it would blink at every 保存. It counts as not
   * sent where it could be lost (ログアウト).
   */
  | 'sending'
  /** On this iPhone only, no connection or no answer for a while: 未送信 is shown. */
  | 'waiting'

/** A day before yesterday, by its date. */
export interface PastDate {
  readonly year?: number
  readonly month: number
  readonly day: number
}

/**
 * What could not be written on the iPhone for want of room: the shot itself (it is only in the
 * preview, and lost with it), or the record of a shot that is safe.
 */
export type Trouble = 'unwritten' | 'keepFailed'

/** One dish: its photo or, without one, its name; its time; and what was written of it. */
export interface Dish {
  readonly id: string
  /** Absent for a dish recorded by its name alone. Such a dish always has a name. */
  readonly photo?: SamplePhoto
  /** Its photos from the second on, for a dish of two or more. The first is the one lists show. */
  readonly morePhotos?: readonly SamplePhoto[]
  /** When each of those was taken. They go back to these times as dishes of their own. */
  readonly moreTimes?: readonly string[]
  /** What was written of its photos before they became one dish, for when they are dishes again. */
  readonly pairing?: Pairing
  /** Clock time (9:12). */
  readonly time: string
  readonly sync: Sync
  /** Whether its photo was really written into カメラロール. Never without a photo. */
  readonly inRoll: boolean
  /** Width divided by height, when different from the camera’s default. */
  readonly aspectRatio?: number
  /** Keeping it changed the place of the whole meal. */
  readonly movedMeal?: boolean
  /** Keeping it named this shop for the first time. */
  readonly newShop?: string
  /** The first line written of it. */
  readonly name?: string
  /** What is written after the first line. */
  readonly memo?: string
  readonly feeling?: Feeling
  /** 付けない was chosen: it is not asked about again. Never with a 好み. */
  readonly declined?: boolean
}

/** What is written of a dish. */
export type Written = Pick<Dish, 'name' | 'memo' | 'feeling' | 'declined'>

/** One of the dishes a dish was made of: what was written of it, its time, and its photo if it had one. */
export interface DishPart extends Written {
  readonly photo?: SamplePhoto
  readonly time: string
}

/** What is known of the dishes one dish was made of. */
export interface Pairing {
  /** Each of them, the first one first. */
  readonly parts: readonly DishPart[]
  /** What the one dish got from them: anything else was written since. */
  readonly made: Written
}

/** One meal, its dishes newest first. */
export interface Meal {
  readonly id?: string
  readonly area?: string
  readonly memo?: string
  /** Whether the next shot goes into it (いまの食事), or starts another (前の食事). */
  readonly now: boolean
  /**
   * The strip asks how it was, in place of naming it: once it is over, until its sheet is opened
   * or the day changes (compare.md "そのときの好み").
   */
  readonly asks?: boolean
  readonly day: 'today' | 'yesterday' | PastDate
  readonly place: Place
  /** Where it is is still being found: the shot was kept before the answer came. */
  readonly locating?: boolean
  readonly dishes: readonly Dish[]
}

/** A meal selected in 日々, optionally opened at a particular photo. */
export interface MealSelection {
  readonly mealId: string
  readonly dishId?: string
  /** Start with the paper pinned even if this is the first dish (patterns). */
  readonly pinned?: boolean
  /** Another number opens the page anew, though it is of the same dish. */
  readonly visit?: number
}

/** A meal keeps the same key as dishes are added or edited. */
export function mealKey(meal: Meal): string {
  return meal.id ?? meal.dishes.at(-1)?.id ?? ''
}

/** Updates a meal's memo without changing its place in the record. */
export function writeMealMemo(key: string, memo: string | undefined): void {
  updateMeal(key, (meal) => ({ ...meal, memo }))
}

/** Applies a change to the current or any earlier meal. */
function updateMeal(
  key: string,
  change: (meal: Meal) => Meal,
  patch?: Partial<Records>,
): void {
  const { meal, past } = records
  if (meal && mealKey(meal) === key)
    updateRecords({ ...patch, meal: change(meal) })
  else
    updateRecords({
      ...patch,
      past: past.map((item) => (mealKey(item) === key ? change(item) : item)),
    })
}

/** The meal which contains a given dish, current or earlier. */
function mealOfDish(id: string): Meal | undefined {
  return [records.meal, ...records.past].find(
    (meal): meal is Meal =>
      meal?.dishes.some((dish) => dish.id === id) === true,
  )
}

/** What is known of where the photo was taken. */
export type Position =
  /** Its area's name is known. */
  | 'known'
  /** Being found. */
  | 'locating'
  /** Known, but its area's name is not. */
  | 'unnamed'
  /** Not known: location is not allowed. */
  | 'denied'
  /** Not known: iOS could not find it. */
  | 'missing'

/** The photo taken and not kept yet (プレビュー). */
export interface Draft {
  readonly photo: SamplePhoto
  readonly time: string
  readonly day: Meal['day']
  readonly place: Place
  /** The person chose the place: what the position says no longer changes it. */
  readonly chosen: boolean
  /** The person has it start another meal, though it could join the one before. */
  readonly alone: boolean
  /** Opened again after the app closed. */
  readonly resumed: boolean
  /** The meal it was taken during is over by now (前の食事): it still goes into that one. */
  readonly earlier: boolean
  /** Its photo is in カメラロール already, by ダウンロード. */
  readonly inRoll: boolean
}

/** The name being written in 写真なしで記録, not kept yet. What is chosen for it is `carried`. */
export interface Writing {
  readonly name: string
  readonly time: string
  readonly day: Meal['day']
  /**
   * The meal it is added to (品を足す), as it was when the page was opened. It also gives the
   * place and the time.
   */
  readonly to?: Meal
  /** Opened from the sheet of the strip, which × goes back to. */
  readonly fromSheet?: boolean
  /** The meal it was begun during is over by now (前の食事): it still goes into that one. */
  readonly earlier?: boolean
}

/**
 * What is chosen for the next shot: before the shutter, or for the shot thrown away (撮り直す).
 */
export type Carried = Pick<Draft, 'place' | 'alone' | 'chosen'>

/** What is said over the photo of the preview, of that photo only. */
export type PhotoSaid = 'downloaded' | 'downloadDenied' | 'downloadFailed'

/** What was done in 品をまとめる・分ける or by 品を足す: told in a toast. */
export interface ArrangeStep {
  readonly kind: 'split' | 'move' | 'merge' | 'pair' | 'apart' | 'add'
  /** How many dishes were split off, moved, merged in or added. */
  readonly count: number
}

/** What is told for a beat: the first on the strip, the others in a toast. */
export type Said =
  | 'kept'
  | 'removed'
  /** Taken away, its photo still in カメラロール. */
  | 'removedInRoll'
  /** The dish is kept; its photo could not be written into カメラロール. */
  | 'rollFailed'
  | ArrangeStep

/** An answer to one of iOS's questions. */
export type Permission = 'ask' | 'allowed' | 'denied'

/** One of iOS's questions. */
export type PermissionKey = 'camera' | 'location' | 'photos'

/** What lies over the tabs. */
export type OpenLayer = 'menu' | 'meal' | 'mealPlace' | null

/** Where a shot flies from and to as it is kept, in points of the screen. */
export interface Box {
  readonly left: number
  readonly top: number
  readonly width: number
  readonly height: number
}

/** A shot, or a name just written, on its way to its place as a print. */
export interface Flight {
  /** Absent for a dish recorded by its name alone, which flies as its slip. */
  readonly photo?: SamplePhoto
  readonly name?: string
  /** What is recorded of the view. */
  readonly from: Box
  /** The whole image under it, cut at the view's edges. */
  readonly image: Box
  readonly to: Box
}

/** 品をまとめる・分ける as it opens: over a meal, with dishes already chosen or, in the patterns, more. */
export interface ArrangeStart {
  readonly mealId: string
  /** The dishes chosen. */
  readonly chosen?: readonly string[]
  /** The meal まとめる was pressed for, whose place differs: one of the two is to be chosen. */
  readonly merging?: string
  /** Opened where the name of the one dish is to be chosen. */
  readonly naming?: boolean
  /** Opened at iOS's alert before the chosen dishes become one. */
  readonly confirming?: boolean
  /** The dish the page is scrolled to. */
  readonly scrollTo?: string
  /** Already in place, without rising. */
  readonly settled?: boolean
}

/** The whole state. */
export interface Records {
  readonly meal: Meal | null
  /** The meals before it, newest first: back on the strip when the meal is taken back whole. */
  readonly past: readonly Meal[]
  readonly mealSelection: MealSelection | null
  /**
   * What is open from the 「…」 of the selected meal: its menu, the ways to add a dish in it,
   * 場所を変更, or the confirmation.
   */
  readonly mealRemoval?: {
    readonly mealId: string
    readonly layer: 'menu' | 'add' | 'place' | 'confirm'
    readonly settled?: boolean
  }
  /** 品をまとめる・分ける, over everything. */
  readonly arranging?: ArrangeStart
  /** Number of photos received, newest first. Absent when all photos are here. */
  readonly photosReceived?: number
  /** The account's records are coming from the server, none here yet. */
  readonly restoring: boolean
  readonly said: Said | null
  /** The dish whose photo is open large over the meal's sheet. */
  readonly dishShown: string | null
  /** The dish whose 「…」 is open on the meal's sheet. */
  readonly dishMenu: string | null
  /**
   * Whether a dish can be named and given a 好み (stage 3). Off in the patterns of stage 2, whose
   * app is still being built after them; it goes away when stage 2 is closed.
   */
  readonly naming: boolean
  /** The dish whose card is open (編集する). */
  readonly editing: string | null
  /** What the card opens with besides the dish (the patterns). */
  readonly cardStart?: {
    /** The field written in, with the keyboard up. */
    readonly writing?: 'name' | 'memo'
    /** Sent up to its end. */
    readonly scrolled?: boolean
    /** What was written before it opened, which × goes back to. */
    readonly before?: Written
    /** × has been pressed after a change: it asks before it drops it. */
    readonly discarding?: boolean
  }
  /** The dish whose 好み is open under its photo. */
  readonly feelingOpen: string | null
  /** What stands in the way of the card: the iPhone could not keep it, or the dish is gone. */
  readonly cardTrouble: 'failed' | 'gone' | null
  /** The dish the sheet asks about: この品を記録から外しますか？ */
  readonly removing: string | null
  readonly open: OpenLayer
  /** The strip's sheet is already open when its scene is entered directly. */
  readonly mealSheetSettled?: boolean
  /** The ways to add a dish are open over 品を足す of the sheet. */
  readonly mealAdding?: boolean
  readonly permissions: Readonly<Record<PermissionKey, Permission>>
  /** iOS's question on screen. */
  readonly asking: PermissionKey | null
  readonly draft: Draft | null
  readonly writing: Writing | null
  readonly carried: Carried | null
  readonly photoSaid: PhotoSaid | null
  /** ダウンロード waits for the answer to iOS's question. */
  readonly downloading: boolean
  readonly position: Position
  /** The name of the area the camera is in. */
  readonly area: string
  /** Shops named before near here, the nearest first. */
  readonly shops: readonly string[]
  /** Every shop named before, the last recorded first: offered where the position is not known. */
  readonly recentShops: readonly string[]
  readonly storageFull: boolean
  /** What could not be written of the draft. */
  readonly trouble: Trouble | null
  readonly online: boolean
  /** The server answers while connected; when it does not, 未送信 comes after a while. */
  readonly answering: boolean
  /** The time of the mock's phone, on its status bar and on a shot. */
  readonly clock: string
  /** カメラロール does not take the photo, though it is allowed. */
  readonly rollBroken: boolean
  /** Taking a dish back could not be written on the iPhone. */
  readonly removeFailed: boolean
  /** Changing the meal's place could not be written on the iPhone. */
  readonly placeFailed: boolean
  readonly flight: Flight | null
  /** How many photos were taken: which sample the camera sees next. */
  readonly taken: number
}

/** Before the first record, nothing allowed yet. */
export const freshRecords: Records = {
  meal: null,
  past: [],
  mealSelection: null,
  restoring: false,
  said: null,
  dishShown: null,
  dishMenu: null,
  naming: true,
  editing: null,
  feelingOpen: null,
  cardTrouble: null,
  removing: null,
  open: null,
  permissions: { camera: 'ask', location: 'ask', photos: 'ask' },
  asking: null,
  draft: null,
  writing: null,
  carried: null,
  photoSaid: null,
  downloading: false,
  position: 'known',
  area: '道玄坂',
  shops: [],
  recentShops: [],
  storageFull: false,
  trouble: null,
  online: true,
  answering: true,
  clock: '9:41',
  rollBroken: false,
  removeFailed: false,
  placeFailed: false,
  flight: null,
  taken: 0,
}

let records: Records = freshRecords
const listeners = new Set<() => void>()
let saidTimer: ReturnType<typeof setTimeout> | undefined
let positionTimer: ReturnType<typeof setTimeout> | undefined
let photoSaidTimer: ReturnType<typeof setTimeout> | undefined
const sendTimers = new Set<ReturnType<typeof setTimeout>>()

/** How long the strip says what just happened, when reached through the flow. */
const saidMs = 4000

/** How long 「カメラロールに保存しました」 stays over the photo. */
const photoSaidMs = 3000

/**
 * How long a dish may take to be sent before 未送信 is shown, the server not answering. A guess
 * for the mock: the length is decided with how sending goes on.
 */
const sendPatienceMs = 8000

/** How long sending takes in the mock. */
const sendMs = 900

/** How long finding the area takes in the mock. */
const locateMs = 1400

/**
 * Changes part of the state and tells whoever listens.
 * @param patch - What changes.
 */
export function updateRecords(patch: Partial<Records>): void {
  records = { ...records, ...patch }
  for (const listener of listeners) listener()
}

/**
 * Sets the whole state, for a pattern opened by its URL: nothing moves on by itself after it.
 * @param patch - What differs from before the first record.
 */
export function setScene(patch: Partial<Records>): void {
  clearTimeout(saidTimer)
  clearTimeout(positionTimer)
  clearTimeout(photoSaidTimer)
  for (const timer of sendTimers) clearTimeout(timer)
  sendTimers.clear()
  updateRecords({
    ...freshRecords,
    mealRemoval: undefined,
    arranging: undefined,
    mealSheetSettled: undefined,
    mealAdding: undefined,
    cardStart: undefined,
    photosReceived: undefined,
    ...patch,
  })
}

/**
 * Listens for changes.
 * @param listener - Called on every change.
 * @returns Stops listening.
 */
function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

/**
 * Reads the state.
 * @returns The state now.
 */
export function readRecords(): Records {
  return records
}

/**
 * The state, kept up to date.
 * @returns The state.
 */
export function useRecords(): Records {
  return useSyncExternalStore(subscribe, readRecords, readRecords)
}

/**
 * Whether a meal's place is decided: a shop or home. Another place then starts another meal
 * (place.md "はしご").
 * @param place - The place.
 * @returns True for a shop or home.
 */
export function isDecided(place: Place): boolean {
  return place.type === 'shop' || place.type === 'home'
}

/**
 * Whether two places are the same.
 * @param a - One place.
 * @param b - The other.
 * @returns True when they are.
 */
export function samePlace(a: Place, b: Place): boolean {
  if (a.type !== b.type) return false
  if (a.type === 'shop' || a.type === 'area')
    return a.name === (b as typeof a).name
  return true
}

/**
 * The meal a shot can go into at all: いまの食事, or 前の食事 for a photo taken during it and
 * opened again later.
 * @param state - The state.
 * @returns The meal, or null.
 */
export function openMeal(state: Records): Meal | null {
  const { meal, draft, writing } = state
  return meal && (meal.now || draft?.earlier || writing?.earlier) ? meal : null
}

/**
 * The meal the shot goes into, the one in the preview or the next one, given the place chosen for
 * it.
 * @param state - The state.
 * @returns The meal, or null when the shot starts a new one.
 */
export function joinedMeal(state: Records): Meal | null {
  const meal = openMeal(state)
  if (!meal) return null
  const shot = state.draft ?? state.carried
  if (!shot) return meal
  if (shot.alone) return null
  if (isDecided(meal.place) && !samePlace(meal.place, shot.place)) return null
  return meal
}

/**
 * Whether iOS has not asked for the position yet, and no place is known otherwise: it asks after
 * the first shot, and until then the camera says what allowing it is for.
 * @param state - The state.
 * @returns True before it asked.
 */
export function isPlaceUnasked(state: Records): boolean {
  return (
    state.permissions.location === 'ask' &&
    !state.draft &&
    !state.carried &&
    !state.meal?.now
  )
}

/**
 * The place of the shot: of the one in the preview, or the one the next shot will get. That is
 * the place chosen for it, the meal's when there is one, or what the position says.
 * @param state - The state.
 * @returns The place.
 */
export function shotPlace(state: Records): Place {
  const { draft, writing, carried, meal, position, area } = state
  if (draft) return draft.place
  if (carried) return carried.place
  if (meal && (meal.now || writing?.earlier)) return meal.place
  return position === 'known' && !isPlaceUnasked(state)
    ? { type: 'area', name: area }
    : { type: 'none' }
}

/**
 * How many dishes of a meal are marked 未送信: on this iPhone only, and not just on their way.
 * @param meal - The meal.
 * @returns The number.
 */
export function countUnsent(meal: Meal | null): number {
  return meal?.dishes.filter((d) => d.sync === 'waiting').length ?? 0
}

/**
 * How many dishes of the account the server has not taken yet, whichever meal they are in, those
 * on their way too: ログアウト counts them all.
 * @param state - The state.
 * @returns The number.
 */
export function countAllUnsent(state: Records): number {
  return [state.meal, ...state.past].reduce(
    (sum, meal) =>
      sum + (meal?.dishes.filter((d) => d.sync !== 'sent').length ?? 0),
    0,
  )
}

/**
 * The photo the camera sees.
 * @param state - The state.
 * @returns The sample.
 */
export function photoInSight(state: Records): SamplePhoto {
  return (
    cameraRoll[state.taken % cameraRoll.length] ??
    (cameraRoll[0] as SamplePhoto)
  )
}

/**
 * Gives a meal kept before its area was found the area. A place chosen by hand stays.
 * @param meal - The meal.
 * @param area - The area found.
 * @returns The meal.
 */
function placeFound(meal: Meal, area: Place): Meal {
  if (!meal.locating) return meal
  return {
    ...meal,
    locating: false,
    place: meal.place.type === 'none' ? area : meal.place,
  }
}

/** Finds where the camera is, from when it opens; goes on after the shutter and after 保存. */
function locate(): void {
  clearTimeout(positionTimer)
  updateRecords({ position: 'locating' })
  positionTimer = setTimeout(() => {
    const { draft, carried, meal, past } = records
    const area: Place = { type: 'area', name: records.area }
    updateRecords({
      position: 'known',
      draft:
        draft && !draft.chosen && draft.place.type === 'none'
          ? { ...draft, place: area }
          : draft,
      carried:
        carried && !carried.chosen && carried.place.type === 'none'
          ? { ...carried, place: area }
          : carried,
      meal: meal && placeFound(meal, area),
      past: past.map((m) => placeFound(m, area)),
    })
  }, locateMs)
}

/**
 * Has the camera look for where it is, so that the place is there before the shutter. A meal
 * going on has its own; what iOS has not been asked yet waits for the first shot.
 */
function locateAhead(): void {
  const { meal, permissions } = records
  if (meal?.now) return
  if (permissions.location === 'allowed') locate()
  else if (permissions.location === 'denied')
    updateRecords({ position: 'denied' })
}

/** Opens the camera: iOS asks for it the first time. */
export function openCamera(): void {
  updateRecords({
    open: null,
    mealRemoval: undefined,
    said: null,
    carried: null,
    asking: records.permissions.camera === 'ask' ? 'camera' : null,
  })
  if (records.permissions.camera === 'allowed') locateAhead()
}

/** Closes the camera (its ×): what was chosen for a photo thrown away goes with it. */
export function closeCamera(): void {
  updateRecords({ carried: null, asking: null })
}

/**
 * The shutter: the photo becomes the draft, with the place the camera showed. iOS asks for the
 * position on the first shot, not together with the camera.
 */
export function shoot(): void {
  const { carried } = records
  const unasked = isPlaceUnasked(records)
  updateRecords({
    draft: {
      photo: photoInSight(records),
      time: records.clock,
      day: 'today',
      place: shotPlace(records),
      chosen: carried?.chosen ?? false,
      alone: carried?.alone ?? false,
      resumed: false,
      earlier: false,
      inRoll: false,
    },
    carried: null,
    trouble: records.storageFull ? 'unwritten' : null,
    taken: records.taken + 1,
  })
  if (unasked) updateRecords({ asking: 'location', position: 'locating' })
}

/** Tries again to write the shot, in the mock with room made meanwhile. */
export function writeAgain(): void {
  updateRecords({ storageFull: false, trouble: null })
}

/**
 * Throws the draft away: back to the camera (撮り直す), by × and by pulling the photo down alike.
 * The place chosen for it goes to the next shot; what was said over it does not.
 */
export function retake(): void {
  const { draft } = records
  clearTimeout(photoSaidTimer)
  updateRecords({
    draft: null,
    carried:
      draft && (draft.chosen || draft.alone)
        ? { place: draft.place, alone: draft.alone, chosen: draft.chosen }
        : null,
    trouble: null,
    photoSaid: null,
    downloading: false,
  })
}

/**
 * Says something over the photo of the preview.
 * @param photoSaid - What.
 */
function sayOnPhoto(photoSaid: PhotoSaid): void {
  clearTimeout(photoSaidTimer)
  updateRecords({ photoSaid })
  if (photoSaid === 'downloaded')
    photoSaidTimer = setTimeout(
      () => updateRecords({ photoSaid: null }),
      photoSaidMs,
    )
}

/** ダウンロード: the photo of the preview into カメラロール, asked for the first time. */
export function download(): void {
  const { draft, permissions } = records
  if (!draft) return
  if (permissions.photos === 'ask') {
    updateRecords({ asking: 'photos', downloading: true })
    return
  }
  updateRecords({ downloading: false })
  if (permissions.photos === 'denied') {
    sayOnPhoto('downloadDenied')
    return
  }
  if (records.rollBroken) {
    sayOnPhoto('downloadFailed')
    return
  }
  updateRecords({ draft: { ...draft, inRoll: true } })
  sayOnPhoto('downloaded')
}

/** Tries the ダウンロード again that カメラロール did not take, in the mock with it mended meanwhile. */
export function downloadAgain(): void {
  updateRecords({ rollBroken: false })
  download()
}

/**
 * Answers iOS's question on screen.
 * @param allowed - Whether it was allowed.
 */
export function answerPermission(allowed: boolean): void {
  const key = records.asking
  if (!key) return
  updateRecords({
    asking: null,
    permissions: {
      ...records.permissions,
      [key]: allowed ? 'allowed' : 'denied',
    },
  })
  if (key === 'camera' && allowed) locateAhead()
  if (key === 'location') {
    if (allowed) locate()
    else updateRecords({ position: 'denied' })
  }
  if (key !== 'photos') return
  if (records.downloading) download()
  else settleKept()
}

/**
 * The shops named before near here, with one more when it is new.
 * @param shops - The shops.
 * @param place - A place.
 * @returns The shops.
 */
function withShop(shops: readonly string[], place: Place): readonly string[] {
  return place.type === 'shop' && !shops.includes(place.name)
    ? [place.name, ...shops]
    : shops
}

/**
 * The shops named before, with the one just recorded first.
 * @param recent - The shops, the last recorded first.
 * @param place - A place.
 * @returns The shops.
 */
function withRecent(
  recent: readonly string[],
  place: Place,
): readonly string[] {
  return place.type === 'shop'
    ? [place.name, ...recent.filter((name) => name !== place.name)]
    : recent
}

/**
 * The shops 場所を変更 offers under 「以前記録した店」: the nearest first, or, where the position is
 * not known, the last recorded first.
 * @param state - The state.
 * @returns Their names.
 */
export function offeredShops(state: Records): readonly string[] {
  const unknown = state.position === 'denied' || state.position === 'missing'
  return unknown ? state.recentShops : state.shops
}

/**
 * Chooses the place of the draft, or before the shutter of the next shot. Another place than the
 * meal's decided one starts another meal; a shot already set to start one still does.
 * @param place - The place.
 */
export function choosePlace(place: Place): void {
  const { draft, carried } = records
  updateRecords(
    draft
      ? { draft: { ...draft, place, chosen: true } }
      : { carried: { place, chosen: true, alone: carried?.alone ?? false } },
  )
}

/**
 * The switch of the meal (いまの食事 / 新しい食事): has the shot start another meal, or join the one
 * there is. A meal has one place, so going back to it takes its place back. Another
 * meal does not take the place of the one before: it gets the area of where the camera is, unless
 * the person chose a place for this shot (作り手の指摘、2026-12-27).
 * @param alone - Whether it starts another.
 */
export function setAlone(alone: boolean): void {
  const { draft, carried, permissions } = records
  const shot = draft ??
    carried ?? { place: shotPlace(records), chosen: false, alone: false }
  if (shot.alone && alone) return
  const meal = openMeal(records)
  const own = shot.chosen && !(meal && samePlace(meal.place, shot.place))
  const joins =
    !alone && meal !== null && (shot.alone || isDecided(meal.place) || !own)
  const place: Place = joins ? meal.place : own ? shot.place : { type: 'none' }
  const next = { place, chosen: own && !joins, alone }
  if (draft) updateRecords({ draft: { ...draft, ...next } })
  else updateRecords({ carried: next })
  if (!alone || own) return
  if (permissions.location === 'allowed') locate()
  else if (permissions.location === 'denied')
    updateRecords({ position: 'denied' })
}

/**
 * The area a shop is in, as the meals recorded there have it.
 * @param place - The place.
 * @param meals - The meals.
 * @returns The name of the area, or nothing for a place that is no shop or is not known yet.
 */
export function areaOf(
  place: Place,
  meals: readonly Meal[],
): string | undefined {
  if (place.type !== 'shop') return undefined
  return meals.find((meal) => meal.area && samePlace(meal.place, place))?.area
}

/**
 * 場所を変更 on the sheet or the page of a meal: the place of the whole meal, already kept.
 * @param place - The place.
 * @param key - The meal; the one of the strip unless given.
 */
export function changeMealPlace(place: Place, key?: string): void {
  const { meal, past, shops } = records
  const target = key ?? (meal ? mealKey(meal) : undefined)
  if (target === undefined) return
  const area = areaOf(place, meal ? [meal, ...past] : past)
  updateMeal(target, (item) => ({ ...item, place, area, locating: false }), {
    shops: withShop(shops, place),
    recentShops: withRecent(records.recentShops, place),
  })
}

/**
 * Sends a dish. While connected nothing is said of it unless it takes long.
 * @param id - The dish.
 */
function send(id: string): void {
  const { answering } = records
  const settle = (meal: Meal): Meal => ({
    ...meal,
    dishes: meal.dishes.map((dish) =>
      dish.id === id ? { ...dish, sync: answering ? 'sent' : 'waiting' } : dish,
    ),
  })
  const timer = setTimeout(
    () => {
      sendTimers.delete(timer)
      const { meal, past } = records
      updateRecords({ meal: meal && settle(meal), past: past.map(settle) })
    },
    answering ? sendMs : sendPatienceMs,
  )
  sendTimers.add(timer)
}

/**
 * Tells what just happened: 「保存しました」 on the strip for a beat, the others in a toast over the
 * page (TabNotice). What went wrong stays until it is closed.
 * @param said - What.
 * @param then - What comes after it.
 */
export function say(said: Said, then?: () => void): void {
  clearTimeout(saidTimer)
  updateRecords({ said })
  if (said === 'rollFailed') return
  saidTimer = setTimeout(
    () => {
      updateRecords({ said: null })
      then?.()
    },
    said === 'kept' ? saidMs : toastMs,
  )
}

/** What 保存 makes a dish of: the draft of the camera, or a name alone. */
type Kept = Pick<
  Draft,
  'time' | 'day' | 'place' | 'chosen' | 'earlier' | 'inRoll'
> &
  Pick<Dish, 'id' | 'photo' | 'name'>

/**
 * 保存: the draft becomes a dish of the meal it joins, or of a new meal, at once and without a
 * connection or its area's name. The strip says so once the print has landed.
 * @param flight - How its print flies to its place.
 */
export function keep(flight: Flight | null): void {
  const { draft, taken } = records
  if (draft) keepDish({ ...draft, id: `taken-${taken}` }, flight)
}

/**
 * Opens 写真なしで記録, or 品を足す of a meal. iOS asks for the position then when it
 * has not yet, whatever meal is going on (onboarding.md "許可").
 * @param add - The meal it is added to, and whether its sheet on the strip was open.
 */
export function openWriting(add?: {
  readonly mealId: string
  readonly fromSheet?: boolean
}): void {
  const { meal, past } = records
  const to = [meal, ...past].find(
    (item) => item && mealKey(item) === add?.mealId,
  )
  updateRecords({
    open: null,
    mealSheetSettled: undefined,
    mealAdding: undefined,
    mealRemoval: undefined,
    said: null,
    carried: null,
    writing: {
      name: '',
      time: records.clock,
      day: 'today',
      to: to ?? undefined,
      fromSheet: add?.fromSheet,
    },
  })
  if (add) return
  if (records.permissions.location === 'ask')
    updateRecords({ asking: 'location', position: 'locating' })
  else locateAhead()
}

/**
 * The meal the name being written is added to by 品を足す: as it is now, or as it was when the page
 * was opened if it was taken away elsewhere meanwhile.
 * @param state - The state.
 * @returns The meal, or nothing when it goes into いまの食事 or a new one.
 */
export function writtenTo(state: Records): Meal | undefined {
  const to = state.writing?.to
  if (!to) return undefined
  const key = mealKey(to)
  return (
    [state.meal, ...state.past].find((meal) => meal && mealKey(meal) === key) ??
    to
  )
}

/** Writes the name of the dish that is not kept yet. */
export function writeName(name: string): void {
  const { writing } = records
  if (writing) updateRecords({ writing: { ...writing, name } })
}

/** Closes 写真なしで記録 without keeping the name, back to the sheet when it was opened there. */
export function closeWriting(): void {
  const { writing } = records
  updateRecords({
    writing: null,
    carried: null,
    asking: null,
    ...(writing?.fromSheet ? { open: 'meal', mealSheetSettled: true } : {}),
  })
}

/** How many names were kept: part of the next one's id. */
let named = 0

/**
 * 保存 of a name: like a shot it goes to the strip, or, by 品を足す, to the end of its meal, whose
 * page opens at it. If that meal was taken away elsewhere meanwhile, the dish stays as a meal of its
 * own, where and when that one was.
 * @param flight - How its slip flies to the strip.
 */
export function keepWriting(flight: Flight | null): void {
  const { writing, carried, meal, past, mealSelection, online } = records
  const name = nameToKeep(writing?.name)
  if (!writing || !name) return
  named += 1
  const id = `named-${named}`
  const target = writtenTo(records)
  if (!target) {
    keepDish(
      {
        id,
        name,
        time: writing.time,
        day: writing.day,
        place: shotPlace(records),
        chosen: carried?.chosen ?? false,
        earlier: writing.earlier ?? false,
        inRoll: false,
      },
      flight,
    )
    return
  }
  const kept = target === meal || past.includes(target)
  const dish: Dish = {
    id,
    name,
    // To an earlier meal, as its last dish. Alone it begins its meal, when that one began.
    // Begun during いまの食事, it was had then, even if that one is over by now.
    time: writing.to?.now
      ? writing.time
      : (target.dishes.at(kept ? 0 : -1)?.time ?? writing.time),
    sync: online ? 'sending' : 'waiting',
    inRoll: false,
  }
  const key = kept ? mealKey(target) : id
  const opened: Partial<Records> = {
    writing: null,
    mealSelection: {
      mealId: key,
      dishId: id,
      visit: (mealSelection?.visit ?? 0) + 1,
    },
  }
  if (kept)
    updateMeal(
      key,
      (item) => ({ ...item, dishes: [dish, ...item.dishes] }),
      opened,
    )
  else {
    const { day, place, area } = target
    // The meal taken away was いまの食事, and nothing took its place: this one goes on as it.
    const now = Boolean(writing.to?.now) && !writing.earlier && !meal
    const alone: Meal = { id, now, day, place, area, dishes: [dish] }
    updateRecords({
      ...opened,
      ...(now ? { meal: alone } : { past: [...past, alone] }),
    })
  }
  if (online) send(id)
  say({ kind: 'add', count: 1 })
}

/** Makes what is kept a dish, as keep says. */
function keepDish(draft: Kept, flight: Flight | null): void {
  const { meal, past, shops, online } = records
  clearTimeout(saidTimer)
  clearTimeout(photoSaidTimer)
  const joined = joinedMeal(records)
  const dish: Dish = {
    id: draft.id,
    photo: draft.photo,
    name: draft.name,
    time: draft.time,
    sync: online ? 'sending' : 'waiting',
    inRoll: draft.inRoll,
    movedMeal: joined !== null && !samePlace(joined.place, draft.place),
    newShop:
      draft.place.type === 'shop' &&
      ![...shops, ...records.recentShops].includes(draft.place.name)
        ? draft.place.name
        : undefined,
  }
  updateRecords({
    draft: null,
    writing: null,
    carried: null,
    photoSaid: null,
    trouble: null,
    storageFull: false,
    flight,
    said: 'kept',
    shops: withShop(shops, draft.place),
    recentShops: withRecent(records.recentShops, draft.place),
    past: joined || !meal ? past : [{ ...meal, now: false }, ...past],
    meal: joined
      ? { ...joined, place: draft.place, dishes: [dish, ...joined.dishes] }
      : {
          id: dish.id,
          now: !draft.earlier,
          day: draft.day,
          place: draft.place,
          locating:
            !draft.chosen &&
            draft.place.type === 'none' &&
            records.position === 'locating',
          dishes: [dish],
        },
  })
  if (online) send(dish.id)
  if (!flight) land()
}

/** The flown print has landed; iOS asks for カメラロール after it, the first time. */
export function land(): void {
  updateRecords({ flight: null })
  const { meal, permissions } = records
  if (permissions.photos === 'ask' && meal?.dishes[0]?.photo)
    updateRecords({ asking: 'photos' })
  else settleKept()
}

/**
 * Writes the photo of the dish just kept into カメラロール where allowed, and only now lets
 * 「保存しました」 run out, so that iOS's question does not use up its time. A photo カメラロール did
 * not take is told after it.
 */
function settleKept(): void {
  const { meal, permissions, rollBroken } = records
  const dish = meal?.dishes[0]
  if (!meal || !dish) return
  const wanted =
    permissions.photos === 'allowed' && dish.photo !== undefined && !dish.inRoll
  if (wanted && !rollBroken)
    updateRecords({
      meal: {
        ...meal,
        dishes: [{ ...dish, inRoll: true }, ...meal.dishes.slice(1)],
      },
    })
  const then = wanted && rollBroken ? () => say('rollFailed') : undefined
  // The strip was pressed meanwhile, and says something else already.
  if (records.said === 'kept') say('kept', then)
  else then?.()
}

/** Takes a meal out of the list and lets the most recent remaining meal take its place. */
export function removeMeal(
  key: string,
  notice: 'removed' | 'removedInRoll' = 'removed',
): void {
  const { meal, past, shops, recentShops, mealSelection, open } = records
  const target = [meal, ...past].find((item) => item && mealKey(item) === key)
  if (!target) return
  const isLatest = target === meal
  const remaining = past.filter((item) => mealKey(item) !== key)
  const next = isLatest ? (remaining[0] ?? null) : meal
  const stillNamed = (name: string) =>
    [next, ...remaining].some(
      (item) => item?.place.type === 'shop' && item.place.name === name,
    )
  const kept = (shop: string) =>
    !target.dishes.some((dish) => dish.newShop === shop) || stillNamed(shop)
  updateRecords({
    meal: next,
    past: isLatest ? remaining.slice(1) : remaining,
    mealSelection: mealSelection?.mealId === key ? null : mealSelection,
    mealRemoval: undefined,
    removing: null,
    open: isLatest && open === 'meal' ? null : open,
    mealSheetSettled: isLatest ? undefined : records.mealSheetSettled,
    shops: shops.filter(kept),
    recentShops: recentShops.filter(kept),
  })
  say(notice)
}

/** Takes one dish away, keeping the same meal and review position while other dishes remain. */
export function removeDish(id: string, reviewing = false): void {
  const meal = mealOfDish(id)
  const dish = meal?.dishes.find((item) => item.id === id)
  if (!meal || !dish) return
  const key = mealKey(meal)
  const [first, ...others] = meal.dishes.filter((item) => item.id !== id)
  if (first) {
    const newShop = first.newShop ?? dish.newShop
    updateMeal(
      key,
      (item) => ({
        ...item,
        id: key,
        dishes: [{ ...first, newShop }, ...others],
      }),
      { removing: null },
    )
    return
  }
  removeMeal(key, dish.inRoll && !reviewing ? 'removedInRoll' : 'removed')
}

/**
 * Writes the name, the memo or the 好み of a dish. From its card nothing is kept until 完了: the
 * mock writes it here at once, and dropWritten puts it back.
 * @param id - The dish.
 * @param written - What changes; an empty name or memo is none.
 */
export function writeDish(id: string, written: Written): void {
  const meal = mealOfDish(id)
  if (!meal) return
  updateMeal(mealKey(meal), (item) => ({
    ...item,
    // Once a dish of the meal has its answer, the strip does not ask about the meal any more.
    asks: written.feeling || written.declined ? undefined : item.asks,
    dishes: item.dishes.map((d) => (d.id === id ? { ...d, ...written } : d)),
  }))
}

/**
 * Drops what was changed on a dish's card.
 * @param id - The dish.
 * @param written - What it was when the card opened.
 */
export function dropWritten(id: string, written: Written): void {
  writeDish(id, {
    name: written.name,
    memo: written.memo,
    feeling: written.feeling,
    declined: written.declined,
  })
}

/**
 * Opens the 好み under a photo of the meal's sheet, unless the sheet was closed in the meantime.
 * @param id - The dish.
 */
export function openFeeling(id: string): void {
  if (records.open === 'meal' && !records.editing)
    updateRecords({ feelingOpen: id })
}

/**
 * Closes the 好み under a photo, unless another dish's was opened in the meantime.
 * @param id - The dish it was opened for.
 */
export function closeFeeling(id: string): void {
  if (records.feelingOpen === id) updateRecords({ feelingOpen: null })
}

/**
 * Sends the current fields, including any memo finalized by the card.
 * @param id - The dish.
 */
export function sendWritten(id: string): void {
  const { online } = records
  const meal = mealOfDish(id)
  if (!meal) return
  updateMeal(mealKey(meal), (item) => ({
    ...item,
    dishes: item.dishes.map((d) =>
      d.id === id
        ? {
            ...d,
            name: d.name?.trim() || undefined,
            sync: online ? 'sending' : 'waiting',
          }
        : d,
    ),
  }))
  if (online) send(id)
}
