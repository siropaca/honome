import { bottomEdgeMin, photo, pressGap, space } from '@honome/design'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout, type Span } from '../../frame/screen'
import type { Box } from '../../mock/records'

/**
 * Where the camera and the preview put their parts on each screen. The two share one frame for
 * the photo, so that the shot does not move as the preview takes over, and one place for the
 * thumb: 保存 comes where the shutter was.
 */

/** Height of the row of buttons over the photo. */
const barHeight = 52

/** Room between that row and a 3:4 finder under it. */
const barGap = 8

/** Size of the shutter. */
export const shutterSize = 78

/** Room under the shutter, above the bottom edge. */
const shutterRoom = 20

/** Height of the line for the place: right under the photo it belongs to, away from 保存. */
const placeHeight = 56

/** Half of 保存, whose middle stands on the shutter's. */
export const saveHalf = 26

/** Least room between the photo and what stands under it. */
const answersGap = 12

/** The camera's places on a screen. */
export interface CaptureLayout {
  /** The finder, and the photo of the preview. */
  readonly finder: Box
  /** Where the top corner marks go: under the row of buttons on the photo. */
  readonly cornerTop: number
  /** The row of buttons over the photo. */
  readonly bar: Span & { readonly top: number }
  /** The page of what is answered: under the finder, or facing it on the Duo opened. */
  readonly answers: Box
  /** From the bottom of the screen to the middle of the shutter and of 保存. */
  readonly thumb: number
  /** The Duo opened: the page of answers also shows the meal being taken down. */
  readonly spread: boolean
}

/**
 * Lays the camera out. On a phone the finder is as wide as the screen, from its top to where a
 * 3:4 finder under the buttons would end; on a short screen its foot moves up, to leave the
 * thumb its room (layouts.md). On the iPhone Duo opened, what is looked at and what is answered
 * face each other over the fold: left and right as a book, above and below held upright.
 * @param screen - The screen.
 * @param need - Height of the place's line and 保存 where large text makes them taller than the
 *   room kept for them: the photo gives way.
 * @returns The places.
 */
export function captureLayout(screen: ScreenLayout, need = 0): CaptureLayout {
  const edge = Math.max(screen.bottom, bottomEdgeMin)
  const thumb = edge + shutterRoom + shutterSize / 2
  const cornerTop = screen.top + barHeight + 10
  const book = bookPages(screen)
  if (book) {
    return {
      finder: { ...book.left, top: 0, height: screen.height },
      cornerTop,
      bar: { ...book.left, top: screen.top },
      answers: { ...book.right, top: 0, height: screen.height },
      thumb,
      spread: true,
    }
  }
  const page: Span = { left: 0, width: contentWidth(screen) }
  if (screen.fold) {
    const height = screen.fold.start
    const width = Math.round(height * photo.photoCapture)
    const start = screen.fold.start + screen.fold.width
    return {
      finder: { left: (page.width - width) / 2, top: 0, width, height },
      cornerTop,
      bar: { ...page, top: screen.top },
      answers: { ...page, top: start, height: screen.height - start },
      thumb,
      spread: true,
    }
  }
  const whole = page.width / photo.photoCapture
  const foot = Math.max(
    thumb + saveHalf + space[pressGap] + placeHeight,
    need > 0 ? thumb - saveHalf + need + answersGap : 0,
  )
  const height = Math.min(
    screen.top + barHeight + barGap + whole,
    screen.height - foot,
  )
  return {
    finder: { ...page, top: 0, height },
    cornerTop,
    bar: { ...page, top: screen.top },
    answers: { ...page, top: height, height: screen.height - height },
    thumb,
    spread: false,
  }
}
