import {
  photoMotion,
  photo as photoRatio,
  radius,
  reducedMotionFadeMs,
} from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { type RefObject, useCallback, useEffect, useRef } from 'react'
import {
  Animated,
  Easing,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewInstance,
} from 'react-native'
import { useScreen } from '../frame/screen'
import { useStatusBarStyle } from '../frame/statusBar'
import { OnPaper, useTheme } from '../theme/theme'
import { useAnchor } from './anchor'
import { usePull } from './BottomSheet'
import { BandButtons, TopButtons } from './NavButtons'
import { Overlay } from './Overlay'
import { PhotoThumbs, thumbGap, thumbSize } from './PhotoThumbs'
import { PhotoFill } from './Print'
import { RoundButton } from './RoundButton'

/** Around the row of small photos under the large one. */
const rowInset = 12

/**
 * One photo, large, on black: what pressing a photo opens (days.md "食事の詳細"). Only the photo,
 * uncut, and ×, without the clock and the battery; pulling it down closes it too. It takes the
 * whole screen of the iPhone Duo opened, whose fold is not seen when flat (layouts.md).
 * The photo pressed is the one that grows, from where it stands, and it goes back there
 * (作り手の指摘、2026-12-27); with Reduce Motion it only fades. For a dish of two photos or more,
 * all of them stand small under it.
 */
export function PhotoViewer({
  photo,
  aspectRatio = photoRatio.photoCapture,
  from,
  among,
  onClose,
}: {
  readonly photo: SamplePhoto
  readonly aspectRatio?: number
  /** The photo in the page it grows from. */
  readonly from?: RefObject<ViewInstance | null>
  /** The photos it is one of, with more than one: the others are gone to from here. */
  readonly among?: {
    readonly photos: readonly SamplePhoto[]
    readonly shown: number
    readonly onChoose: (index: number) => void
  }
  readonly onClose: () => void
}) {
  // The clock and the battery lie under it; this is for the home indicator.
  useStatusBarStyle('lightContent')
  const screen = useScreen()
  const { reduceMotion } = useTheme()
  const { layer, box } = useAnchor(from)
  const shown = useRef(new Animated.Value(0)).current
  const go = useCallback(
    (toValue: 0 | 1, then?: () => void) =>
      Animated.timing(shown, {
        toValue,
        duration: reduceMotion
          ? reducedMotionFadeMs
          : toValue
            ? photoMotion.openMs
            : photoMotion.closeMs,
        easing: Easing.inOut(Easing.cubic),
        useNativeDriver: false,
      }).start(then),
    [shown, reduceMotion],
  )
  // It grows only once it is known from where.
  const ready = from === undefined || box !== null
  useEffect(() => {
    if (ready) go(1)
  }, [go, ready])
  const leave = () => go(0, onClose)
  const row = among && among.photos.length > 1 ? among : undefined
  const { y, handlers } = usePull(
    leave,
    row &&
      ((step) => {
        const next = row.shown + step
        if (row.photos[next]) row.onChoose(next)
      }),
  )
  const strip = useRef<ScrollViewInstance>(null)
  const shownAt = row?.shown
  // The one shown is always seen in the row under it.
  useEffect(() => {
    if (shownAt === undefined) return
    const middle = shownAt * (thumbSize + thumbGap) + thumbSize / 2 + rowInset
    strip.current?.scrollTo({
      x: Math.max(0, middle - screen.width / 2),
      animated: false,
    })
  }, [shownAt, screen.width])
  const rowHeight = thumbSize + rowInset * 2
  const room =
    screen.height - screen.top - screen.bottom - (row ? rowHeight : 0)
  const width = Math.min(screen.width, room * aspectRatio)
  const height = width / aspectRatio
  const full = {
    left: (screen.width - width) / 2,
    top: screen.top + (room - height) / 2,
    width,
    height,
  }
  const grows = box !== null && !reduceMotion
  const small = grows
    ? {
        left: box.left,
        top: box.top,
        width: box.right - box.left,
        height: box.bottom - box.top,
      }
    : full
  const between = (key: keyof typeof full) =>
    shown.interpolate({
      inputRange: [0, 1],
      outputRange: [small[key], full[key]],
    })
  const close = <RoundButton icon="close" onPress={leave} />
  return (
    <Overlay>
      <OnPaper appearance="dark">
        <View
          ref={layer}
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            width: screen.width,
            height: screen.height,
            zIndex: 48,
            overflow: 'hidden',
            outlineWidth: 0,
          }}
        >
          <Animated.View
            style={{
              position: 'absolute',
              top: 0,
              right: 0,
              bottom: 0,
              left: 0,
              backgroundColor: '#000000',
              opacity: shown,
            }}
          />
          <View {...handlers} style={{ flex: 1 }}>
            <Animated.View
              style={{
                position: 'absolute',
                left: between('left'),
                top: between('top'),
                width: between('width'),
                height: between('height'),
                borderRadius: shown.interpolate({
                  inputRange: [0, 1],
                  outputRange: [grows ? radius.radiusPhoto : 0, 0],
                }),
                overflow: 'hidden',
                opacity: grows ? 1 : shown,
                transform: [{ translateY: y }],
              }}
            >
              <PhotoFill
                photo={photo}
                aspectRatio={aspectRatio}
                style={{ flex: 1 }}
              />
            </Animated.View>
          </View>
          <Animated.View
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              top: 0,
              right: 0,
              bottom: 0,
              left: 0,
              opacity: shown.interpolate({
                inputRange: [0, 0.6, 1],
                outputRange: [0, 0, 1],
              }),
            }}
          >
            {row ? (
              <ScrollView
                ref={strip}
                horizontal
                showsHorizontalScrollIndicator={false}
                style={{
                  position: 'absolute',
                  left: 0,
                  right: screen.band ?? 0,
                  bottom: screen.bottom,
                  height: rowHeight,
                }}
                contentContainerStyle={{
                  padding: rowInset,
                  flexGrow: 1,
                  justifyContent: 'center',
                }}
              >
                <PhotoThumbs
                  photos={row.photos}
                  shown={row.shown}
                  onPhoto
                  all
                  onChoose={row.onChoose}
                />
              </ScrollView>
            ) : null}
            {screen.band ? (
              <BandButtons>{close}</BandButtons>
            ) : (
              <TopButtons right={close} />
            )}
          </Animated.View>
        </View>
      </OnPaper>
    </Overlay>
  )
}
