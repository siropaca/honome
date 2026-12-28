import { copy } from '@honome/copy'
import {
  daysText,
  emWidth,
  screenMargin,
  space,
  withAlpha,
} from '@honome/design'
import { Platform, View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { listPage, useScreen } from '../../frame/screen'
import { stripFrame } from '../../shell/barLayout'
import { useTheme } from '../../theme/theme'

/** The pen stroke from the note to the ＋, looping once on its way, and where its point lands. */
const arrow = {
  width: 96,
  height: 72,
  tip: { x: 84, y: 68 },
  start: { x: 10, y: 14 },
  line: 'M11.2 13.4 C23.3 13.5 39.3 21.2 49.4 29.8 C54.4 34 56.8 39.8 52.4 42 C48.5 44 43.9 41.7 44.7 37.4 C45.2 34.5 47 31.9 49.4 29.8 C54.9 25 63.6 26.2 69.5 30 C78.9 36.1 84.2 48.6 84 68',
  head: 'M77.3 61.8 C79.6 63.4 81.8 66.2 84 68 C85.8 65.6 87.6 62.7 89.5 61.1',
  stroke: 1.4,
} as const

/** How far the point of the arrow stops above the strip. */
const tipGap = 5

/**
 * The hand the note is written in. The mock uses Klee where macOS has it; the font the iOS app
 * carries is chosen in the stage's tech step.
 */
const hand = Platform.OS === 'web' ? 'Klee, "Klee One", cursive' : undefined

/**
 * Before the first record: a note written by hand over the ＋, with an arrow curling down to it
 * (作り手の指摘、2026-12-28). It stands on the strip, over the faint sample, and takes no press.
 */
export function StartHere() {
  const screen = useScreen()
  const { colors } = useTheme()
  const strip = stripFrame(screen)
  const plus = strip.left + strip.width - strip.height / 2
  const left = plus - arrow.tip.x
  const right = bookPages(screen)?.right
  const page = right ?? listPage(screen)
  // Where the point stands, from the bottom edge: the paper goes on under the bars.
  const tip = strip.bottom + strip.height + tipGap
  const text = daysText.handNote
  // The note grows with the text size as long as its longer line stays whole beside the arrow.
  const room = left + arrow.start.x - page.left - screenMargin - space.space2
  const letters = Math.max(
    ...copy.days.startHere.split('\n').map((part) => emWidth(part)),
  )
  return (
    <View
      pointerEvents="none"
      style={[
        {
          position: 'absolute',
          left: page.left,
          width: page.width,
          bottom: 0,
          paddingTop: space.space10,
          paddingBottom: tip + arrow.tip.y - arrow.height + arrow.start.y,
        },
        // The sample ends under the note; the right page of the book has nothing under it.
        right
          ? null
          : ({
              backgroundImage: `linear-gradient(${withAlpha(colors.paper, 0)}, ${colors.paper} ${space.space10}px)`,
            } as object),
      ]}
    >
      <Text
        variant={text}
        maxScale={room / (letters * text.size)}
        style={{
          fontFamily: hand,
          alignSelf: 'flex-end',
          marginRight: page.left + page.width - left - arrow.start.x,
          paddingRight: space.space2,
          paddingLeft: screenMargin,
          marginBottom: arrow.height - arrow.start.y * 2 - text.lineHeight,
        }}
      >
        {copy.days.startHere}
      </Text>
      <Svg
        width={arrow.width}
        height={arrow.height}
        viewBox={`0 0 ${arrow.width} ${arrow.height}`}
        style={{
          position: 'absolute',
          left: left - page.left,
          bottom: tip + arrow.tip.y - arrow.height,
        }}
      >
        {[arrow.line, arrow.head].map((d) => (
          <Path
            key={d}
            d={d}
            fill="none"
            stroke={colors.ink}
            strokeWidth={arrow.stroke}
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        ))}
      </Svg>
    </View>
  )
}
