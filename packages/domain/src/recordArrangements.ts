import type { FeelingAnswer, ItemEdit } from './itemEdits.ts'
import { type MealMemoEdit, resolveMealMemo } from './mealMemos.ts'
import { type RecordPlaceDecision, winningPlace } from './recordRules.ts'

interface OperationOrder {
  readonly op: string
  readonly changedAt: number
}

interface ArrangeBase extends OperationOrder {
  readonly owner: string
  readonly kind: 'arrange'
  readonly from: string
  readonly itemId: string
}

type PairOperation = ArrangeBase & {
  readonly action: 'pair'
  readonly items: readonly string[]
  readonly nameOp: string | null
  readonly feelingOp: string | null
}

export type ArrangeOperation =
  | PairOperation
  | (ArrangeBase & {
      readonly action: 'split'
      readonly to: string
      readonly items: readonly string[]
      readonly pending: string | null
    })
  | (ArrangeBase & {
      readonly action: 'move'
      readonly to: string
      readonly items: readonly string[]
    })
  | (ArrangeBase & {
      readonly action: 'merge'
      readonly other: string
      readonly earlier: string
    })
  | (ArrangeBase & {
      readonly action: 'apart'
      readonly items: readonly string[]
    })

export interface ArrangementSave {
  readonly itemId: string
  readonly mealId: string
  readonly photoId: string
  readonly atMs: number
  readonly offsetMinutes: number | null
}

export interface ArrangementItemEdit extends ItemEdit {
  readonly itemId: string
  readonly pairOp?: string | null
}

interface ArrangementMealMemo extends OperationOrder {
  readonly mealId: string
  readonly memo: { readonly value: string | null }
}

/** Validated records for one owner, with times normalized to UTC milliseconds. */
export interface RecordArrangementInput {
  readonly saves: readonly ArrangementSave[]
  readonly arrangements: readonly ArrangeOperation[]
  readonly edits: readonly ArrangementItemEdit[]
  readonly removals: readonly { readonly itemId: string }[]
  readonly mealMemos?: readonly ArrangementMealMemo[]
  readonly places?: readonly RecordPlaceDecision[]
}

export interface ArrangedDish {
  readonly itemId: string
  readonly mealId: string
  readonly atMs: number
  readonly offsetMinutes: number | null
  readonly pairOp: string | null
  readonly photos: readonly Pick<ArrangementSave, 'itemId' | 'photoId'>[]
  readonly name: string | null
  readonly nameOp: string | null
  readonly feeling: FeelingAnswer | null
  readonly feelingOp: string | null
  readonly memo: string | null
}

export interface ArrangedMeal {
  readonly mealId: string
  /** Source IDs in the order in which their current memos are displayed. */
  readonly sourceMealIds: readonly string[]
  readonly memo: string | null
  readonly placeId: string | null
}

export interface RecordArrangement {
  /** Absorbed meal IDs and their final destinations, including meals that are currently empty. */
  readonly mealTargets: Readonly<Partial<Record<string, string>>>
  readonly meals: readonly ArrangedMeal[]
  readonly dishes: readonly ArrangedDish[]
}

function compareIds(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

function compareOperations(a: OperationOrder, b: OperationOrder): number {
  return a.changedAt - b.changedAt || compareIds(a.op, b.op)
}

type CaptureOrder = Pick<ArrangementSave, 'itemId' | 'atMs'>

function compareCaptures(a: CaptureOrder, b: CaptureOrder): number {
  return a.atMs - b.atMs || compareIds(a.itemId, b.itemId)
}

/** Lists distinct displayed names and the default item when there is no choice to make. */
export function pairNameChoices(
  dishes: readonly Pick<ArrangedDish, 'itemId' | 'atMs' | 'name' | 'nameOp'>[],
) {
  const ordered = [...dishes].sort(compareCaptures)
  const names = new Set<string>()
  const choices = []
  for (const { itemId, name, nameOp } of ordered) {
    if (!name || names.has(name)) continue
    names.add(name)
    choices.push({ itemId, name, nameOp })
  }
  return {
    choices,
    defaultItemId:
      choices.length > 1
        ? null
        : (choices[0]?.itemId ?? ordered[0]?.itemId ?? null),
  }
}

interface PhotoGroup {
  readonly items: readonly string[]
  readonly pair: PairOperation | null
  /** The distinct displayed groups joined by this pair operation. */
  readonly previous: readonly PhotoGroup[]
}

function singleGroup(itemId: string): PhotoGroup {
  return { items: [itemId], pair: null, previous: [] }
}

function applyPhotoGrouping(
  operation: PairOperation | Extract<ArrangeOperation, { action: 'apart' }>,
  groups: Map<string, PhotoGroup>,
): void {
  const selected = new Set(operation.items)
  const affected = new Set<PhotoGroup>()
  for (const id of selected) {
    const group = groups.get(id)
    if (group) affected.add(group)
  }
  if (operation.action === 'pair') {
    const previous = [...affected]
    const items = previous.flatMap((group) => group.items)
    const group = { items, pair: operation, previous }
    for (const id of items) groups.set(id, group)
    return
  }
  for (const group of affected) {
    const remaining = {
      ...group,
      items: group.items.filter((id) => !selected.has(id)),
    }
    for (const id of remaining.items) groups.set(id, remaining)
    for (const id of group.items) {
      if (selected.has(id)) groups.set(id, singleGroup(id))
    }
  }
}

function appendByKey<T>(map: Map<string, T[]>, key: string, value: T): void {
  const entries = map.get(key)
  if (entries) entries.push(value)
  else map.set(key, [value])
}

interface GroupEdits {
  readonly byItem: ReadonlyMap<string, ArrangementItemEdit[]>
  readonly byPair: ReadonlyMap<string, ArrangementItemEdit[]>
  readonly byOp: ReadonlyMap<string, ArrangementItemEdit>
}

type Field = 'name' | 'feeling' | 'memo'

function collectGroupEdits(edits: readonly ArrangementItemEdit[]): GroupEdits {
  const byItem = new Map<string, ArrangementItemEdit[]>()
  const byPair = new Map<string, ArrangementItemEdit[]>()
  const byOp = new Map<string, ArrangementItemEdit>()
  for (const edit of [...edits].sort((a, b) => compareOperations(b, a))) {
    byOp.set(edit.op, edit)
    appendByKey(byItem, edit.itemId, edit)
    if (edit.pairOp != null) appendByKey(byPair, edit.pairOp, edit)
  }
  return { byItem, byPair, byOp }
}

function originalField(edits: GroupEdits, itemId: string, field: Field) {
  return edits.byItem.get(itemId)?.find((edit) => edit[field] !== undefined)
}

function selectedField(
  edits: GroupEdits,
  items: ReadonlySet<string>,
  op: string | null,
  field: 'name' | 'feeling',
) {
  const edit = op === null ? undefined : edits.byOp.get(op)
  if (edit && items.has(edit.itemId) && edit[field]?.value != null) return edit
}

function pairField(
  edits: GroupEdits,
  items: ReadonlySet<string>,
  pair: PairOperation,
  field: Field,
  before?: OperationOrder,
) {
  return edits.byPair
    .get(pair.op)
    ?.find(
      (edit) =>
        edit[field] !== undefined &&
        items.has(edit.itemId) &&
        (before === undefined || compareOperations(edit, before) < 0),
    )
}

function joinMemos(
  memos: readonly (string | null | undefined)[],
): string | null {
  return memos.filter((memo) => memo != null && memo !== '').join('\n') || null
}

function groupMemo(
  group: PhotoGroup,
  first: ArrangementSave,
  photos: readonly ArrangementSave[],
  edits: GroupEdits,
): string | null {
  interface MemoPart {
    readonly group: PhotoGroup
    /** The first surviving photo, in capture order. */
    readonly first: ArrangementSave
    readonly photos: readonly ArrangementSave[]
    readonly before?: PairOperation
  }

  const pending: MemoPart[] = [{ group, first, photos }]
  const memos = []
  let part = pending.pop()
  while (part) {
    const { group, first, photos, before } = part
    const pair = group.pair
    if (photos.length === 1 || !pair) {
      // A former group with one surviving member reads as an original item.
      memos.push(originalField(edits, first.itemId, 'memo')?.memo?.value)
    } else {
      const live = new Map(photos.map((photo) => [photo.itemId, photo]))
      const replacement = pairField(
        edits,
        new Set(live.keys()),
        pair,
        'memo',
        before,
      )
      if (replacement?.memo) {
        memos.push(replacement.memo.value)
      } else {
        const previousParts = group.previous.flatMap((previous): MemoPart[] => {
          const photos = previous.items
            .map((id) => live.get(id))
            .filter((photo) => photo !== undefined)
            .sort(compareCaptures)
          const [first] = photos
          return first ? [{ group: previous, first, photos, before: pair }] : []
        })
        // Read each old displayed group once, in the order of its first surviving photo.
        pending.push(
          ...previousParts.sort((a, b) => compareCaptures(b.first, a.first)),
        )
      }
    }
    part = pending.pop()
  }
  return joinMemos(memos)
}

function dishFields(
  first: ArrangementSave,
  photos: readonly ArrangementSave[],
  group: PhotoGroup,
  edits: GroupEdits,
): Pick<ArrangedDish, 'name' | 'nameOp' | 'feeling' | 'feelingOp' | 'memo'> {
  const pair = photos.length > 1 ? group.pair : null
  let name = originalField(edits, first.itemId, 'name')
  let feeling = originalField(edits, first.itemId, 'feeling')
  let memo = originalField(edits, first.itemId, 'memo')?.memo?.value ?? null
  if (pair) {
    const items = new Set(photos.map((photo) => photo.itemId))
    const chosenName =
      selectedField(edits, items, pair.nameOp, 'name') ??
      photos
        .map((photo) => originalField(edits, photo.itemId, 'name'))
        .find((edit) => edit?.name?.value != null)
    name = pairField(edits, items, pair, 'name') ?? chosenName
    const namedItemFeeling = originalField(
      edits,
      chosenName?.itemId ?? first.itemId,
      'feeling',
    )
    feeling =
      pairField(edits, items, pair, 'feeling') ??
      selectedField(edits, items, pair.feelingOp, 'feeling') ??
      (namedItemFeeling?.feeling?.value != null
        ? namedItemFeeling
        : undefined) ??
      photos
        .map((photo) => originalField(edits, photo.itemId, 'feeling'))
        .find((edit) => edit?.feeling?.value != null)
    memo = groupMemo(group, first, photos, edits)
  }
  return {
    name: name?.name?.value ?? null,
    nameOp: name?.op ?? null,
    feeling: feeling?.feeling?.value ?? null,
    feelingOp: feeling?.op ?? null,
    memo,
  }
}

interface MealSources {
  readonly memoOrder: readonly string[]
  readonly placeOrder: readonly string[]
}

function mealSources(id: string): MealSources {
  return { memoOrder: [id], placeOrder: [id] }
}

/** Replays arrangement operations and resolves the visible records without modifying their sources. */
export function resolveRecordArrangements(
  input: RecordArrangementInput,
): RecordArrangement {
  const saves = new Map(input.saves.map((save) => [save.itemId, save]))
  const memberships = new Map(
    input.saves.map((save) => [save.itemId, save.mealId]),
  )
  const groups = new Map(
    input.saves.map((save) => [save.itemId, singleGroup(save.itemId)]),
  )
  const links = new Map<string, string>()
  const sources = new Map<string, MealSources>()

  function target(id: string): string {
    let root = id
    let next = links.get(root)
    while (next !== undefined) {
      root = next
      next = links.get(root)
    }
    // Once linked, an absorbed ID never becomes a root again.
    if (root !== id) links.set(id, root)
    return root
  }

  const operations = new Map(
    input.arrangements.map((operation) => [operation.op, operation]),
  )
  for (const operation of [...operations.values()].sort(compareOperations)) {
    switch (operation.action) {
      case 'merge': {
        const retained = target(operation.from)
        const absorbed = target(operation.other)
        if (retained === absorbed) break
        const retainedSources = sources.get(retained) ?? mealSources(retained)
        const absorbedSources = sources.get(absorbed) ?? mealSources(absorbed)
        const [earlier, later] =
          target(operation.earlier) === retained
            ? [retainedSources, absorbedSources]
            : [absorbedSources, retainedSources]
        links.set(absorbed, retained)
        sources.delete(absorbed)
        sources.set(retained, {
          memoOrder: [...earlier.memoOrder, ...later.memoOrder],
          placeOrder: [
            ...retainedSources.placeOrder,
            ...absorbedSources.placeOrder,
          ],
        })
        break
      }
      case 'split':
      case 'move':
        for (const id of operation.items) memberships.set(id, operation.to)
        break
      case 'apart':
        for (const id of operation.items) memberships.set(id, operation.from)
        applyPhotoGrouping(operation, groups)
        break
      case 'pair':
        applyPhotoGrouping(operation, groups)
    }
  }

  const removed = new Set(input.removals.map((remove) => remove.itemId))
  const edits = collectGroupEdits(input.edits)
  const seen = new Set<PhotoGroup>()
  const dishes: ArrangedDish[] = []
  const liveMeals = new Set<string>()
  for (const item of [...saves.values()].sort(compareCaptures)) {
    if (removed.has(item.itemId)) continue
    const group = groups.get(item.itemId)
    if (!group || seen.has(group)) continue
    seen.add(group)

    const photos = group.items
      .filter((id) => !removed.has(id))
      .map((id) => saves.get(id))
      .filter((photo) => photo !== undefined)
      .sort(compareCaptures)
    const mealId = target(memberships.get(item.itemId) ?? item.mealId)
    liveMeals.add(mealId)
    dishes.push({
      itemId: item.itemId,
      mealId,
      atMs: item.atMs,
      offsetMinutes: item.offsetMinutes,
      pairOp: photos.length > 1 ? (group.pair?.op ?? null) : null,
      photos: photos.map(({ itemId, photoId }) => ({ itemId, photoId })),
      ...dishFields(item, photos, group, edits),
    })
  }

  const memos = new Map<string, MealMemoEdit[]>()
  for (const { mealId, memo, changedAt, op } of input.mealMemos ?? []) {
    appendByKey(memos, mealId, { op, changedAt, value: memo.value })
  }
  const placeDecisions = input.places ?? []
  const placesByMeal = new Map<string, RecordPlaceDecision[]>()
  const placesById = new Map(
    placeDecisions.map((decision) => [decision.id, decision]),
  )
  for (const decision of placeDecisions) {
    appendByKey(placesByMeal, decision.mealId, decision)
    const parent =
      decision.previousId === null
        ? undefined
        : placesById.get(decision.previousId)
    // Keep foreign parents visible to the existing ancestry check.
    if (parent && parent.mealId !== decision.mealId)
      appendByKey(placesByMeal, decision.mealId, parent)
  }

  const meals = [...liveMeals].sort().map((mealId): ArrangedMeal => {
    const { memoOrder, placeOrder } = sources.get(mealId) ?? mealSources(mealId)
    let placeId: string | null = null
    for (const id of placeOrder) {
      placeId = winningPlace({
        mealId: id,
        decisions: placesByMeal.get(id) ?? [],
      })
      if (placeId !== null) break
    }
    return {
      mealId,
      sourceMealIds: memoOrder,
      memo: joinMemos(
        memoOrder.map((id) => resolveMealMemo(memos.get(id) ?? [])?.value),
      ),
      placeId,
    }
  })
  const mealTargets = Object.fromEntries(
    [...links.keys()].sort().map((id) => [id, target(id)]),
  )
  return { mealTargets, meals, dishes }
}
