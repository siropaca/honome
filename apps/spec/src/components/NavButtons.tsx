import type { ReactNode } from 'react'
import { View } from 'react-native'
import { contentWidth, type Span, useScreen } from '../frame/screen'
import { roundButtonSize } from './RoundButton'

/** Height of the row of round buttons at the top of a page (patterns.md "上の段"). */
export const navRowHeight = 52

/** How far the round buttons stand in from the page's sides. */
export const navInset = 16

/**
 * Where the buttons start in the side band (iPhone Duo): under the time and the battery the OS
 * shows at the band's top.
 */
const bandButtonsTop = 148

/** Between buttons stacked in the side band. */
const bandButtonGap = 12

/**
 * The buttons a page puts in the OS's navigation row, standing in the side band on the iPhone
 * Duo (closed, and open like a book), one under another from the band's top (layouts.md "右の縦
 * の帯": closing and going back first). Nothing is drawn on a screen with no band.
 */
export function BandButtons({
  children,
  after = 0,
}: {
  readonly children: ReactNode
  /** How many buttons of the page beside this one stand above these. */
  readonly after?: number
}) {
  const screen = useScreen()
  if (!screen.band) return null
  return (
    <View
      pointerEvents="box-none"
      style={{
        position: 'absolute',
        top: bandButtonsTop + after * (roundButtonSize + bandButtonGap),
        left: contentWidth(screen),
        width: screen.band,
        alignItems: 'center',
        gap: bandButtonGap,
        zIndex: 20,
      }}
    >
      {children}
    </View>
  )
}

/**
 * The row of round buttons at the top of a page: going back at the left, closing and the page's
 * own buttons at the right. On the iPhone Duo the OS moves them to the side band, so give them
 * to BandButtons there instead.
 */
export function TopButtons({
  span,
  left,
  right,
}: {
  /** The page the row stands on (the whole content area unless given). */
  readonly span?: Span
  readonly left?: ReactNode
  readonly right?: ReactNode
}) {
  const screen = useScreen()
  const page = span ?? { left: 0, width: contentWidth(screen) }
  return (
    <View
      pointerEvents="box-none"
      style={{
        position: 'absolute',
        top: screen.top,
        left: page.left,
        width: page.width,
        height: navRowHeight,
        paddingHorizontal: navInset,
        flexDirection: 'row',
        alignItems: 'center',
        justifyContent: 'space-between',
        zIndex: 20,
      }}
    >
      <View style={{ flexDirection: 'row', gap: 12 }}>{left}</View>
      <View style={{ flexDirection: 'row', gap: 12 }}>{right}</View>
    </View>
  )
}
