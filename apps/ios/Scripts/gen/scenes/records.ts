import type { SamplePhoto } from '@honome/fixtures'
import type { Feeling } from '../../../../../packages/domain/src/model.ts'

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
interface PastDate {
  readonly year?: number
  readonly month: number
  readonly day: number
}

/** A fixture explicitly supplies a photo key or records the dish without a photo. */
export type DishImage =
  | { readonly photo: SamplePhoto; readonly written?: never }
  | { readonly photo?: never; readonly written: true }

/** One dish, its time and what was written of it. */
export type Dish = DishImage & {
  readonly id: string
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
export type DishPart = Written &
  DishImage & {
    readonly time: string
  }

/** What is known of the dishes one dish was made of. */
interface Pairing {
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
interface MealSelection {
  readonly mealId: string
  readonly dishId?: string
  /** Start with the paper pinned even if this is the first dish (patterns). */
  readonly pinned?: boolean
}

/** A meal keeps the same key as dishes are added or edited. */
export function mealKey(meal: Meal): string {
  return meal.id ?? meal.dishes.at(-1)?.id ?? ''
}

/** What was done in 品をまとめる・分ける or by 品を足す: told in a toast. */
export interface ArrangeStep {
  readonly kind: 'split' | 'move' | 'merge' | 'pair' | 'apart' | 'add'
  /** How many dishes were split off, moved, merged in or added. */
  readonly count: number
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
  /** Opened at iOS's alert before this is done; `merge` is with the meal before. */
  readonly confirming?: 'pair' | 'split' | 'merge'
  /** The dish the page is scrolled to. */
  readonly scrollTo?: string
  /** Already in place, without rising. */
  readonly settled?: boolean
}

/** The record state read by the days fixture generator. */
export interface Records {
  readonly meal: Meal | null
  /** The meals before it, newest first: back on the strip when the meal is taken back whole. */
  readonly past: readonly Meal[]
  readonly mealSelection: MealSelection | null
  /**
   * What is open from the 「…」 of the selected meal: its menu, 場所を変更, or the confirmation.
   */
  readonly mealRemoval?: {
    readonly mealId: string
    readonly layer: 'menu' | 'place' | 'confirm'
    readonly settled?: boolean
  }
  /** 品をまとめる・分ける, over everything. */
  readonly arranging?: ArrangeStart
  /** Number of photos received, newest first. Absent when all photos are here. */
  readonly photosReceived?: number
  /** The account's records are coming from the server, none here yet. */
  readonly restoring: boolean
  readonly said: 'removed' | ArrangeStep | null
  /** The dish whose 「…」 is open on the meal's sheet. */
  readonly dishMenu: string | null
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
    /** The photo just chosen on it, for a dish recorded without one. */
    readonly picked?: SamplePhoto
    /** The photo chosen on it is still coming, did not come, or is a dish already. */
    readonly refused?: 'loading' | 'failed' | 'recorded'
  }
  /** The dish whose 好み is open under its photo. */
  readonly feelingOpen: string | null
  /** The dish the sheet asks about: この品を記録から外しますか？ */
  readonly removing: string | null
  readonly open: 'meal' | 'mealPlace' | null
  /** The name of the area the camera is in. */
  readonly area: string
  /** Shops named before near here, the nearest first. */
  readonly shops: readonly string[]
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
