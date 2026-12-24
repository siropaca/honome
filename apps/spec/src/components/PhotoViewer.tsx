import { photo as photoRatio, quietMotion } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { useEffect, useRef } from 'react'
import { Animated, Easing, View } from 'react-native'
import { useScreen } from '../frame/screen'
import { useStatusBarStyle } from '../frame/statusBar'
import { OnPaper, useTheme } from '../theme/theme'
import { useFocusOnOpen } from './Behind'
import { usePull } from './BottomSheet'
import { BandButtons, TopButtons } from './NavButtons'
import { Overlay } from './Overlay'
import { PhotoFill } from './Print'
import { RoundButton } from './RoundButton'

/**
 * One photo, large, on black: what pressing a photo opens (days.md "食事の詳細"). Only the photo,
 * uncut, and ×, without the clock and the battery; pulling it down closes it too. It takes the whole screen of the iPhone Duo opened,
 * whose fold is not seen when flat (layouts.md).
 */
export function PhotoViewer({
  photo,
  label,
  closeLabel,
  onClose,
}: {
  readonly photo: SamplePhoto
  /** Which photo it is, as read out. */
  readonly label: string
  readonly closeLabel: string
  readonly onClose: () => void
}) {
  // The clock and the battery lie under it; this is for the home indicator.
  useStatusBarStyle('lightContent')
  const screen = useScreen()
  const { reduceMotion } = useTheme()
  const viewer = useFocusOnOpen()
  const { y, handlers } = usePull(onClose)
  const shown = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(shown, {
      toValue: 1,
      duration: reduceMotion ? 0 : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [shown, reduceMotion])
  const room = screen.height - screen.top - screen.bottom
  const width = Math.min(screen.width, room * photoRatio.photoCapture)
  const close = (
    <RoundButton icon="close" label={closeLabel} onPress={onClose} />
  )
  return (
    <Overlay>
      <OnPaper appearance="dark">
        <Animated.View
          ref={viewer}
          role="dialog"
          aria-modal
          aria-label={label}
          tabIndex={-1}
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            width: screen.width,
            height: screen.height,
            zIndex: 48,
            overflow: 'hidden',
            backgroundColor: '#000000',
            opacity: shown,
            outlineWidth: 0,
          }}
        >
          <View
            {...handlers}
            style={{
              flex: 1,
              paddingTop: screen.top,
              paddingBottom: screen.bottom,
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <Animated.View
              accessible
              accessibilityRole="image"
              accessibilityLabel={label}
              style={{ transform: [{ translateY: y }] }}
            >
              <PhotoFill
                photo={photo}
                style={{ width, height: width / photoRatio.photoCapture }}
              />
            </Animated.View>
          </View>
          {screen.band ? (
            <BandButtons>{close}</BandButtons>
          ) : (
            <TopButtons right={close} />
          )}
        </Animated.View>
      </OnPaper>
    </Overlay>
  )
}
