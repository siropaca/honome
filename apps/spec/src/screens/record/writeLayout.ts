import { bottomEdgeMin, controlMaxWidth, screenMargin } from '@honome/design'
import { buttonMinHeight } from '../../components/Buttons'
import { navRowHeight } from '../../components/NavButtons'
import { keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout, type Span } from '../../frame/screen'
import type { Box } from '../../mock/records'
import { captureLayout, placeHeight } from './captureLayout'

/**
 * Where 写真なしで記録 puts its parts, in the order of the camera: which meal at the top, the slip
 * where the photo would be, the place, 保存. The slip is as wide with the keyboard as without it,
 * so that the lines of the name do not break anew, and only as tall as what is left.
 */

/** Between the row of buttons and the slip, and between the slip and the place. */
const overSlip = 12
const underSlip = 20

/** Between the place and 保存, each a face of its own (patterns.md: 20 at least). */
const betweenAnswers = 28

/** Between 保存 and the keyboard. */
const overKeyboard = 12

/** The places on a screen. */
export interface WriteLayout {
  /** The row of the switch of the meal. */
  readonly bar: Span & { readonly top: number }
  readonly slip: Box
  /** The stretch the place and 保存 stand in. */
  readonly answers: Span
  /** From the bottom of the screen to the foot of each. */
  readonly placeFoot: number
  readonly saveFoot: number
  readonly keyboard: number
}

/**
 * The Duo opened sideways: the slip on the left page, as the photo of a dish being edited, and
 * the rest on the right one.
 */
function onPages(
  screen: ScreenLayout,
  { left, right }: { readonly left: Span; readonly right: Span },
  keyboard: number,
): WriteLayout {
  const width = Math.min(left.width - screenMargin * 2, controlMaxWidth)
  const room = screen.height - keyboard - screen.top - underSlip
  const height = Math.min(width, room)
  const saveFoot = keyboard
    ? keyboard + overKeyboard
    : Math.max(screen.bottom, bottomEdgeMin) + overKeyboard
  return {
    bar: { ...right, top: screen.top },
    slip: {
      left: left.left + (left.width - width) / 2,
      top: keyboard ? screen.top : (screen.height - height) / 2,
      width,
      height,
    },
    answers: right,
    placeFoot: saveFoot + buttonMinHeight + betweenAnswers,
    saveFoot,
    keyboard,
  }
}

/**
 * Lays the page out.
 * @param screen - The screen.
 * @param writing - Whether the keyboard is up.
 * @param placed - Whether the place is there to be changed.
 * @returns The places.
 */
export function writeLayout(
  screen: ScreenLayout,
  writing: boolean,
  placed: boolean,
): WriteLayout {
  // On the Duo opened upright all stays where it was when the keyboard goes: in the lower half the
  // place and 保存 would lie far from the slip.
  const upright = screen.fold?.axis === 'horizontal'
  const keyboard = writing || upright ? keyboardHeight(screen) : 0
  const pages = bookPages(screen)
  if (pages) return onPages(screen, pages, keyboard)
  const page: Span = { left: 0, width: contentWidth(screen) }
  const camera = captureLayout(screen)
  // The half of the Duo over its fold; nothing lies across it.
  const fold = upright && screen.fold ? screen.height - screen.fold.start : 0
  const saveFoot = keyboard ? keyboard + overKeyboard : camera.saveFoot
  const placeFoot = keyboard
    ? Math.max(
        saveFoot + buttonMinHeight + betweenAnswers,
        fold && fold + overKeyboard,
      )
    : camera.placeFoot
  const top = screen.top + navRowHeight + overSlip
  const foot = Math.max(
    (placed ? placeFoot + placeHeight : saveFoot + buttonMinHeight) + underSlip,
    fold && fold + overKeyboard,
  )
  const width = Math.min(page.width - screenMargin * 2, controlMaxWidth)
  const room = screen.height - foot - top
  const height = Math.min(width, room)
  return {
    bar: { ...page, top: screen.top },
    slip: {
      left: (page.width - width) / 2,
      // Over the keyboard right under the row; without it in the middle of its room.
      top: keyboard ? top : top + (room - height) / 2,
      width,
      height,
    },
    answers: page,
    placeFoot,
    saveFoot,
    keyboard,
  }
}
