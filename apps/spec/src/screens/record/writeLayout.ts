import {
  bottomEdgeMin,
  controlMaxWidth,
  screenMargin,
  space,
} from '@honome/design'
import { navRowHeight } from '../../components/NavButtons'
import { keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout, type Span } from '../../frame/screen'

/**
 * Where the record form puts its parts (recording.md "記録の入力"). One dish or many, with a photo
 * or without, it is the same page: what it holds scrolls from the top, under the row of which
 * meal, and its foot stays over the keyboard. Nothing in it moves as the keyboard comes and goes.
 */

/**
 * Between the row of which meal and the line of the place under it: the glass over it has a shadow
 * of its own, and closer the two read as one crowded row (作り手の指摘、2027-01-01).
 */
const overPlace = space.space4

/** Over the dish on the facing page, which has no row of its own. */
const overFacing = space.space1

/** Between what is pressed at the foot and the edge under it: the keyboard, the screen's end. */
const overKeyboard = 12
const overEdge = 4

/** The places on a screen. */
export interface WriteLayout {
  /** The page of the meal and its dishes. */
  readonly page: Span
  /** Opened as a book, the page of the dish chosen on the other one (layouts.md "本の形"). */
  readonly facing?: Span
  /** The page the foot is on. */
  readonly foot: Span
  /** Where a page begins: under the row of which meal, and on the facing page, which has none. */
  readonly pageTop: number
  readonly facingTop: number
  /** From the bottom of the screen to the foot's last button, and to where a page ends without it. */
  readonly footBottom: number
  readonly keyboard: number
}

/**
 * The column on a page: its margins, and no wider than a button grows.
 * @param page - The page.
 * @returns The column, in the middle of the page.
 */
export function column(page: Span): Span {
  const width = Math.min(page.width - screenMargin * 2, controlMaxWidth)
  return { left: page.left + (page.width - width) / 2, width }
}

/**
 * Lays the page out.
 * @param screen - The screen.
 * @param writing - Whether the keyboard is up.
 * @returns The places.
 */
export function writeLayout(
  screen: ScreenLayout,
  writing: boolean,
): WriteLayout {
  const keyboard = writing ? keyboardHeight(screen) : 0
  const pages = bookPages(screen)
  const page = pages?.left ?? { left: 0, width: contentWidth(screen) }
  return {
    page,
    facing: pages?.right,
    foot: pages?.right ?? page,
    pageTop: screen.top + navRowHeight + overPlace,
    facingTop: screen.top + overFacing,
    footBottom: keyboard
      ? keyboard + overKeyboard
      : Math.max(screen.bottom, bottomEdgeMin) + overEdge,
    keyboard,
  }
}
