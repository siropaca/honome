import { reducedMotionFadeMs, sheetMotion } from '@honome/design'
import { useCallback, useEffect, useRef } from 'react'
import { Animated, Easing } from 'react-native'
import { useTheme } from '../theme/theme'

/**
 * How every sheet comes and goes (作り手の指摘、2026-12-27): it rises from the bottom edge and goes
 * back down to it, and what is dimmed behind it fades with it. It is taken away only when it is
 * down. With Reduce Motion it only fades.
 * @param onClose - Takes the sheet away.
 * @param ms - How long it takes each way, for the ones that are faster than a sheet.
 * @returns How far it is up (0 to 1), its style, and what sends it down.
 */
export function useSheetMotion(
  onClose: (() => void) | undefined,
  ms: { readonly openMs: number; readonly closeMs: number } = sheetMotion,
) {
  const { openMs, closeMs } = ms
  const { reduceMotion } = useTheme()
  const up = useRef(new Animated.Value(0)).current
  const close = useRef(onClose)
  close.current = onClose
  const leaving = useRef(false)
  useEffect(() => {
    Animated.timing(up, {
      toValue: 1,
      duration: reduceMotion ? reducedMotionFadeMs : openMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [up, reduceMotion, openMs])
  const leave = useCallback(
    (then?: () => void) => {
      if (leaving.current) return
      leaving.current = true
      Animated.timing(up, {
        toValue: 0,
        duration: reduceMotion ? reducedMotionFadeMs : closeMs,
        easing: Easing.out(Easing.cubic),
        useNativeDriver: false,
      }).start(() => (then ?? close.current)?.())
    },
    [up, reduceMotion, closeMs],
  )
  const travel = {
    translateY: up.interpolate({
      inputRange: [0, 1],
      outputRange: ['100%', '0%'],
    }),
  }
  return { up, travel: reduceMotion ? undefined : travel, leave }
}
