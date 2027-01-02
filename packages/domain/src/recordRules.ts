import { dayId, recordDayClock, recordLocalTimeMs } from './dates.ts'

/** Version persisted with the displayed membership. */
export const mealRule = 4

const mealGapMs = 3 * 60 * 60 * 1000

/** Position and uncertainty in meters. */
export interface RecordPosition {
  readonly lat: number
  readonly lon: number
  readonly accuracyM: number | null
}

/** Capture instant, recorded offset, and optional position. */
export interface RecordCapture {
  readonly atMs: number
  readonly offsetMinutes: number | null
  readonly wallTime?: string | null
  readonly position: RecordPosition | null
}

/** Stable ordering fields from the operation that created a dish. */
export interface RecordedItemOrder {
  readonly id: string
  readonly atMs: number
  readonly savedAtMs: number
  readonly originalSha256: string | null
}

/** A record projected from its current membership. */
export interface MealItem extends RecordCapture, RecordedItemOrder {
  readonly mealId: string
  readonly leadId?: string
  readonly removed: boolean
  readonly countsAsLatest: boolean
  readonly basis?: string
}

type MealAnchor = Pick<MealItem, 'id' | 'atMs' | 'mealId' | 'countsAsLatest'>
type MealClock = Pick<RecordCapture, 'atMs' | 'offsetMinutes' | 'wallTime'>

/** Compares strings by UTF-16 code units. */
function compareText(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

/** Compares capture instants and then canonical item IDs. */
function compareItems(a: MealAnchor, b: MealAnchor): number {
  return a.atMs - b.atMs || compareText(a.id, b.id)
}

/** Orders dishes by their creation operation, with photo-free dishes first for tied times. */
export function firstRecordedItem<T extends RecordedItemOrder>(
  items: readonly T[],
): T | null {
  let first: T | null = null
  for (const item of items) {
    if (!first || compareRecordedItems(item, first) < 0) first = item
  }
  return first
}

/** Breaks ties using the original bytes before using the item ID. */
function compareRecordedItems(
  a: RecordedItemOrder,
  b: RecordedItemOrder,
): number {
  return (
    a.savedAtMs - b.savedAtMs ||
    a.atMs - b.atMs ||
    compareText(a.originalSha256 ?? '', b.originalSha256 ?? '') ||
    compareText(a.id, b.id)
  )
}

/** Derives the membership flag when projecting a record that predates the flag. */
export function countsAsLatestFromClockSource(clockSource?: string): boolean {
  return clockSource !== 'meal'
}

/** Checks whether a dish can be saved with its photo links or canonical name. */
export function isRecordable(input: {
  readonly photoCount: number
  readonly name: string | null
}): boolean {
  return input.photoCount > 0 || !!input.name?.trim()
}

/** Compares meals by their latest ordinary item, falling back to additions in each meal. */
export function latestMealItem<T extends MealAnchor>(
  items: readonly T[],
): T | null {
  const latestByMeal = new Map<string, T>()
  for (const item of items) {
    const latest = latestByMeal.get(item.mealId)
    if (
      !latest ||
      (item.countsAsLatest === latest.countsAsLatest
        ? compareItems(item, latest) > 0
        : item.countsAsLatest)
    )
      latestByMeal.set(item.mealId, item)
  }
  let latest: T | null = null
  for (const item of latestByMeal.values()) {
    if (!latest || compareItems(item, latest) > 0) latest = item
  }
  return latest
}

/** Great-circle distance rounded to the nearest millimeter. */
export function distanceMm(a: RecordPosition, b: RecordPosition): number {
  const rad = Math.PI / 180
  const lat = Math.sin(((b.lat - a.lat) * rad) / 2)
  const lon = Math.sin(((b.lon - a.lon) * rad) / 2)
  const h =
    lat * lat + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * lon * lon
  return Math.round(2 * 6371000000 * Math.asin(Math.sqrt(Math.min(1, h))))
}

/** Resolves the automatic candidate at capture time or the strip's current instant. */
export function mealCandidate(input: {
  readonly capture: RecordCapture
  readonly items: readonly MealItem[]
  readonly band?: boolean
  readonly mergedMealIds?: readonly string[]
}): string | null {
  const { items, capture, band } = input
  const displayed = items.filter(isDisplayedMealItem)
  const latest = latestMealItem(
    band ? displayed : displayed.filter((item) => item.atMs <= capture.atMs),
  )
  if (
    !latest ||
    latest.atMs > capture.atMs ||
    !withinMealTime(capture.atMs, latest.atMs) ||
    !sameMealDay(capture, latest)
  )
    return null

  const meal = latest.mealId
  return band ||
    matchesMealDistance(
      capture.position,
      displayed.filter((item) => item.mealId === meal),
      input.mergedMealIds?.includes(meal) ?? false,
    )
    ? meal
    : null
}

/** Hidden group members and removed dishes cannot anchor an automatic assignment. */
function isDisplayedMealItem(item: MealItem): boolean {
  return !item.removed && (item.leadId ?? item.id) === item.id
}

/** Compares each record's own local day, including the 5 AM boundary. */
function sameMealDay(a: MealClock, b: MealClock): boolean {
  const aDay = recordDayClock(a.atMs, a.offsetMinutes, a.wallTime)?.day
  const bDay = recordDayClock(b.atMs, b.offsetMinutes, b.wallTime)?.day
  return !!aDay && !!bDay && dayId(aDay) === dayId(bDay)
}

/** Accepts either direction so a photo can also precede an existing dish. */
function withinMealTime(aMs: number, bMs: number): boolean {
  return Math.abs(aMs - bMs) <= mealGapMs
}

/** A chosen destination is not evidence of where the meal was eaten. */
function mealDistancePosition(item: MealItem): RecordPosition | null {
  return item.basis === 'chosen' ? null : item.position
}

/** Uses the first recorded dish, or any known position in a manually merged meal. */
function matchesMealDistance(
  position: RecordPosition | null,
  members: readonly MealItem[],
  merged: boolean,
): boolean {
  if (!position) return true
  if (merged) {
    const known = members
      .map(mealDistancePosition)
      .filter((point) => point !== null)
    return (
      !known.length ||
      known.some((point) => withinMealDistance(position, point))
    )
  }
  const first = firstRecordedItem(members)
  const origin = first && mealDistancePosition(first)
  return !origin || withinMealDistance(position, origin)
}

/** Allows the full radius for a pair whose uncertainty cannot be computed. */
function withinMealDistance(a: RecordPosition, b: RecordPosition): boolean {
  const maximumRadius = 250
  const radius =
    a.accuracyM === null || b.accuracyM === null
      ? maximumRadius
      : Math.max(75, Math.min(maximumRadius, a.accuracyM + b.accuracyM))
  const limit = Math.round(radius * 1000)
  return distanceMm(a, b) <= limit
}

/** A loaded photo with the effective clock used for assigning it to a meal. */
export interface PickedMealPhoto {
  readonly id: string
  readonly originalSha256: string
  readonly capture: RecordCapture
}

/** Recorded and draft IDs belong to separate namespaces. */
export interface PickedMealDestination {
  readonly kind: 'recorded' | 'draft'
  readonly id: string
}

export interface FixedPickedMeal {
  readonly destination: PickedMealDestination
  readonly photoIds: readonly string[]
  readonly merged?: boolean
}

export interface PickedMealConstraints {
  readonly meals?: readonly FixedPickedMeal[]
  readonly mergedMealIds?: readonly string[]
}

export interface PickedMealAssignment {
  readonly photoId: string
  readonly destination: PickedMealDestination
  readonly reason: 'fixed' | 'previous' | 'overlapping' | 'next' | 'new'
}

interface PickedMealAnchor {
  readonly capture: RecordCapture
  readonly destination: PickedMealDestination
}

interface RecordedMealRange {
  readonly items: readonly MealItem[]
  readonly start: MealItem
  readonly end: MealItem
}

/** Preserves the relative order of dishes while indexing the range of each recorded meal. */
function recordedMealRanges(
  items: readonly MealItem[],
): Map<string, RecordedMealRange> {
  const groups = new Map<string, MealItem[]>()
  for (const item of items) {
    const group = groups.get(item.mealId)
    if (group) group.push(item)
    else groups.set(item.mealId, [item])
  }
  const ranges = new Map<string, RecordedMealRange>()
  for (const [id, group] of groups) {
    const start = group[0]
    const end = group.at(-1)
    if (start && end) ranges.set(id, { items: group, start, end })
  }
  return ranges
}

/** Time proximity breaks overlap ties before the order in which the dishes were recorded. */
function compareNearbyItems(a: MealItem, b: MealItem, atMs: number): number {
  return (
    Math.abs(a.atMs - atMs) - Math.abs(b.atMs - atMs) ||
    compareRecordedItems(a, b)
  )
}

/** Projects a draft member with one save time for the whole selection. */
function draftMealItem(photo: PickedMealPhoto, mealId: string): MealItem {
  return {
    ...photo.capture,
    id: photo.id,
    originalSha256: photo.originalSha256,
    mealId,
    savedAtMs: 0,
    countsAsLatest: true,
    removed: false,
  }
}

/** Assigns loaded photos in capture order. The caller supplies unique IDs and disjoint fixed meals. */
export function assignPickedPhotos(
  items: readonly MealItem[],
  photos: readonly PickedMealPhoto[],
  fixed: PickedMealConstraints,
): PickedMealAssignment[] {
  const recorded = items.filter(isDisplayedMealItem).sort(compareItems)
  const ranges = recordedMealRanges(recorded)
  const ordered = [...photos].sort(
    (a, b) =>
      a.capture.atMs - b.capture.atMs ||
      compareText(a.originalSha256, b.originalSha256) ||
      compareText(a.id, b.id),
  )
  const photosById = new Map(photos.map((photo) => [photo.id, photo]))
  const fixedByPhoto = new Map<string, PickedMealDestination>()
  const drafts = new Map<string, MealItem[]>()
  const mergedDrafts = new Set<string>()
  const mergedRecorded = new Set(fixed.mergedMealIds)
  for (const { destination, photoIds, merged } of fixed.meals ?? []) {
    const members: MealItem[] = []
    for (const id of photoIds) {
      const photo = photosById.get(id)
      if (!photo) continue
      fixedByPhoto.set(id, destination)
      if (destination.kind === 'draft')
        members.push(draftMealItem(photo, destination.id))
    }
    if (destination.kind === 'draft' && members.length > 0) {
      drafts.set(destination.id, members)
      if (merged) mergedDrafts.add(destination.id)
    }
    if (destination.kind === 'recorded' && merged)
      mergedRecorded.add(destination.id)
  }

  /** Checks one anchor against the same day, time window, and distance as the camera. */
  function matches(capture: RecordCapture, anchor: PickedMealAnchor): boolean {
    const { destination } = anchor
    if (
      !withinMealTime(capture.atMs, anchor.capture.atMs) ||
      !sameMealDay(capture, anchor.capture)
    )
      return false
    const members =
      destination.kind === 'recorded'
        ? ranges.get(destination.id)?.items
        : drafts.get(destination.id)
    const merged =
      destination.kind === 'recorded' ? mergedRecorded : mergedDrafts
    return (
      !!members &&
      matchesMealDistance(capture.position, members, merged.has(destination.id))
    )
  }

  let previous: PickedMealAnchor | undefined
  let nextIndex = 0
  const result: PickedMealAssignment[] = []
  for (const photo of ordered) {
    const { id, capture } = photo
    let next = recorded[nextIndex]
    while (next && next.atMs <= capture.atMs) {
      if (next.countsAsLatest)
        previous = {
          capture: next,
          destination: { kind: 'recorded', id: next.mealId },
        }
      nextIndex += 1
      next = recorded[nextIndex]
    }

    const fixedDestination = fixedByPhoto.get(id)
    let destination: PickedMealDestination
    let reason: PickedMealAssignment['reason']
    if (fixedDestination) {
      destination = fixedDestination
      reason = 'fixed'
    } else if (previous && matches(capture, previous)) {
      destination = previous.destination
      reason = 'previous'
    } else {
      let overlap: MealItem | undefined
      for (const [mealId, range] of ranges) {
        if (capture.atMs < range.start.atMs || capture.atMs > range.end.atMs)
          continue
        let nearest = range.start
        for (const item of range.items) {
          if (compareNearbyItems(item, nearest, capture.atMs) < 0)
            nearest = item
        }
        if (
          (!overlap ||
            compareNearbyItems(nearest, overlap, capture.atMs) < 0) &&
          matches(capture, {
            capture: nearest,
            destination: { kind: 'recorded', id: mealId },
          })
        )
          overlap = nearest
      }
      const upcoming = next && ranges.get(next.mealId)?.start
      if (overlap) {
        destination = { kind: 'recorded', id: overlap.mealId }
        reason = 'overlapping'
      } else if (
        upcoming &&
        matches(capture, {
          capture: upcoming,
          destination: { kind: 'recorded', id: upcoming.mealId },
        })
      ) {
        destination = { kind: 'recorded', id: upcoming.mealId }
        reason = 'next'
      } else {
        let draftId = id
        while (drafts.has(draftId)) draftId += '~'
        destination = { kind: 'draft', id: draftId }
        reason = 'new'
      }
    }

    if (destination.kind === 'draft' && reason !== 'fixed') {
      const member = draftMealItem(photo, destination.id)
      const group = drafts.get(destination.id)
      if (group) group.push(member)
      else drafts.set(destination.id, [member])
    }
    result.push({ photoId: id, destination, reason })
    previous = { capture, destination }
  }
  return result
}

interface PickedClock {
  readonly atMs: number
  readonly offsetMinutes: number | null
  readonly wallTime: string | null
}

/** Clock window of the destination before any photos from this batch are added. */
export interface PickedAdditionWindow {
  readonly wasCurrent: boolean
  readonly first: PickedClock
  readonly last: PickedClock
}

export interface PickedPhotoTimeInput {
  readonly photo: {
    readonly atMs: number | null
    readonly offsetMinutes: number | null
    readonly wallTime: string | null
  }
  readonly opened: { readonly atMs: number; readonly offsetMinutes: number }
  readonly nowMs: number
  readonly currentOffsetMinutes: number
  readonly inferredOffsetMinutes?: number | null
  readonly addition?: PickedAdditionWindow
}

export interface PickedPhotoTimes {
  readonly photo: PickedPhotoTimeInput['photo'] & {
    readonly clockSource: 'exif' | 'unknown'
  }
  readonly item: PickedClock & {
    readonly clockSource: 'exif' | 'opened' | 'meal'
  }
  readonly comparisonAtMs: number
  readonly takenAtMs: number | null
  readonly countsAsLatest: boolean
}

/** Chooses the recorded and comparison clocks, retaining only observed metadata on the photo. */
export function pickedPhotoTimes(
  input: PickedPhotoTimeInput,
): PickedPhotoTimes {
  const {
    photo,
    opened,
    nowMs,
    currentOffsetMinutes,
    addition,
    inferredOffsetMinutes,
  } = input
  const localMs = recordLocalTimeMs(
    photo.atMs,
    photo.offsetMinutes,
    photo.wallTime,
  )
  const inferred =
    photo.offsetMinutes === null &&
    inferredOffsetMinutes != null &&
    localMs !== null
      ? localMs - inferredOffsetMinutes * 60_000
      : null
  const takenAtMs = localMs === null ? null : (photo.atMs ?? inferred)
  const day = recordDayClock(
    photo.atMs,
    photo.offsetMinutes,
    photo.wallTime,
  )?.day
  const today = recordDayClock(nowMs, currentOffsetMinutes)?.day
  const future =
    photo.offsetMinutes === null
      ? !!day && !!today && dayId(day) > dayId(today)
      : takenAtMs !== null && takenAtMs > nowMs
  const dateUnknown = takenAtMs === null || future
  const exif = {
    atMs: takenAtMs ?? opened.atMs,
    offsetMinutes: photo.offsetMinutes,
    wallTime: photo.wallTime,
    clockSource: 'exif',
  } as const
  const openedClock = {
    ...opened,
    wallTime: null,
    clockSource: 'opened',
  } as const
  const useAdditionFallback =
    addition &&
    (dateUnknown ||
      exif.atMs >
        (addition.wasCurrent ? nowMs : Math.min(nowMs, addition.last.atMs)) ||
      (exif.atMs < addition.first.atMs &&
        !withinMealTime(exif.atMs, addition.first.atMs)) ||
      !sameMealDay(exif, addition.first))
  let item: PickedPhotoTimes['item'] = exif
  let comparisonAtMs = exif.atMs
  if (addition && useAdditionFallback) {
    item = addition.wasCurrent
      ? openedClock
      : { ...addition.last, clockSource: 'meal' }
    comparisonAtMs = item.atMs
  } else if (dateUnknown) {
    item = openedClock
    comparisonAtMs = item.atMs
  } else if (inferred !== null && inferred > nowMs) {
    item = { ...exif, atMs: opened.atMs }
    comparisonAtMs = nowMs
  }
  return {
    photo: { ...photo, clockSource: localMs === null ? 'unknown' : 'exif' },
    item,
    comparisonAtMs,
    takenAtMs,
    countsAsLatest: addition?.wasCurrent ?? true,
  }
}

interface MealItemOrder {
  readonly id: string
  readonly atMs: number
}

export interface AddedPickedItemOrder extends MealItemOrder {
  readonly takenAtMs: number | null
  readonly selectionIndex: number
}

/** Orders one meal for display and ID issuance. New IDs follow existing IDs at the same instant. */
export function orderPickedMealItems(
  existing: readonly MealItemOrder[],
  added: readonly AddedPickedItemOrder[],
): string[] {
  const items = [
    ...existing.map((item) => ({ ...item, added: null })),
    ...added.map((item) => ({ id: item.id, atMs: item.atMs, added: item })),
  ]
  items.sort((a, b) => {
    if (a.atMs !== b.atMs) return a.atMs - b.atMs
    if (a.added && b.added) {
      return (
        (a.added.takenAtMs ?? Infinity) - (b.added.takenAtMs ?? Infinity) ||
        a.added.selectionIndex - b.added.selectionIndex ||
        compareText(a.id, b.id)
      )
    }
    if (a.added) return 1
    if (b.added) return -1
    return compareText(a.id, b.id)
  })
  return items.map((item) => item.id)
}

/** The fields that order a place decision, independent of clocks. */
export interface RecordPlaceDecision {
  readonly id: string
  readonly mealId: string
  readonly origin: 'user' | 'auto'
  readonly depth: number
  readonly previousId: string | null
  readonly seq: number | null
  readonly localOrder: number | null
}

/** Returns whether the observed ancestry is consistent, including parents that arrived late. */
function validAncestry(
  start: RecordPlaceDecision,
  decisions: ReadonlyMap<string, RecordPlaceDecision>,
): boolean {
  let decision = start
  while (decision.previousId !== null) {
    const parent = decisions.get(decision.previousId)
    if (!parent) return decision.depth > 0
    if (
      decision.mealId !== parent.mealId ||
      decision.depth !== parent.depth + 1
    )
      return false
    decision = parent
  }
  return decision.depth === (decision.origin === 'user' ? 1 : 0)
}

/** Compares confirmed decisions first, then local writes, then embedded copies. */
function compareDecisions(
  a: RecordPlaceDecision,
  b: RecordPlaceDecision,
): number {
  if (a.origin !== b.origin) return a.origin === 'user' ? -1 : 1
  if (a.depth !== b.depth) return b.depth - a.depth
  return (
    (a.seq ?? Infinity) - (b.seq ?? Infinity) ||
    (a.localOrder ?? Infinity) - (b.localOrder ?? Infinity) ||
    compareText(a.id, b.id)
  )
}

/** Picks the place decision, provisionally accepting unknown parents until they arrive. */
export function winningPlace(input: {
  readonly mealId: string
  readonly decisions: readonly RecordPlaceDecision[]
}): string | null {
  const byId = new Map(input.decisions.map((value) => [value.id, value]))
  let winner: RecordPlaceDecision | undefined
  for (const decision of input.decisions) {
    if (decision.mealId !== input.mealId || !validAncestry(decision, byId))
      continue
    if (!winner || compareDecisions(decision, winner) < 0) winner = decision
  }
  return winner?.id ?? null
}

/** Validates committed shop name input, preserving all internal UTF-16 units. */
export function shopName(input: string): string | null {
  if (
    input.includes(String.fromCharCode(0)) ||
    /[\n\r\u2028\u2029]/u.test(input)
  )
    return null
  const trimmed = input.trim()
  return trimmed.length > 0 && trimmed.length <= 256 ? trimmed : null
}

/** Returns the union for logout, or the intersection with visible items for the strip/sheet. */
export function unsentItems(input: {
  readonly operations: readonly {
    readonly itemIds: readonly string[]
    readonly acceptedSeq: number | null
  }[]
  readonly reuploadItemIds: readonly string[]
  readonly visibleItemIds: readonly string[] | null
}): string[] {
  const pending = new Set(input.reuploadItemIds)
  for (const operation of input.operations) {
    if (operation.acceptedSeq === null)
      for (const id of operation.itemIds) pending.add(id)
  }
  const visible =
    input.visibleItemIds === null ? pending : new Set(input.visibleItemIds)
  return [...pending].filter((id) => visible.has(id)).sort()
}

/** Shows the pending icon immediately offline and after eight seconds online. */
export function showsUnsent(
  firstPendingAtMs: number | null,
  nowMs: number,
  online: boolean,
): boolean {
  return (
    firstPendingAtMs !== null && (!online || nowMs - firstPendingAtMs >= 8000)
  )
}

/** A shop projected from live meals whose winning decision points to that shop. */
export interface RecordShop {
  readonly id: string
  readonly name: string
  readonly lastAtMs: number | null
  readonly registered: RecordPosition | null
  readonly lastPosition: RecordPosition | null
}

/** Filters and orders live shops, and identifies the first exact match of committed text. */
export function offeredShops(input: {
  readonly shops: readonly RecordShop[]
  readonly position: RecordPosition | null
  readonly query: string
}): { ids: string[]; exactId: string | null } {
  const query = input.query.trim()
  const matches = input.shops.flatMap((shop) => {
    if (shop.lastAtMs === null || !shop.name.includes(query)) return []
    if (!input.position) return [{ shop, last: shop.lastAtMs, distance: 0 }]
    const target = shop.registered ?? shop.lastPosition
    if (!target)
      return query
        ? [{ shop, last: shop.lastAtMs, distance: Number.MAX_SAFE_INTEGER }]
        : []
    const distance = distanceMm(input.position, target)
    const a = input.position.accuracyM
    const b = target.accuracyM
    const limit =
      a === null || b === null ? 250 : Math.max(250, Math.min(1000, a + b))
    return distance <= Math.round(limit * 1000)
      ? [{ shop, last: shop.lastAtMs, distance }]
      : []
  })
  matches.sort(
    (a, b) =>
      a.distance - b.distance ||
      b.last - a.last ||
      compareText(a.shop.id, b.shop.id),
  )
  return {
    ids: matches.map(({ shop }) => shop.id),
    exactId: matches.find(({ shop }) => shop.name === query)?.shop.id ?? null,
  }
}
