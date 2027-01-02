import { dayId, recordDayClock } from './dates.ts'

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
  const displayed = items.filter(
    (item) => !item.removed && (item.leadId ?? item.id) === item.id,
  )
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

/** Compares each record's own local day, including the 5 AM boundary. */
function sameMealDay(a: RecordCapture, b: RecordCapture): boolean {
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
