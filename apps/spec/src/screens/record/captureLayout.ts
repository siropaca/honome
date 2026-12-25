import { bottomEdgeMin, photo } from '@honome/design'
import type { ScreenLayout, Span } from '../../frame/screen'
import type { Box } from '../../mock/records'

/**
 * Where the camera and the preview put their parts on each screen. The view fills the screen and
 * everything floats on it, so nothing that comes or goes can change its size (作り手の指摘、
 * 2026-12-24). The two share every place, so that nothing moves as the shutter is pressed: 保存
 * comes where the shutter was.
 */

/** How far the button at the right draws in on the closed Duo, to stand clear of the camera's hole. */
const holeAside = 58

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

/** Least room between the place and 保存 for both to stand in the dark under the photo. */
const betweenMin = 24

/** Diameter of the shutter where it has the dark to itself. */
const shutterSize = 72

/** The thumb's part on the photo itself, on the closed Duo. */
const overPhoto: Thumb = {
  over: 0,
  between: 28,
  under: 8,
  shutter: shutterSize,
  drop: 4,
}

/** Where the photo starts on the Duo opened upright, as a share of the height (iOS's camera). */
const uprightTop = 0.24

/** The row of buttons on the Duo opened sideways, from the top: no clock over it. */
const bookBarTop = 16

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
    shutter: shutterSize,
    drop: 4,
  }
}

/** The camera's places on a screen. */
export interface CaptureLayout {
  /** The view, and the photo of the preview: the whole screen of a phone. */
  readonly finder: Box
  /**
   * What is recorded of it (3:4, or 4:3 on the Duo opened upright): the rest is under the dark. On
   * the closed Duo the whole view; the photo is a little wider.
   */
  readonly frame: Box
  /** Where the room under the row of buttons starts. */
  readonly clearTop: number
  /** The row of buttons over the photo. */
  readonly bar: Span & { readonly top: number }
  /** How far the button at the right of that row draws in, for the hole of the camera. */
  readonly aside: number
  /** The stretch the shutter and 保存 stand in: under the photo, or beside it. */
  readonly answers: Span
  /** The stretch the place stands in, where it is not over the shutter. */
  readonly placeSpan?: Span
  /** Size of the shutter. */
  readonly shutter: number
  /** From the bottom of the screen to the foot of the shutter. */
  readonly shutterFoot: number
  /** From the bottom of the screen to the foot of 保存. */
  readonly saveFoot: number
  /** From the bottom of the screen to the foot of the button of the place. */
  readonly placeFoot: number
  /** From the bottom of the screen to the foot of the note before the first shot, a taller one. */
  readonly noteFoot: number
  /** From the bottom of the screen to where what went wrong is told, over the foot of the photo. */
  readonly troubleFoot: number
  /** The clock gives way, as in the camera of iOS on that screen. */
  readonly clockHidden: boolean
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
): Pick<
  CaptureLayout,
  'shutter' | 'shutterFoot' | 'saveFoot' | 'placeFoot' | 'noteFoot'
> {
  const saveFoot = Math.max(screen.bottom, bottomEdgeMin) + part.under
  const shutterFoot = saveFoot + saveHeight / 2 - part.drop - part.shutter / 2
  return {
    shutter: part.shutter,
    shutterFoot,
    saveFoot,
    placeFoot: saveFoot + saveHeight + part.between,
    noteFoot: shutterFoot + part.shutter + 10,
  }
}

/**
 * The Duo opened sideways: the photo stands upright in the middle, as tall as the screen, with the
 * shutter in the dark at its right. Which meal and the place go on the photo, at its top and its
 * foot (作り手の指摘、2026-12-25).
 * @param screen - The screen.
 * @returns The places.
 */
function besidePhoto(screen: ScreenLayout): CaptureLayout {
  const { width, height } = screen
  const photoWidth = Math.round(height * photo.photoCapture)
  const side = Math.floor((width - photoWidth) / 2)
  const frame = { left: side, top: 0, width: photoWidth, height }
  const middle = height / 2
  const shutterFoot = middle - shutterSize / 2
  const placeFoot = Math.max(screen.bottom, bottomEdgeMin) + 12
  return {
    finder: frame,
    frame,
    clearTop: bookBarTop + barHeight + 4,
    bar: { left: 0, width, top: bookBarTop },
    aside: 0,
    answers: { left: side + photoWidth, width: width - side - photoWidth },
    placeSpan: { left: side, width: photoWidth },
    shutter: shutterSize,
    shutterFoot,
    saveFoot: middle - saveHeight / 2,
    placeFoot,
    noteFoot: placeFoot,
    troubleFoot: placeFoot + placeHeight,
    clockHidden: true,
  }
}

/**
 * The Duo opened upright: the photo lies on its side as wide as the screen, as the sensor does not
 * turn with it, with the buttons in the dark over and under it.
 * @param screen - The screen.
 * @returns The places.
 */
function acrossPhoto(screen: ScreenLayout): CaptureLayout {
  const { width } = screen
  const height = Math.round(width * photo.photoCapture)
  const top = Math.round(screen.height * uprightTop)
  const frame = { left: 0, top, width, height }
  const foot = screen.height - top - height
  const page: Span = { left: 0, width }
  return {
    ...thumbPlaces(
      screen,
      sharedThumb(
        foot -
          Math.max(screen.bottom, bottomEdgeMin) -
          placeHeight -
          saveHeight,
      ),
    ),
    finder: frame,
    frame,
    clearTop: top,
    bar: { ...page, top: screen.top },
    aside: 0,
    answers: page,
    troubleFoot: foot,
    clockHidden: true,
  }
}

/**
 * The Duo closed: the photo fills the screen, nearly as wide for its height as the photo is, and
 * every button goes on it.
 * @param screen - The screen.
 * @returns The places.
 */
function underButtons(screen: ScreenLayout): CaptureLayout {
  const { width, height } = screen
  const page: Span = { left: 0, width }
  const whole = { ...page, top: 0, height }
  const part = thumbPlaces(screen, overPhoto)
  return {
    ...part,
    finder: whole,
    frame: whole,
    clearTop: screen.top + barHeight + 4,
    bar: { ...page, top: screen.top },
    aside: holeAside,
    answers: page,
    troubleFoot: part.placeFoot + placeHeight,
    clockHidden: true,
  }
}

/**
 * A phone with a home button: the row of buttons in the clock's place, the photo right under it
 * and the shutter in the dark that is left, too low for the place as well, which stands on the
 * foot of the photo as iOS's zoom does.
 * @param screen - The screen.
 * @param height - Height of the photo.
 * @returns The places.
 */
function shortScreen(screen: ScreenLayout, height: number): CaptureLayout {
  const page: Span = { left: 0, width: screen.width }
  const foot = screen.height - barHeight - height
  const placeFoot = foot + 12
  return {
    finder: { ...page, top: 0, height: screen.height },
    frame: { ...page, top: barHeight, height },
    clearTop: barHeight,
    bar: { ...page, top: 0 },
    aside: 0,
    answers: page,
    shutter: shutterSize,
    shutterFoot: Math.round((foot - shutterSize) / 2),
    saveFoot: Math.round((foot - saveHeight) / 2),
    placeFoot,
    noteFoot: placeFoot,
    troubleFoot: placeFoot + placeHeight,
    clockHidden: true,
  }
}

/**
 * Lays the camera out, on each screen as the camera of iOS stands on it at 4:3 (作り手の指摘、
 * 2026-12-25). On a phone the view is the whole screen; what is recorded is 3:4 as wide as the
 * screen, with the buttons in the dark over and under it.
 * @param screen - The screen.
 * @returns The places.
 */
export function captureLayout(screen: ScreenLayout): CaptureLayout {
  if (screen.fold?.axis === 'vertical') return besidePhoto(screen)
  if (screen.fold) return acrossPhoto(screen)
  if (screen.band) return underButtons(screen)
  const page: Span = { left: 0, width: screen.width }
  const height = page.width / photo.photoCapture
  const start = screen.top + barFoot + barGap
  const measures = sharedThumb(
    screen.height -
      Math.max(screen.bottom, bottomEdgeMin) -
      start -
      height -
      placeHeight -
      saveHeight,
  )
  if (measures.between < betweenMin) return shortScreen(screen, height)
  const part = thumbPlaces(screen, measures)
  const top = Math.round(
    screen.height - part.placeFoot - placeHeight - measures.over - height,
  )
  return {
    ...part,
    finder: { ...page, top: 0, height: screen.height },
    frame: { ...page, top, height },
    clearTop: screen.top + barHeight + 4,
    bar: { ...page, top: screen.top },
    aside: 0,
    answers: page,
    troubleFoot: screen.height - top - height,
    clockHidden: false,
  }
}

/**
 * Where the whole image stands as it covers the view, cut at the view's edges: the kept shot
 * flies from there, so that it does not jump as it leaves.
 * @param layout - The camera's places.
 * @returns The image's box.
 */
export function imageOver({ finder, frame }: CaptureLayout): Box {
  const ratio =
    frame.width > frame.height ? 1 / photo.photoCapture : photo.photoCapture
  const width = Math.max(finder.width, finder.height * ratio)
  const height = width / ratio
  return {
    left: finder.left + (finder.width - width) / 2,
    top: finder.top + (finder.height - height) / 2,
    width,
    height,
  }
}
