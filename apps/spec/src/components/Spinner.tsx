import { useEffect, useRef } from 'react'
import { Animated, Easing, View } from 'react-native'
import { useTheme } from '../theme/theme'

/** How many bars the wheel has, as iOS draws its own. */
const bars = 8

/** One turn of the wheel, in ms. */
const turnMs = 1000

/**
 * A stand-in for the OS's activity indicator (SwiftUI ProgressView): eight bars round a wheel,
 * fading from dark to light, turning. With Reduce Motion it stands still, so a screen opened
 * with motion reduced is settled. Decoration: the words beside it say what is going on.
 */
export function Spinner({ size = 20 }: { readonly size?: number }) {
  const { colors, reduceMotion } = useTheme()
  const turn = useRef(new Animated.Value(0)).current
  useEffect(() => {
    if (reduceMotion) return
    const loop = Animated.loop(
      Animated.timing(turn, {
        toValue: 1,
        duration: turnMs,
        easing: Easing.linear,
        useNativeDriver: false,
      }),
    )
    loop.start()
    return () => loop.stop()
  }, [reduceMotion, turn])
  const rotate = turn.interpolate({
    inputRange: [0, 1],
    outputRange: ['0deg', '360deg'],
  })
  const barWidth = Math.max(2, size / 9)
  const barHeight = size * 0.28
  return (
    <Animated.View
      style={{ width: size, height: size, transform: [{ rotate }] }}
    >
      {Array.from({ length: bars }, (_, i) => (
        <View
          // biome-ignore lint/suspicious/noArrayIndexKey: the bars never move
          key={i}
          style={{
            position: 'absolute',
            left: (size - barWidth) / 2,
            top: 0,
            width: barWidth,
            height: size,
            alignItems: 'center',
            transform: [{ rotate: `${(360 / bars) * i}deg` }],
          }}
        >
          <View
            style={{
              width: barWidth,
              height: barHeight,
              borderRadius: barWidth / 2,
              backgroundColor: colors.inkSecondary,
              opacity: 1 - (i / bars) * 0.75,
            }}
          />
        </View>
      ))}
    </Animated.View>
  )
}
