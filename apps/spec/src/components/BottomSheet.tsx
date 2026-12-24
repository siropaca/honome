import { line, quietMotion, screenMargin } from '@honome/design'
import {
  createContext,
  type ReactNode,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import {
  Animated,
  Easing,
  PanResponder,
  Pressable,
  ScrollView,
  View,
} from 'react-native'
import { bookPages } from '../frame/pages'
import { contentWidth, type Span, useScreen } from '../frame/screen'
import { useSpace, useTheme } from '../theme/theme'
import { useFocusOnOpen } from './Behind'
import { controlMaxWidth } from './Buttons'
import { BandButtons } from './NavButtons'
import { PaperGrain } from './PaperGrain'
import { RoundButton } from './RoundButton'

/** Corner of a sheet, as iOS 26 rounds it. */
const sheetRadius = 34

/** How far below the top safe area the tallest sheet stops. */
const sheetGap = 10

/** Height of the row of the grabber, which takes the pull. */
const grabberRow = 28

/** Pulled down this far, or this fast (points a millisecond), it closes when let go. */
const pullDistance = 90
const pullSpeed = 0.5

/** Height a sheet's content has before it scrolls, the sheet at its tallest. */
const SheetRoom = createContext(0)

/**
 * The height the content of the sheet around has before it scrolls, over the sheet's own
 * buttons.
 * @returns Points.
 */
export function useSheetRoom(): number {
  return useContext(SheetRoom)
}

/**
 * Pulling a sheet down by its top to close it.
 * @param onClose - Closes it.
 * @returns How far it is pulled, and the handlers of its top.
 */
function usePull(onClose: () => void) {
  const y = useRef(new Animated.Value(0)).current
  const close = useRef(onClose)
  close.current = onClose
  const handlers = useMemo(() => {
    const comeBack = () =>
      Animated.timing(y, {
        toValue: 0,
        duration: quietMotion.enterMs,
        easing: Easing.out(Easing.cubic),
        useNativeDriver: false,
      }).start()
    return PanResponder.create({
      onStartShouldSetPanResponder: () => true,
      onPanResponderMove: (_, g) => y.setValue(Math.max(0, g.dy)),
      onPanResponderRelease: (_, g) => {
        if (g.dy > pullDistance || g.vy > pullSpeed) close.current()
        else comeBack()
      },
      onPanResponderTerminate: comeBack,
    }).panHandlers
  }, [y])
  return { y, handlers }
}

/**
 * A sheet from the bottom for a short errand (patterns.md "メニューとシート"): a grabber and no
 * ×; it closes when pulled down or when the dimmed page above it is pressed. It is as tall as
 * what it holds, up to under the clock, or as tall as `height` says; longer content scrolls
 * while its buttons (`footer`) stay at its foot. On the iPhone Duo opened like a book it is laid
 * as the right page, with × in the side band (layouts.md "本の形").
 */
export function BottomSheet({
  label,
  closeLabel,
  onClose,
  height,
  dim = true,
  footer,
  children,
}: {
  /** What it is, as read out. */
  readonly label: string
  readonly closeLabel: string
  readonly onClose: () => void
  /** A share of the screen's height, in place of as tall as its content. */
  readonly height?: number
  /** Dim the page above it. Off over a photo that is still being looked at. */
  readonly dim?: boolean
  readonly footer?: ReactNode
  readonly children: ReactNode
}) {
  const screen = useScreen()
  const { colors, appearance, reduceMotion } = useTheme()
  const s = useSpace()
  const sheet = useFocusOnOpen()
  const { y, handlers } = usePull(onClose)
  const rise = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(rise, {
      toValue: 1,
      duration: reduceMotion ? 0 : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [rise, reduceMotion])
  const page = bookPages(screen)?.right
  const span: Span = page ?? { left: 0, width: contentWidth(screen) }
  const tallest = screen.height - screen.top - sheetGap
  const fixed =
    height === undefined ? undefined : Math.min(tallest, screen.height * height)
  const bottom = Math.max(screen.bottom, 12)
  const [footerHeight, setFooterHeight] = useState(0)
  const head = page ? screen.top + s('space4') : grabberRow
  const under = footer ? s('space4') : bottom + s('space4')
  const room =
    (page ? screen.height : (fixed ?? tallest)) - head - under - footerHeight
  return (
    <View
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 40,
        overflow: 'hidden',
      }}
      pointerEvents="box-none"
    >
      {page ? null : (
        <Pressable
          onPress={onClose}
          accessibilityRole="button"
          accessibilityLabel={closeLabel}
          style={{
            position: 'absolute',
            top: 0,
            right: 0,
            bottom: 0,
            left: 0,
            backgroundColor: dim ? 'rgba(0, 0, 0, 0.28)' : 'transparent',
          }}
        />
      )}
      <Animated.View
        ref={sheet}
        accessibilityViewIsModal
        role="dialog"
        aria-modal
        aria-label={label}
        tabIndex={-1}
        style={{
          position: 'absolute',
          left: span.left,
          width: span.width,
          bottom: 0,
          height: page ? screen.height : fixed,
          maxHeight: page ? undefined : tallest,
          backgroundColor: colors.paper,
          borderTopLeftRadius: page ? 0 : sheetRadius,
          borderTopRightRadius: page ? 0 : sheetRadius,
          overflow: 'hidden',
          boxShadow: page ? undefined : '0 -2px 18px rgba(0, 0, 0, 0.12)',
          // On the dark paper a shadow does not part the sheet from what is under it.
          borderTopWidth: !page && appearance === 'dark' ? line.hairline : 0,
          borderTopColor: colors.rule,
          outlineWidth: 0,
          transform: [
            { translateY: page ? 0 : y },
            {
              translateY: rise.interpolate({
                inputRange: [0, 1],
                outputRange: [page ? 0 : 60, 0],
              }),
            },
          ],
          opacity: rise,
        }}
      >
        <PaperGrain />
        {page ? (
          <View style={{ height: head }} />
        ) : (
          <View
            {...handlers}
            style={[
              {
                height: grabberRow,
                alignItems: 'center',
                paddingTop: s('space2'),
              },
              { touchAction: 'none', cursor: 'grab' } as object,
            ]}
          >
            <View
              style={{
                width: 36,
                height: 5,
                borderRadius: 3,
                backgroundColor: colors.inkPlaceholder,
                opacity: 0.6,
              }}
            />
          </View>
        )}
        <ScrollView
          style={{ flexGrow: page || fixed ? 1 : 0, flexShrink: 1 }}
          contentContainerStyle={{
            paddingHorizontal: screenMargin,
            paddingBottom: under,
            alignItems: 'center',
          }}
          keyboardShouldPersistTaps="handled"
          showsVerticalScrollIndicator={false}
        >
          <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
            <SheetRoom.Provider value={room}>{children}</SheetRoom.Provider>
          </View>
        </ScrollView>
        {footer ? (
          <View
            onLayout={(e) => setFooterHeight(e.nativeEvent.layout.height)}
            style={{
              paddingHorizontal: screenMargin,
              paddingTop: s('space2'),
              paddingBottom: bottom + s('space1'),
              alignItems: 'center',
            }}
          >
            <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
              {footer}
            </View>
          </View>
        ) : null}
      </Animated.View>
      {page ? (
        <BandButtons>
          <RoundButton icon="close" label={closeLabel} onPress={onClose} />
        </BandButtons>
      ) : null}
    </View>
  )
}
