import { bottomEdgeMin, daysLayout } from '@honome/design'
import { compactMaxWidth } from '../frame/devices'
import { contentWidth, type ScreenLayout, type Span } from '../frame/screen'

/**
 * Where the OS puts the tab bar and いまの食事の帯 (the bottom accessory), as the iOS 26 tab bar
 * does on each screen (navigation.md "いまの食事の帯", ADR-0005). The mock draws stand-ins at
 * these places; the iOS app leaves them to the OS. Measured on the simulator (iOS 27.2) unless
 * said otherwise.
 */

/**
 * Height of the tab bar capsule. The OS's tab bar is this tall with symbols only as with names,
 * and has no way to make it lower, so it stands a little taller than the strip above it
 * (navigation.md "タブ", stage 0 tech).
 */
export const tabBarHeight = 62

/** Height of the strip capsule above the tab bar. */
export const stripHeight = 48

/** Gap between the strip and the tab bar. */
export const stripGap = 8

/**
 * With the bars in the side band (iPhone Duo), the strip is drawn this far in from each side of
 * the content area, in its middle: 290pt wide on the closed outer screen (382 − 92), about
 * 775pt on the open book, across both pages and the fold.
 */
const sideStripInset = 46

/** Height of the strip with the bars in the side band. */
export const sideStripHeight = 48

/** With the bars in the side band, the strip and the upright tab bar end this far up. */
const sideBarsBottom = 24

/**
 * On a page wider than any iPhone with the bars at the bottom (the Duo's inner screen held
 * upright), the tab bar is a capsule of about this width in the middle, the strip as wide.
 */
const wideBarWidth = 400

/** Width of the tab bar standing upright in the side band. */
export const sideTabBarWidth = 48

/** Height of one tab in the upright tab bar. */
export const sideTabHeight = 52

/** How far in from the screen's sides the bars at the bottom stand. */
const barSideInset = 21

/**
 * How far above the bottom edge the bars end: the iOS 26 tab bar sits 12pt into the safe area,
 * and never closer to the edge than bottomEdgeMin (phones with a home button have none).
 * @param screen - The screen.
 * @returns Points from the bottom edge.
 */
export function barsBottom(screen: ScreenLayout): number {
  return screen.band
    ? sideBarsBottom
    : Math.max(screen.bottom - 12, bottomEdgeMin)
}

/**
 * The stretch the tab bar and the strip take with the bars at the bottom: across the screen, or
 * a capsule in the middle on a screen wider than any iPhone.
 * @param width - Width of the screen.
 * @returns The span.
 */
function bottomBarSpan(width: number): Span {
  const w =
    width > compactMaxWidth
      ? Math.min(wideBarWidth, width - barSideInset * 2)
      : width - barSideInset * 2
  return { left: (width - w) / 2, width: w }
}

/** Where a capsule sits on the screen. */
export interface BarFrame extends Span {
  /** From the bottom edge to the capsule's bottom. */
  readonly bottom: number
  readonly height: number
}

/**
 * Where the strip sits: above the tab bar, or, with the bars in the side band, at the bottom of
 * the content area in its middle.
 * @param screen - The screen.
 * @returns The strip's frame.
 */
export function stripFrame(screen: ScreenLayout, compact = false): BarFrame {
  const bottom = barsBottom(screen)
  if (screen.band) {
    const content = contentWidth(screen)
    return {
      left: sideStripInset,
      width: content - sideStripInset * 2,
      bottom,
      height: sideStripHeight,
    }
  }
  const span = bottomBarSpan(screen.width)
  const inset = compact ? daysLayout.compactTab + stripGap : 0
  return {
    left: span.left + inset,
    width: span.width - inset,
    bottom: compact ? bottom : bottom + tabBarHeight + stripGap,
    height: stripHeight,
  }
}

/**
 * Where the tab bar sits: across the bottom, or standing upright at the bottom of the side band.
 * @param screen - The screen.
 * @returns The tab bar's frame.
 */
export function tabBarFrame(screen: ScreenLayout): BarFrame {
  const bottom = barsBottom(screen)
  if (screen.band) {
    return {
      left: contentWidth(screen) + (screen.band - sideTabBarWidth) / 2,
      width: sideTabBarWidth,
      bottom,
      height: sideTabHeight * 4 + 6,
    }
  }
  return { ...bottomBarSpan(screen.width), bottom, height: tabBarHeight }
}

/**
 * Room a page leaves at its bottom so the strip and the tab bar do not cover its last line.
 * @param screen - The screen.
 * @param withStrip - Whether the strip stands on the page (not in 設定).
 * @returns Points to pad.
 */
export function barsSpace(screen: ScreenLayout, withStrip = true): number {
  if (!withStrip && screen.band) return barsBottom(screen) + 16
  const strip = withStrip ? stripFrame(screen) : tabBarFrame(screen)
  return strip.bottom + strip.height + 16
}
