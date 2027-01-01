import {
  type ColorName,
  type IconElement,
  type IconName,
  iconStroke,
  icons,
  noGroupMark,
} from '@honome/design'
import Svg, { Circle, Path, Rect } from 'react-native-svg'
import { useTheme } from '../theme/theme'

/** Props of Icon. */
export interface IconProps {
  readonly name: IconName
  readonly size?: number
  readonly color?: ColorName
  /**
   * A color outside the paper's tokens, for the OS's own controls the mock stands in for (the
   * tab bar). Wins over color.
   */
  readonly tint?: string
}

/**
 * An icon, drawn from its SVG in packages/design (the same thin lines as the SF Symbol the iOS
 * app uses).
 */
export function Icon({ name, size = 22, color = 'ink', tint }: IconProps) {
  const { colors } = useTheme()
  return (
    <Drawing
      elements={icons[name].elements}
      size={size}
      color={tint ?? colors[color]}
    />
  )
}

/**
 * A dish under its lid: what stands for a dish recorded without a photo, whose kind is not known
 * (direction.md "写真のない品の札").
 */
export function NoKindMark({ size }: { readonly size: number }) {
  const { colors } = useTheme()
  return <Drawing elements={noGroupMark} size={size} color={colors.ink} />
}

/** Draws the elements of an icon on its 24 grid. */
function Drawing({
  elements,
  size,
  color: paintColor,
}: {
  readonly elements: readonly IconElement[]
  readonly size: number
  readonly color: string
}) {
  return (
    <Svg width={size} height={size} viewBox="0 0 24 24">
      {elements.map((e, i) => {
        const paint = e.fill
          ? { fill: paintColor }
          : {
              fill: 'none',
              stroke: paintColor,
              strokeWidth: e.w ?? iconStroke,
              strokeLinecap: 'round' as const,
              strokeLinejoin: 'round' as const,
            }
        const key = `${e.el}-${i}`
        if (e.el === 'path') return <Path key={key} d={e.d} {...paint} />
        if (e.el === 'circle')
          return <Circle key={key} cx={e.cx} cy={e.cy} r={e.r} {...paint} />
        return (
          <Rect
            key={key}
            x={e.x}
            y={e.y}
            width={e.width}
            height={e.height}
            rx={e.rx}
            {...paint}
          />
        )
      })}
    </Svg>
  )
}
