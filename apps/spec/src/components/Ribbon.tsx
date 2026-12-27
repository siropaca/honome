import { screenMargin } from '@honome/design'
import { View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { useTheme } from '../theme/theme'

/** Width of the cord. */
const cordWidth = 3

/** How far the cord stands in from the page's edge at the binding. */
const cordFromBinding = 7

/** How far the cord hangs past the row's bottom, ending in a swallowtail. */
const cordTail = 10

/** Depth of the swallowtail cut at the cord's end. */
const notch = 3

/**
 * The selection ribbon (しおりの紐, a design name never shown on screen): on the left page of a
 * spread, the row the right page has open gets a thin ink cord at its fold-side end, as a
 * bookmark's ribbon lies by the binding (layouts.md "本の形"). Ink, never gold. Place it as the
 * last child of the row.
 */
export function SelectionRibbon({
  edge = screenMargin,
}: {
  /** From the row's right end to the page's edge at the binding. */
  readonly edge?: number
}) {
  const { colors } = useTheme()
  return (
    <View
      pointerEvents="none"
      style={{
        position: 'absolute',
        top: -4,
        bottom: -cordTail,
        right: -(edge - cordFromBinding),
        width: cordWidth,
      }}
    >
      <View style={{ flex: 1, backgroundColor: colors.ink }} />
      <Svg
        width={cordWidth}
        height={notch + 1}
        viewBox={`0 0 ${cordWidth} ${notch + 1}`}
      >
        <Path
          d={`M0 0H${cordWidth}V${notch + 1}L${cordWidth / 2} 1L0 ${notch + 1}Z`}
          fill={colors.ink}
        />
      </Svg>
    </View>
  )
}
