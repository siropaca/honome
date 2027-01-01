import { bottomEdgeMin, controlMaxWidth, screenMargin } from '@honome/design'
import { navRowHeight } from '../../components/NavButtons'
import { keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout, type Span } from '../../frame/screen'
import type { Box } from '../../mock/records'
import { captureLayout } from './captureLayout'

/**
 * Where 写真なしで記録 puts its parts, from the top: which meal, its place, the slip the name is
 * written on, and 保存 at the foot (recording.md "組み"). The slip is as wide with the keyboard as
 * without it, so that the lines of the name do not break anew, and only as tall as what is left.
 */

/** Between the row of the switch and the line of the place under it: both head the meal. */
const overPlace = 4

/** Between the head of the meal and the slip: with the line of the place, and without it. */
const underPlace = 8
const underBar = 12

/** Between the slip and 保存. */
const underSlip = 20

/** Between 保存 and the keyboard. */
const overKeyboard = 12

/** The places on a screen. */
export interface WriteLayout {
  /** The row of the switch of the meal. */
  readonly bar: Span & { readonly top: number }
  /** The line of the place, under it. */
  readonly place: Span & { readonly top: number }
  readonly slip: Box
  /** The stretch 保存 stands in. */
  readonly answers: Span
  /** From the bottom of the screen to its foot. */
  readonly saveFoot: number
  readonly keyboard: number
}

/** The widest a part is on a page, in the middle of it. */
function middle(page: Span): Span {
  const width = Math.min(page.width - screenMargin * 2, controlMaxWidth)
  return { left: page.left + (page.width - width) / 2, width }
}

/**
 * The Duo opened sideways: the head of the meal on the left page, the slip and 保存 on the right
 * one (layouts.md "記録の入力").
 */
function onPages(
  screen: ScreenLayout,
  { left, right }: { readonly left: Span; readonly right: Span },
  keyboard: number,
  saveHeight: number,
): WriteLayout {
  const span = middle(right)
  const saveFoot =
    (keyboard || Math.max(screen.bottom, bottomEdgeMin)) + overKeyboard
  const room = screen.height - screen.top - saveFoot - saveHeight - underSlip
  return {
    bar: { ...left, top: screen.top },
    place: { ...middle(left), top: screen.top + navRowHeight + overPlace },
    slip: { ...span, top: screen.top, height: Math.min(span.width, room) },
    answers: right,
    saveFoot,
    keyboard,
  }
}

/**
 * Lays the page out.
 * @param screen - The screen.
 * @param writing - Whether the keyboard is up.
 * @param placeHeight - How tall the line of the place is, or 0 where the place is the meal's.
 * @param saveHeight - How tall 保存 is: taller with large text.
 * @returns The places.
 */
export function writeLayout(
  screen: ScreenLayout,
  writing: boolean,
  placeHeight: number,
  saveHeight: number,
): WriteLayout {
  // On the Duo opened upright all stays where it was when the keyboard goes: in the lower half
  // 保存 would lie far from the slip.
  const upright = screen.fold?.axis === 'horizontal'
  const keyboard = writing || upright ? keyboardHeight(screen) : 0
  const pages = bookPages(screen)
  if (pages) return onPages(screen, pages, keyboard, saveHeight)
  const page: Span = { left: 0, width: contentWidth(screen) }
  const span = middle(page)
  // The half of the Duo over its fold; nothing lies across it.
  const fold = upright && screen.fold ? screen.height - screen.fold.start : 0
  const saveFoot = keyboard
    ? keyboard + overKeyboard
    : captureLayout(screen).saveFoot
  const foot = Math.max(
    saveFoot + saveHeight + underSlip,
    fold && fold + overKeyboard,
  )
  const barFoot = screen.top + navRowHeight
  const top = placeHeight
    ? barFoot + overPlace + placeHeight + underPlace
    : barFoot + underBar
  return {
    bar: { ...page, top: screen.top },
    place: { ...span, top: barFoot + overPlace },
    slip: {
      ...span,
      top,
      height: Math.min(span.width, screen.height - foot - top),
    },
    answers: page,
    saveFoot,
    keyboard,
  }
}
