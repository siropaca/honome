import { reducedMotionFadeMs, stripMotion } from '@honome/design'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import { Animated, Easing, View } from 'react-native'
import { useTheme } from '../theme/theme'

/**
 * The strip's words, changing over (作り手の指摘、2026-12-27): what was said fades out a little
 * upwards while what is said now comes up from a little under. Only when `what` changes: a time
 * that moves on is only written anew. With Reduce Motion they only fade.
 */
export function Swap({
  what,
  children,
}: {
  /** What the words are about. */
  readonly what: string
  readonly children: ReactNode
}) {
  const { reduceMotion } = useTheme()
  const now = useRef(new Animated.Value(1)).current
  const last = useRef({ what, children })
  const [gone, setGone] = useState<ReactNode>(null)
  useEffect(() => {
    if (last.current.what === what) {
      last.current = { what, children }
      return
    }
    setGone(last.current.children)
    last.current = { what, children }
    now.setValue(0)
    Animated.timing(now, {
      toValue: 1,
      duration: reduceMotion ? reducedMotionFadeMs : stripMotion.swapMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start(({ finished }) => {
      if (finished) setGone(null)
    })
  }, [what, children, now, reduceMotion])
  const rise = reduceMotion ? 0 : stripMotion.rise
  return (
    <View style={{ flex: 1, minWidth: 0 }}>
      <Animated.View
        style={{
          opacity: now,
          transform: [
            {
              translateY: now.interpolate({
                inputRange: [0, 1],
                outputRange: [rise, 0],
              }),
            },
          ],
        }}
      >
        {children}
      </Animated.View>
      {gone ? (
        <Animated.View
          pointerEvents="none"
          style={{
            position: 'absolute',
            top: 0,
            right: 0,
            bottom: 0,
            left: 0,
            justifyContent: 'center',
            opacity: now.interpolate({
              inputRange: [0, 1],
              outputRange: [1, 0],
            }),
            transform: [
              {
                translateY: now.interpolate({
                  inputRange: [0, 1],
                  outputRange: [0, -rise],
                }),
              },
            ],
          }}
        >
          {gone}
        </Animated.View>
      ) : null}
    </View>
  )
}
