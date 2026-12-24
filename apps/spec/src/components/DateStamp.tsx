import {
  dateStampNameY,
  dateStampText,
  press,
  reducedMotionFadeMs,
  type StampTextSpec,
  stampGeometry,
  stampStroke,
} from '@honome/design'
import { useEffect, useRef } from 'react'
import { Animated, Easing } from 'react-native'
import Svg, { Circle, G, Path, Text as SvgText } from 'react-native-svg'
import { fontOf, useTheme } from '../theme/theme'

/** The date of the mock's day, as a stamp prints it (stampDate). */
const stampedDate = '26.12.24'

/** How far the stamp leans, as a hand presses it. */
const lean = -4

/** One centered line of the stamp. */
function Line({
  y,
  spec,
  children,
}: {
  readonly y: number
  readonly spec: StampTextSpec
  readonly children: string
}) {
  const { colors, platform } = useTheme()
  return (
    <SvgText
      x={0}
      y={y}
      textAnchor="middle"
      fontFamily={fontOf(spec.font, platform).fontFamily}
      fontWeight={spec.weight}
      fontSize={spec.size}
      letterSpacing={spec.letterSpacing}
      fill={colors.ink}
    >
      {children}
    </SvgText>
  )
}

/**
 * The ink date stamp pressed into the strip as a dish is kept (direction.md "アルバムの作法"): it
 * comes down onto the paper and the ink spreads; with Reduce Motion it fades in. Decoration:
 * the words beside it say 「保存しました」.
 */
export function DateStamp({ size }: { readonly size: number }) {
  const { colors, reduceMotion } = useTheme()
  const v = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(v, {
      toValue: 1,
      duration: reduceMotion
        ? reducedMotionFadeMs
        : press.descendMs + press.spreadMs,
      easing: Easing.linear,
      useNativeDriver: false,
    }).start()
  }, [v, reduceMotion])
  const touch = press.descendMs / (press.descendMs + press.spreadMs)
  const g = stampGeometry.circle
  const outer = g.outer.type === 'circle' ? g.outer.r : 0
  const inner = g.inner.type === 'circle' ? g.inner.r : 0
  return (
    <Animated.View
      style={{
        width: size,
        height: size,
        opacity: v.interpolate({
          inputRange: [0, touch, 1],
          outputRange: [0, 0.8, 1],
        }),
        transform: [
          {
            scale: v.interpolate({
              inputRange: [0, touch, 1],
              outputRange: [press.fromScale.ink, press.touchScale, 1],
            }),
          },
        ],
      }}
    >
      <Svg width={size} height={size} viewBox="-50 -50 100 100" aria-hidden>
        <G rotation={lean}>
          <Circle
            r={outer}
            fill="none"
            stroke={colors.ink}
            strokeWidth={stampStroke.outer}
          />
          <Circle
            r={inner}
            fill="none"
            stroke={colors.ink}
            strokeWidth={stampStroke.inner}
          />
          <Path
            d={`M${-g.bandHalf} ${-g.band}H${g.bandHalf}M${-g.bandHalf} ${g.band}H${g.bandHalf}`}
            stroke={colors.ink}
            strokeWidth={stampStroke.inner}
          />
          <Line y={g.topY} spec={dateStampText.date}>
            {stampedDate}
          </Line>
          <Line y={dateStampNameY} spec={dateStampText.name}>
            HONOME
          </Line>
          <Line y={g.bottomY - 1} spec={dateStampText.bottom}>
            ほのめ
          </Line>
        </G>
      </Svg>
    </Animated.View>
  )
}
