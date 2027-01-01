import { paletteFor, radius, photo as ratio } from '@honome/design'
import { useEffect, useRef } from 'react'
import { Animated, Easing, View } from 'react-native'
import { PhotoFill } from '../components/Print'
import { Slip } from '../components/Slip'
import { useScreen } from '../frame/screen'
import { type Box, type Flight, land, useRecords } from '../mock/records'
import { useTheme } from '../theme/theme'

/** How long a shot takes from the preview to its place as a print. */
const flightMs = 480

/** The camera's dark ground is gone after this much of the flight. */
const groundGone = 0.55

/** A name on its way: its slip shrinks, and gives way to the small mark it is in the strip. */
function FlyingSlip({
  flight: { name, from, to },
  v,
}: {
  readonly flight: Flight
  readonly v: Animated.Value
}) {
  const layer = { position: 'absolute', top: 0, left: 0 } as const
  const scaled = (size: Box) => ({
    ...layer,
    width: size.width,
    height: size.height,
    transformOrigin: 'top left',
    transform: [
      {
        scaleX: v.interpolate({
          inputRange: [0, 1],
          outputRange: [from.width / size.width, to.width / size.width],
        }),
      },
      {
        scaleY: v.interpolate({
          inputRange: [0, 1],
          outputRange: [from.height / size.height, to.height / size.height],
        }),
      },
    ],
  })
  return (
    <>
      <Animated.View style={scaled(from)}>
        <Slip name={name} width={from.width} height={from.height} />
      </Animated.View>
      <Animated.View
        style={[
          scaled(to),
          {
            opacity: v.interpolate({
              inputRange: [0, 0.5, 0.9],
              outputRange: [0, 0, 1],
              extrapolate: 'clamp',
            }),
          },
        ]}
      >
        <Slip width={to.width} />
      </Animated.View>
    </>
  )
}

/** One shot on its way. */
function FlyingPrint({ flight }: { readonly flight: Flight }) {
  const screen = useScreen()
  const { reduceMotion, colors } = useTheme()
  const v = useRef(new Animated.Value(0)).current
  useEffect(() => {
    if (reduceMotion) {
      land()
      return
    }
    const run = Animated.timing(v, {
      toValue: 1,
      duration: flightMs,
      easing: Easing.inOut(Easing.cubic),
      useNativeDriver: false,
    })
    run.start(({ finished }) => {
      if (finished) land()
    })
    return () => run.stop()
  }, [v, reduceMotion])
  if (reduceMotion) return null
  const { from, to, image } = flight
  // The print shows the whole width of the image, and cuts it to a square.
  const printed: Box = {
    left: 0,
    top: (to.height - to.width / ratio.photoCapture) / 2,
    width: to.width,
    height: to.width / ratio.photoCapture,
  }
  const placed: Box = {
    ...image,
    left: image.left - from.left,
    top: image.top - from.top,
  }
  const imageAt = (key: keyof Box) =>
    v.interpolate({
      inputRange: [0, 1],
      outputRange: [placed[key], printed[key]],
    })
  const between = (key: 'left' | 'top' | 'width' | 'height') =>
    v.interpolate({ inputRange: [0, 1], outputRange: [from[key], to[key]] })
  return (
    <View
      pointerEvents="none"
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 35,
        overflow: 'hidden',
      }}
    >
      <Animated.View
        style={{
          position: 'absolute',
          top: 0,
          right: 0,
          bottom: 0,
          left: 0,
          // A name is written on the paper itself, not on the camera's dark ground.
          backgroundColor: flight.photo
            ? paletteFor('dark').paper
            : colors.paper,
          opacity: v.interpolate({
            inputRange: [0, groundGone, 1],
            outputRange: [1, 0, 0],
          }),
        }}
      />
      <Animated.View
        style={{
          position: 'absolute',
          left: between('left'),
          top: between('top'),
          width: between('width'),
          height: between('height'),
          borderRadius: v.interpolate({
            inputRange: [0, 1],
            outputRange: [0, radius.radiusPhoto],
          }),
          overflow: 'hidden',
          boxShadow: '0 8px 24px rgba(0, 0, 0, 0.22)',
        }}
      >
        <Animated.View
          style={{
            position: 'absolute',
            left: imageAt('left'),
            top: imageAt('top'),
            width: imageAt('width'),
            height: imageAt('height'),
          }}
        >
          {flight.photo ? (
            <PhotoFill photo={flight.photo} style={{ flex: 1 }} />
          ) : null}
        </Animated.View>
        {flight.photo ? null : <FlyingSlip flight={flight} v={v} />}
      </Animated.View>
    </View>
  )
}

/**
 * The shot kept just now, on its way from the preview to its place as a square print: the strip's
 * first print. The camera's dark ground fades
 * as it goes. With Reduce Motion it is at its place at once (recording.md "保存したあと").
 */
export function PrintFlight() {
  const { flight } = useRecords()
  return flight ? <FlyingPrint flight={flight} /> : null
}
