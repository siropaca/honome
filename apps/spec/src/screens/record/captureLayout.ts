import { bottomEdgeMin, photo, pressGap, space } from '@honome/design'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout, type Span } from '../../frame/screen'
import type { Box } from '../../mock/records'

/**
 * Where the camera and the preview put their parts on each screen. The view fills the screen and
 * everything floats on it, so nothing that comes or goes can change its size (作り手の指摘、
 * 2026-12-24). The two share every place, so that nothing moves as the shutter is pressed: 保存
 * comes where the shutter was.
 */

/** How much the button at the right draws in on the closed Duo, to clear the camera's hole. */
const holeAside = 16

/** The row of buttons: its height, the foot of the round buttons in it, and the room under them. */
const barHeight = 52
const barFoot = 48
const barGap = 12

/** Height of the button of the place, over the shutter. */
export const placeHeight = 44

/** Height of 保存. */
const saveHeight = 52

/**
 * The thumb's part, under what is recorded: the room over the place, between the place and 保存,
 * and under 保存 down to the home indicator's.
 */
interface Thumb {
  readonly over: number
  readonly between: number
  readonly under: number
  readonly shutter: number
  /** How far the shutter's middle is under 保存's: it is taller, and keeps clear of the place. */
  readonly drop: number
}

/** Least room between the place and 保存, on a screen tall enough for the buttons over the photo. */
const betweenMin = 24

/** On a short screen, where the 3:4 frame would otherwise run under the buttons. */
const tightThumb: Thumb = {
  over: 14,
  between: 20,
  under: 8,
  shutter: 64,
  drop: 0,
}

/**
 * The thumb's part sharing out a height: as much over the place as under it, so that it stands
 * balanced in the dark (作り手の指摘、2026-12-25), and half of that under 保存, where the home
 * indicator has room of its own.
 * @param left - What is left of the height beside the place and 保存.
 * @returns Its measures.
 */
function sharedThumb(left: number): Thumb {
  const room = Math.floor(left * 0.4)
  return {
    over: room,
    between: room,
    under: left - room * 2,
    shutter: 72,
    drop: 4,
  }
}

/** The camera's places on a screen. */
export interface CaptureLayout {
  /** The view, and the photo of the preview: the whole screen of a phone. */
  readonly finder: Box
  /** What is recorded of it (3:4): the rest is under the dark. */
  readonly frame: Box
  /** Where the room under the row of buttons starts. */
  readonly clearTop: number
  /** The row of buttons over the photo. */
  readonly bar: Span & { readonly top: number }
  /** How far the button at the right of that row draws in, for the hole of the camera. */
  readonly aside: number
  /** What the thumb reaches: over the photo, or on the page facing it on the Duo opened. */
  readonly answers: Box
  /** Size of the shutter. */
  readonly shutter: number
  /** From the bottom of the screen to the foot of the shutter. */
  readonly shutterFoot: number
  /** From the bottom of the screen to the foot of 保存. */
  readonly saveFoot: number
  /** From the bottom of the screen to the foot of the button of the place. */
  readonly placeFoot: number
  /** The Duo opened: the page of answers also shows the meal being taken down. */
  readonly spread: boolean
}

/**
 * Places the thumb's part from the bottom of the screen.
 * @param screen - The screen.
 * @param part - Its measures.
 * @returns The feet of the shutter, 保存 and the place, from the bottom.
 */
function thumbPlaces(
  screen: ScreenLayout,
  part: Thumb,
): Pick<CaptureLayout, 'shutter' | 'shutterFoot' | 'saveFoot' | 'placeFoot'> {
  const saveFoot = Math.max(screen.bottom, bottomEdgeMin) + part.under
  return {
    shutter: part.shutter,
    shutterFoot: saveFoot + saveHeight / 2 - part.drop - part.shutter / 2,
    saveFoot,
    placeFoot: saveFoot + saveHeight + part.between,
  }
}

/**
 * Lays the camera out. On a phone the view is the whole screen; what is recorded is 3:4 as wide
 * as the screen, from under the row of buttons down to the place. On a short screen the thumb's part
 * draws together and the buttons go on the photo. On the iPhone Duo opened, what is
 * looked at and what is answered face each other over the fold: left and right as a book, above
 * and below held upright.
 * @param screen - The screen.
 * @returns The places.
 */
export function captureLayout(screen: ScreenLayout): CaptureLayout {
  const clearTop = screen.top + barHeight + 4
  const roomy = thumbPlaces(screen, sharedThumb(space[pressGap] * 2.5))
  const book = bookPages(screen)
  if (book) {
    const height = book.left.width / photo.photoCapture
    const top = Math.max(0, screen.height - space.space3 - height)
    return {
      ...roomy,
      finder: { ...book.left, top: 0, height: screen.height },
      frame: { ...book.left, top, height },
      clearTop,
      bar: { ...book.left, top: screen.top },
      aside: 0,
      answers: { ...book.right, top: 0, height: screen.height },
      spread: true,
    }
  }
  // On the closed Duo the photo stands in the middle, as in the camera of iOS there.
  const page: Span = {
    left: (screen.width - contentWidth(screen)) / 2,
    width: contentWidth(screen),
  }
  if (screen.fold) {
    const height = screen.fold.start
    const width = Math.round(height * photo.photoCapture)
    const start = screen.fold.start + screen.fold.width
    const finder = { left: (page.width - width) / 2, top: 0, width, height }
    return {
      ...roomy,
      finder,
      frame: finder,
      clearTop,
      bar: { ...page, top: screen.top },
      aside: 0,
      answers: { ...page, top: start, height: screen.height - start },
      spread: true,
    }
  }
  const height = page.width / photo.photoCapture
  // The buttons stand in the dark over the photo, as in the camera of iOS at 4:3 (作り手の指摘、
  // 2026-12-25). Where the screen is too short for that, they go on the photo.
  const start = screen.top + barFoot + barGap
  const shared = sharedThumb(
    screen.height -
      Math.max(screen.bottom, bottomEdgeMin) -
      start -
      height -
      placeHeight -
      saveHeight,
  )
  const measures = shared.between >= betweenMin ? shared : tightThumb
  const part = thumbPlaces(screen, measures)
  const top = Math.max(
    0,
    Math.round(
      screen.height - part.placeFoot - placeHeight - measures.over - height,
    ),
  )
  const whole = { ...page, top: 0, height: screen.height }
  return {
    ...part,
    finder: whole,
    frame: { ...page, top, height },
    clearTop,
    bar: { ...page, top: screen.top },
    aside: screen.band ? holeAside : 0,
    answers: whole,
    spread: false,
  }
}

/**
 * Where the whole 3:4 image stands as it covers the view, cut at the view's edges: the kept shot
 * flies from there, so that it does not jump as it leaves.
 * @param finder - The view.
 * @returns The image's box.
 */
export function imageOver(finder: Box): Box {
  const width = Math.max(finder.width, finder.height * photo.photoCapture)
  const height = width / photo.photoCapture
  return {
    left: finder.left + (finder.width - width) / 2,
    top: finder.top + (finder.height - height) / 2,
    width,
    height,
  }
}
