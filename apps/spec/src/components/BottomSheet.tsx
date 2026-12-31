import { line, quietMotion, screenMargin } from '@honome/design'
import {
  type ReactNode,
  type Ref,
  useImperativeHandle,
  useLayoutEffect,
  useMemo,
  useRef,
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
import { cameraHole, contentWidth, type Span, useScreen } from '../frame/screen'
import { useSpace, useTheme } from '../theme/theme'
import { controlMaxWidth } from './Buttons'
import { MoreBelow, useMoreBelow } from './MoreBelow'
import { BandButtons } from './NavButtons'
import { PaperGrain } from './PaperGrain'
import { RoundButton } from './RoundButton'
import { useSheetMotion } from './sheetMotion'

/** Corner of a sheet, as iOS 26 rounds it. */
const sheetRadius = 34

/** How far below the top safe area the tallest sheet stops. */
const sheetGap = 10

/** Height of the row of the grabber, which takes the pull. */
const grabberRow = 28

/** A press that moves down this far is a pull. */
const pullSlop = 8

/** Pulled down this far, or this fast (points a millisecond), it closes when let go. */
const pullDistance = 90
const pullSpeed = 0.5

/** Moved sideways this far, a finger goes to the next photo of the large view. */
const acrossDistance = 48

/**
 * Pulling a sheet down by its top to close it.
 * @param onClose - Closes it.
 * @param onAcross - Told of a move sideways: 1 to the next (to the left), -1 to the one before.
 * @returns How far it is pulled, and the handlers of its top.
 */
export function usePull(
  onClose: () => void,
  onAcross?: (step: 1 | -1) => void,
) {
  const y = useRef(new Animated.Value(0)).current
  const close = useRef(onClose)
  close.current = onClose
  const across = useRef(onAcross)
  across.current = onAcross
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
      // From a button in it too, once the finger moves down.
      onMoveShouldSetPanResponder: (_, g) =>
        g.dy > pullSlop ||
        (across.current !== undefined && Math.abs(g.dx) > pullSlop),
      onPanResponderMove: (_, g) => y.setValue(Math.max(0, g.dy)),
      onPanResponderRelease: (_, g) => {
        if (
          across.current &&
          Math.abs(g.dx) > acrossDistance &&
          Math.abs(g.dx) > Math.abs(g.dy)
        ) {
          across.current(g.dx < 0 ? 1 : -1)
          comeBack()
        } else if (g.dy > pullDistance || g.vy > pullSpeed) close.current()
        else comeBack()
      },
      onPanResponderTerminate: comeBack,
    }).panHandlers
  }, [y])
  return { y, handlers }
}

/** Sends a sheet down from what it holds, before doing what was chosen in it. */
export interface SheetHandle {
  readonly leave: (then?: () => void) => void
}

/**
 * A sheet from the bottom for a short errand (patterns.md "メニューとシート"): a grabber and no
 * ×; it closes when pulled down or when the dimmed page above it is pressed. It is as tall as
 * what it holds, up to under the clock, or as tall as `height` says; longer content scrolls
 * while its buttons (`footer`) stay at its foot. On the iPhone Duo opened like a book it is laid
 * as the right page, with × in the side band (layouts.md "本の形").
 */
export function BottomSheet({
  onClose,
  height,
  dim = true,
  footer,
  over,
  handle,
  settled = false,
  modal = false,
  children,
}: {
  readonly onClose: () => void
  readonly handle?: Ref<SheetHandle>
  /** A scene that opens with the sheet already in place. */
  readonly settled?: boolean
  /** Blocks the opposite page while a decision is pending on a book. */
  readonly modal?: boolean
  /** A share of the screen's height, in place of as tall as its content. */
  readonly height?: number
  /** Dim the page above it. Off over a photo that is still being looked at. */
  readonly dim?: boolean
  readonly footer?: ReactNode
  /** The stretch it comes up over, in place of the content area and of the right page of a book. */
  readonly over?: Span
  readonly children: ReactNode
}) {
  const screen = useScreen()
  const { colors, appearance } = useTheme()
  const s = useSpace()
  const below = useMoreBelow()
  const { up, travel, leave } = useSheetMotion(onClose)
  useLayoutEffect(() => {
    if (settled) up.setValue(1)
  }, [settled, up])
  const { y, handlers } = usePull(leave)
  useImperativeHandle(handle, () => ({ leave }), [leave])
  const page = over ? undefined : bookPages(screen)?.right
  const span: Span = page ?? over ?? { left: 0, width: contentWidth(screen) }
  // Over the whole of the closed Duo's screen it stops under the camera's hole.
  const clear =
    over && screen.band && !screen.fold
      ? cameraHole.top + cameraHole.height
      : screen.top
  const tallest = screen.height - clear - sheetGap
  const fixed =
    height === undefined ? undefined : Math.min(tallest, screen.height * height)
  const bottom = Math.max(screen.bottom, 12)
  const head = page ? screen.top + s('space4') : grabberRow
  const under = footer ? s('space4') : bottom + s('space4')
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
      {page && !modal ? null : (
        <Animated.View
          style={{
            position: 'absolute',
            top: 0,
            right: 0,
            bottom: 0,
            left: 0,
            backgroundColor: dim ? 'rgba(0, 0, 0, 0.28)' : 'transparent',
            opacity: up,
          }}
        >
          <Pressable
            role="button"
            onPress={() => leave()}
            style={{ flex: 1 }}
          />
        </Animated.View>
      )}
      <Animated.View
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
          transform: page
            ? []
            : [{ translateY: y }, ...(travel ? [travel] : [])],
          // A page of the book is laid, not raised.
          opacity: page || !travel ? up : 1,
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
        <View style={{ flexGrow: page || fixed ? 1 : 0, flexShrink: 1 }}>
          <ScrollView
            {...below.watch}
            scrollEventThrottle={16}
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
              {children}
            </View>
          </ScrollView>
          {footer && below.more ? <MoreBelow /> : null}
        </View>
        {footer ? (
          <View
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
          <RoundButton icon="close" onPress={() => leave()} />
        </BandButtons>
      ) : null}
    </View>
  )
}
