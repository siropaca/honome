import { createContext, useContext } from 'react'
import type { Fold } from './devices'

/**
 * The screen the app is laid out on, in points: the device's in the desk view and in the shots,
 * the browser's own on a phone. Every part of the app places itself from this, not from the
 * window, so the same app can be drawn on any device at once (the desk view, the gallery).
 */
export interface ScreenLayout {
  readonly width: number
  readonly height: number
  /** Safe area at the top and the bottom. */
  readonly top: number
  readonly bottom: number
  /**
   * Width of the band at the right edge where the OS puts the bars (iPhone Duo, closed, and
   * open like a book). The page gets the rest.
   */
  readonly band?: number
  /** The fold that crosses the screen (iPhone Duo, open). */
  readonly fold?: Fold
}

/** A stretch of the screen from left to right. */
export interface Span {
  readonly left: number
  readonly width: number
}

/** The camera's hole on the closed Duo, in points, as measured on the phone. */
export const cameraHole = { left: 400, top: 26, width: 38, height: 77 } as const

/** Before a device is chosen: the 393×852 iPhone. */
const fallback: ScreenLayout = { width: 393, height: 852, top: 59, bottom: 34 }

export const ScreenContext = createContext<ScreenLayout>(fallback)

/**
 * Reads the screen the app is laid out on.
 * @returns The screen.
 */
export function useScreen(): ScreenLayout {
  return useContext(ScreenContext)
}

/**
 * The content area: the whole screen but the side band.
 * @param screen - The screen.
 * @returns Its width.
 */
export function contentWidth(screen: ScreenLayout): number {
  return screen.width - (screen.band ?? 0)
}

/**
 * The page a tab's first page is drawn on: the content area, or, on the iPhone Duo opened like a
 * book, the left page of the spread up to the fold (layouts.md "本の形").
 * @param screen - The screen.
 * @returns The page's stretch.
 */
export function listPage(screen: ScreenLayout): Span {
  if (screen.fold?.axis === 'vertical')
    return { left: 0, width: screen.fold.start }
  return { left: 0, width: contentWidth(screen) }
}
