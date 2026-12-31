import {
  quietMotion,
  reducedMotionFadeMs,
  screenMargin,
  textStyles,
  toastMs,
} from '@honome/design'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Animated, Easing, PanResponder, Pressable, View } from 'react-native'
import { useScreen } from '../frame/screen'
import { tokenScale } from '../theme/textSize'
import { useSpace, useTheme } from '../theme/theme'
import { controlMaxWidth } from './Buttons'
import { Glass } from './Glass'
import { Icon } from './Icon'
import { useReadableWidth } from './measure'
import { Text } from './Text'

/** Under the top safe area (the status bar, the Dynamic Island), as iOS leaves room over a banner. */
const toastGap = 8

/** The toast's corner: half the height of a one-line toast, so one line reads as a capsule. */
const toastRadius = 22

/** The place that takes a press on ×, around the mark (HIG: 44pt). */
const closeSize = 44

/** A finger that has moved up this far is putting the toast away, not pressing ×. */
const swipeSlop = 6

/** Let go this far up, the toast closes; short of it, it comes back. */
const swipeDistance = 24

/** Let go while moving up this fast (points a millisecond), it closes however short the way. */
const swipeSpeed = 0.3

/** Once let go, it goes on up this far as it closes. */
const swipeAway = 80

/** The × mark, a little smaller than a mark beside body text, as it sits by the subhead. */
const closeMark = 18

/** How tall a toast of one line is, whatever the text size. */
export function useToastLine(): number {
  const s = useSpace()
  const { textSize } = useTheme()
  return (
    s('space3') * 2 +
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  )
}

/**
 * Whether a notice is still up: it comes up each time there is a notice, and stays until it is
 * closed. While nothing is to be said (signing in again, the OS's alert, Google's page), what was
 * closed is forgotten, so the next notice comes up even when it says the same.
 * @param text - What is said, or undefined when nothing is.
 * @param passing - It tells that something went well, and closes by itself after a while.
 * @returns Whether the notice is shown, and what closes it.
 */
export function useToast(
  text: string | undefined,
  passing = false,
): readonly [boolean, () => void] {
  const [closed, setClosed] = useState<string>()
  useEffect(() => {
    if (text === undefined || !passing) return
    const timer = setTimeout(() => setClosed(text), toastMs)
    return () => clearTimeout(timer)
  }, [text, passing])
  useEffect(() => {
    if (text === undefined) setClosed(undefined)
  }, [text])
  return [text !== undefined && closed !== text, () => setClosed(text)]
}

/**
 * How far a page's words move down so that a toast at the top hides none of them: none while
 * there is no toast, or while the words start under it anyway. They move with the toast as it
 * comes and goes.
 * @param bottom - Where the toast ends, from the top of the screen, while it is up.
 * @param top - Where the page's words start without it.
 * @returns The room to set over the words.
 */
export function useRoomUnderToast(
  bottom: number | undefined,
  top: number,
): Animated.Value {
  const s = useSpace()
  const { reduceMotion } = useTheme()
  const room =
    bottom === undefined ? 0 : Math.max(0, bottom + s('space5') - top)
  const value = useRef(new Animated.Value(room)).current
  useEffect(() => {
    Animated.timing(value, {
      toValue: room,
      duration: reduceMotion ? 0 : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [value, room, reduceMotion])
  return value
}

/**
 * Putting the toast away with a finger, as iOS's own banners are: it follows the finger up (never
 * down), and closes when let go far or fast enough; otherwise it comes back.
 * @param onClose - Closes the toast.
 * @returns How far it is moved, and the handlers to set on it.
 */
function useSwipeUp(onClose: () => void) {
  const { reduceMotion } = useTheme()
  const lift = useRef(new Animated.Value(0)).current
  const close = useRef(onClose)
  close.current = onClose
  const handlers = useMemo(() => {
    const comeBack = () =>
      Animated.timing(lift, {
        toValue: 0,
        duration: reduceMotion ? 0 : quietMotion.enterMs,
        easing: Easing.out(Easing.cubic),
        useNativeDriver: false,
      }).start()
    return PanResponder.create({
      onMoveShouldSetPanResponderCapture: (_, g) =>
        g.dy < -swipeSlop && Math.abs(g.dy) > Math.abs(g.dx),
      onPanResponderMove: (_, g) => lift.setValue(Math.min(0, g.dy)),
      onPanResponderRelease: (_, g) => {
        if (g.dy > -swipeDistance && g.vy > -swipeSpeed) comeBack()
        else if (reduceMotion) close.current()
        else
          Animated.timing(lift, {
            toValue: Math.min(0, g.dy) - swipeAway,
            duration: quietMotion.enterMs / 2,
            easing: Easing.out(Easing.cubic),
            useNativeDriver: false,
          }).start(() => close.current())
      },
      onPanResponderTerminate: comeBack,
    }).panHandlers
  }, [lift, reduceMotion])
  return { lift, handlers }
}

/**
 * A notice at the top of the page (トースト): what just happened, in the glass of
 * the control layer (patterns.md "操作の層と紙面の層"), just under the status bar, as wide as the
 * buttons at the foot. What went wrong does not close by itself (作り手の指摘、2026-12-21): it
 * stays until × is pressed, it is swiped up (作り手の指摘、2026-12-24), or signing in goes on. What
 * went well closes by itself (作り手の指摘、2026-12-27; useToast). The page's words move down
 * under it (useRoomUnderToast), and over ようこそ's films the title gives way to it. It comes down
 * a little as it fades in, and only fades in with Reduce Motion.
 * On a page that signs in it says only what happened, without the address (作り手の指摘、2026-12-21).
 */
export function Toast({
  text,
  page,
  under,
  onClose,
  onBottom,
}: {
  readonly text: string
  /** The page it stands over (a book's right page). */
  readonly page: { readonly left: number; readonly width: number }
  /** Where what it must leave in reach ends: × and ✓ of a sheet. The status bar unless given. */
  readonly under?: number
  readonly onClose: () => void
  /** Told where it ends, from the top of the screen, once laid out. */
  readonly onBottom?: (bottom: number) => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const { reduceMotion, textSize } = useTheme()
  const readable = useReadableWidth()
  const shown = useRef(new Animated.Value(0)).current
  const { lift, handlers } = useSwipeUp(onClose)
  const top = (under ?? screen.top) + toastGap
  useEffect(() => {
    Animated.timing(shown, {
      toValue: 1,
      duration: reduceMotion ? reducedMotionFadeMs : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [shown, reduceMotion])
  // × stands on the middle of the first line, whatever the text size.
  const firstLine =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  const width = Math.min(
    page.width - screenMargin * 2,
    readable ?? Infinity,
    controlMaxWidth,
  )
  return (
    <Animated.View
      pointerEvents="box-none"
      onLayout={(e) => onBottom?.(top + e.nativeEvent.layout.height)}
      style={{
        position: 'absolute',
        top,
        left: page.left,
        width: page.width,
        alignItems: 'center',
        // Over the sheets, under the OS's alerts.
        zIndex: 49,
        opacity: shown,
        transform: [
          { translateY: lift },
          {
            translateY: reduceMotion
              ? 0
              : shown.interpolate({
                  inputRange: [0, 1],
                  outputRange: [-quietMotion.enterRise, 0],
                }),
          },
        ],
      }}
    >
      <Glass
        {...handlers}
        style={[
          {
            width,
            borderRadius: toastRadius,
            flexDirection: 'row',
            alignItems: 'flex-start',
          },
          // On the web, the finger moves the toast instead of the page.
          { touchAction: 'none', userSelect: 'none' } as object,
        ]}
      >
        <View
          style={{
            flex: 1,
            paddingVertical: s('space3'),
            paddingLeft: s('space4'),
          }}
        >
          <Text variant="subhead">{text}</Text>
        </View>
        <Pressable
          role="button"
          onPress={onClose}
          style={{
            width: closeSize,
            height: closeSize,
            marginTop: s('space3') + firstLine / 2 - closeSize / 2,
            marginRight: s('space1'),
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <Icon name="close" size={closeMark} color="inkSecondary" />
        </Pressable>
      </Glass>
    </Animated.View>
  )
}
