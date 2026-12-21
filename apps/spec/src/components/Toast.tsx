import { copy } from '@honome/copy'
import {
  quietMotion,
  reducedMotionFadeMs,
  screenMargin,
  textStyles,
} from '@honome/design'
import { useEffect, useRef, useState } from 'react'
import { Animated, Easing, Pressable, View } from 'react-native'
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

/** The × mark, a little smaller than a mark beside body text, as it sits by the subhead. */
const closeMark = 18

/**
 * Whether a notice is still up: it comes up each time there is a notice, and stays until it is
 * closed. While nothing is to be said (signing in again, the OS's alert, Google's page), what was
 * closed is forgotten, so the next notice comes up even when it says the same.
 * @param text - What is said, or undefined when nothing is.
 * @returns Whether the notice is shown, and what closes it.
 */
export function useToast(
  text: string | undefined,
): readonly [boolean, () => void] {
  const [closed, setClosed] = useState<string>()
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
 * A notice at the top of the page (トースト): what just happened to signing in, in the glass of
 * the control layer (patterns.md "操作の層と紙面の層"), just under the status bar, as wide as the
 * buttons at the foot. It does not close by itself (作り手の指摘、2026-12-21): it stays until ×
 * is pressed, or signing in goes on. It hides nothing that is read: the page's words move down
 * under it (useRoomUnderToast), and over ようこそ's films the title gives way to it. It comes down
 * a little as it fades in, and only fades in with Reduce Motion. Read out once as it comes,
 * without taking focus; × is read 「知らせを閉じる」. It says only what happened, without the
 * address being signed in (作り手の指摘、2026-12-21).
 */
export function Toast({
  text,
  page,
  onClose,
  onBottom,
}: {
  readonly text: string
  /** The page it stands over (a book's right page). */
  readonly page: { readonly left: number; readonly width: number }
  readonly onClose: () => void
  /** Told where it ends, from the top of the screen, once laid out. */
  readonly onBottom?: (bottom: number) => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const { reduceMotion, textSize } = useTheme()
  const readable = useReadableWidth()
  const shown = useRef(new Animated.Value(0)).current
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
      onLayout={(e) =>
        onBottom?.(screen.top + toastGap + e.nativeEvent.layout.height)
      }
      style={{
        position: 'absolute',
        top: screen.top + toastGap,
        left: page.left,
        width: page.width,
        alignItems: 'center',
        opacity: shown,
        transform: [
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
        style={{
          width,
          borderRadius: toastRadius,
          flexDirection: 'row',
          alignItems: 'flex-start',
        }}
      >
        <View
          accessibilityLiveRegion="polite"
          style={{
            flex: 1,
            paddingVertical: s('space3'),
            paddingLeft: s('space4'),
          }}
        >
          <Text variant="subhead">{text}</Text>
        </View>
        <Pressable
          onPress={onClose}
          accessibilityRole="button"
          accessibilityLabel={copy.signIn.closeNotice}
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
