import { copy } from '@honome/copy'
import { quietMotion, screenMargin } from '@honome/design'
import { type ReactNode, useEffect, useRef } from 'react'
import { Animated, Easing, Pressable, ScrollView, View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { PrimaryButton } from '../../components/Buttons'
import { Glass } from '../../components/Glass'
import { cornersPath } from '../../components/PhotoCorners'
import { Text } from '../../components/Text'
import { useSpace, useTheme } from '../../theme/theme'
import { type CaptureLayout, shutterSize } from './captureLayout'

/** The finder's corner marks: how long, and how far in from its edges. */
const cornerArm = 22
const cornerInset = 14

/** The four corner marks of the finder, like the paper corners that hold a print in an album. */
export function FinderCorners({ layout }: { readonly layout: CaptureLayout }) {
  const { colors, reduceMotion } = useTheme()
  const v = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(v, {
      toValue: 1,
      duration: reduceMotion ? 0 : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [v, reduceMotion])
  const { width, height } = layout.finder
  return (
    <Animated.View
      pointerEvents="none"
      aria-hidden
      style={{ position: 'absolute', top: 0, left: 0, opacity: v }}
    >
      <Svg width={width} height={height}>
        <Path
          d={cornersPath(width, height, cornerArm, {
            top: layout.cornerTop,
            side: cornerInset,
          })}
          stroke={colors.ink}
          strokeOpacity={0.85}
          strokeWidth={1.5}
          fill="none"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </Svg>
    </Animated.View>
  )
}

/** The shutter: a ring and a disc in the light ink. The disc sinks while held. */
export function Shutter({
  disabled,
  onPress,
}: {
  readonly disabled: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  return (
    <Pressable
      onPress={onPress}
      disabled={disabled}
      accessibilityRole="button"
      accessibilityLabel={copy.camera.shutter}
      accessibilityState={{ disabled }}
      style={{
        width: shutterSize,
        height: shutterSize,
        borderRadius: shutterSize / 2,
        borderWidth: 3.5,
        borderColor: colors.ink,
        alignItems: 'center',
        justifyContent: 'center',
        opacity: disabled ? 0.3 : 1,
      }}
    >
      {({ pressed }) => (
        <View
          style={{
            width: shutterSize - 16,
            height: shutterSize - 16,
            borderRadius: shutterSize / 2,
            backgroundColor: colors.ink,
            transform: [{ scale: pressed ? 0.86 : 1 }],
          }}
        />
      )}
    </Pressable>
  )
}

/** Which meal the shot goes into, in words on glass, at one place before and after the shutter. */
export function MealPill({
  label,
  detail,
}: {
  readonly label: string
  readonly detail?: string
}) {
  const s = useSpace()
  return (
    <Glass
      accessible
      accessibilityLabel={detail ? `${label}、${detail}` : label}
      style={{
        minHeight: 40,
        maxWidth: '100%',
        borderRadius: 20,
        paddingHorizontal: s('space4'),
        justifyContent: 'center',
      }}
    >
      <Text variant="footnote" maxScale={1.4} numberOfLines={1}>
        <Text variant="footnote" maxScale={1.4} style={{ fontWeight: '600' }}>
          {label}
        </Text>
        {detail ? (
          <Text variant="footnote" maxScale={1.4} color="inkSecondary">
            {`  ${detail}`}
          </Text>
        ) : null}
      </Text>
    </Glass>
  )
}

/** A short notice on glass over the top of the photo, clear of its middle. */
export function PhotoNotice({
  text,
  note,
  action,
}: {
  readonly text: string
  /** A second line under it. */
  readonly note?: string
  readonly action?: ReactNode
}) {
  const s = useSpace()
  return (
    <Glass
      accessibilityLiveRegion="polite"
      style={{
        minHeight: 40,
        maxWidth: '100%',
        borderRadius: 22,
        paddingHorizontal: s('space4'),
        flexDirection: 'row',
        flexWrap: 'wrap',
        alignItems: 'center',
        justifyContent: 'center',
        columnGap: s('space3'),
      }}
    >
      <View style={{ paddingVertical: s('space2'), flexShrink: 1 }}>
        <Text variant="footnote" align={note ? 'center' : undefined}>
          {text}
        </Text>
        {note ? (
          <Text variant="footnote" color="inkSecondary" align="center">
            {note}
          </Text>
        ) : null}
      </View>
      {action}
    </Glass>
  )
}

/** What went wrong with the shot, on glass over the foot of the photo. */
export function TroubleNote({
  title,
  note,
  maxHeight,
}: {
  readonly title: string
  readonly note: string
  /** Room under the row of buttons: with large text the words scroll in it. */
  readonly maxHeight: number
}) {
  const s = useSpace()
  return (
    <Glass
      accessibilityRole="alert"
      style={{
        borderRadius: 22,
        paddingHorizontal: s('space4'),
        paddingVertical: s('space3'),
        maxHeight,
        // Words to be read over any photo: a deeper glass.
        backgroundColor: 'rgba(22, 19, 15, 0.82)',
      }}
    >
      <ScrollView
        style={{ flexGrow: 0, flexShrink: 1 }}
        contentContainerStyle={{ gap: s('space1') }}
        showsVerticalScrollIndicator={false}
      >
        <Text variant="subhead" style={{ fontWeight: '600' }}>
          {title}
        </Text>
        <Text variant="footnote">{note}</Text>
      </ScrollView>
    </Glass>
  )
}

/**
 * In place of the finder when nothing can be shot: why, and the way on, which stays in view while
 * large words scroll.
 */
export function FinderMessage({
  layout,
  title,
  note,
  action,
  onAction,
}: {
  readonly layout: CaptureLayout
  readonly title: string
  readonly note: string
  readonly action: string
  readonly onAction: () => void
}) {
  const s = useSpace()
  return (
    <View
      style={{
        position: 'absolute',
        top: layout.cornerTop,
        bottom: 0,
        left: 0,
        right: 0,
        paddingHorizontal: screenMargin * 2,
        justifyContent: 'center',
        gap: s('space3'),
      }}
    >
      <ScrollView
        style={{ flexGrow: 0, flexShrink: 1 }}
        contentContainerStyle={{ gap: s('space3') }}
        showsVerticalScrollIndicator={false}
      >
        <Text variant="title" align="center" accessibilityRole="header">
          {title}
        </Text>
        <Text variant="subhead" align="center" color="inkSecondary">
          {note}
        </Text>
      </ScrollView>
      <View style={{ alignItems: 'center', paddingTop: s('space3') }}>
        <PrimaryButton label={action} onPress={onAction} />
      </View>
    </View>
  )
}
