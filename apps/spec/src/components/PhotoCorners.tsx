import type { IconName } from '@honome/design'
import { View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { useTheme } from '../theme/theme'
import { Icon } from './Icon'

/**
 * Draws the four corner marks of a frame, as the paper corners that hold a print in an album.
 * @param width - Width of the frame.
 * @param height - Height of the frame.
 * @param arm - Length of each arm.
 * @param inset - How far they stay in: at the top, and at the other three sides.
 * @returns The path.
 */
export function cornersPath(
  width: number,
  height: number,
  arm: number,
  inset: { readonly top: number; readonly side: number },
): string {
  const l = inset.side
  const t = inset.top
  const r = width - inset.side
  const b = height - inset.side
  return [
    `M${l} ${t + arm}V${t}H${l + arm}`,
    `M${r - arm} ${t}H${r}V${t + arm}`,
    `M${r} ${b - arm}V${b}H${r - arm}`,
    `M${l + arm} ${b}H${l}V${b - arm}`,
  ].join('')
}

/**
 * An empty place a photo goes into: four photo corners and a symbol (direction.md: no dotted
 * boxes).
 */
export function EmptyPlace({
  size,
  icon,
}: {
  readonly size: number
  readonly icon: IconName
}) {
  const { colors } = useTheme()
  return (
    <View
      style={{
        width: size,
        height: size,
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <Svg
        width={size}
        height={size}
        style={{ position: 'absolute' }}
        aria-hidden
      >
        <Path
          d={cornersPath(size, size, Math.round(size * 0.17), {
            top: 1,
            side: 1,
          })}
          stroke={colors.inkPlaceholder}
          strokeWidth={1.25}
          fill="none"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </Svg>
      <Icon name={icon} size={Math.round(size * 0.3)} color="inkSecondary" />
    </View>
  )
}
