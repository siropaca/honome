import { quietMotion } from '@honome/design'
import { useEffect, useRef } from 'react'
import { Animated, Easing, View } from 'react-native'
import { useTheme } from '../theme/theme'

/** Size of the iOS switch, in points. */
const track = { width: 51, height: 31, thumb: 27, inset: 2 } as const

/**
 * A stand-in for the OS's switch: its thumb slides, and its track turns ink when on, as a pressed
 * stamp does (gold stays for the camera, selection and links). The row it stands in takes the
 * press.
 */
export function Toggle({ value }: { readonly value: boolean }) {
  const { colors, reduceMotion } = useTheme()
  const x = useRef(new Animated.Value(value ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(x, {
      toValue: value ? 1 : 0,
      duration: reduceMotion ? 0 : quietMotion.slideMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [value, reduceMotion, x])
  return (
    <View
      style={{
        width: track.width,
        height: track.height,
        borderRadius: track.height / 2,
        backgroundColor: value ? colors.ink : colors.rule,
      }}
    >
      <Animated.View
        style={{
          position: 'absolute',
          top: track.inset,
          left: x.interpolate({
            inputRange: [0, 1],
            outputRange: [track.inset, track.width - track.thumb - track.inset],
          }),
          width: track.thumb,
          height: track.thumb,
          borderRadius: track.thumb / 2,
          backgroundColor: value ? colors.paper : '#FFFFFF',
          boxShadow: '0 2px 6px rgba(0,0,0,0.18)',
        }}
      />
    </View>
  )
}
