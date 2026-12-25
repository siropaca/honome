import { copy } from '@honome/copy'
import { screenMargin } from '@honome/design'
import type { ReactNode } from 'react'
import { Pressable, ScrollView, View } from 'react-native'
import { PrimaryButton } from '../../components/Buttons'
import { Glass } from '../../components/Glass'
import { Icon } from '../../components/Icon'
import { Spinner } from '../../components/Spinner'
import { Text } from '../../components/Text'
import type { Meal, Place, Position } from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'
import { type CaptureLayout, placeHeight } from './captureLayout'
import { mealKind, placeName } from './placeWords'

/** The dark over what is not recorded. */
const outsideShade = 'rgba(14, 12, 10, 0.86)'

/**
 * What is not recorded is dark from before the shutter, as in the camera of iOS, so that nothing
 * changes as it is pressed (作り手の指摘、2026-12-25).
 */
export function OutsideShade({ layout }: { readonly layout: CaptureLayout }) {
  const { frame, finder } = layout
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        top: frame.top - finder.top,
        left: frame.left - finder.left,
        width: frame.width,
        height: frame.height,
        boxShadow: `0 0 0 ${finder.height}px ${outsideShade}`,
      }}
    />
  )
}

/** The shutter: a ring and a disc in the light ink. The disc sinks while held. */
export function Shutter({
  size,
  disabled,
  onPress,
}: {
  readonly size: number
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
        width: size,
        height: size,
        borderRadius: size / 2,
        borderWidth: 3.5,
        borderColor: colors.ink,
        alignItems: 'center',
        justifyContent: 'center',
        opacity: disabled ? 0.3 : 1,
        boxShadow: '0 1px 10px rgba(0, 0, 0, 0.35)',
      }}
    >
      {({ pressed }) => (
        <View
          style={{
            width: size - 16,
            height: size - 16,
            borderRadius: size / 2,
            backgroundColor: colors.ink,
            transform: [{ scale: pressed ? 0.86 : 1 }],
          }}
        />
      )}
    </Pressable>
  )
}

/** Words on glass over any photo: deeper than the bars' glass, so that they read on a white plate. */
const deepGlass = 'rgba(22, 19, 15, 0.62)'

/** One side of the switch of the meal. */
function MealSide({
  label,
  count,
  chosen,
  onPress,
}: {
  readonly label: string
  /** Which dish of it the shot is (3品目). */
  readonly count?: string
  readonly chosen: boolean
  readonly onPress: () => void
}) {
  const { textSize } = useTheme()
  // Larger text takes the count's room; it is still read out.
  const counted = count && ['xs', 's', 'm', 'l'].includes(textSize)
  return (
    <Pressable
      onPress={onPress}
      hitSlop={{ top: 4, bottom: 4 }}
      accessibilityRole="button"
      accessibilityLabel={count ? `${label}、${count}` : label}
      accessibilityState={{ selected: chosen }}
      style={{
        height: 36,
        borderRadius: 18,
        paddingHorizontal: 11,
        justifyContent: 'center',
        backgroundColor: chosen ? 'rgba(242, 237, 228, 0.24)' : 'transparent',
      }}
    >
      <Text
        variant="footnote"
        maxScale={1.35}
        numberOfLines={1}
        color={chosen ? 'ink' : 'inkSecondary'}
        style={{ fontWeight: chosen ? '700' : '500' }}
      >
        {counted ? `${label} ${count}` : label}
      </Text>
    </Pressable>
  )
}

/**
 * Which meal the shot goes into, at the top over the photo, the same before and after the
 * shutter: a switch between the meal that can be joined and a new one, or 新しい食事 alone when
 * there is none to join (recording.md "どの食事に入るか").
 */
export function MealSwitch({
  meal,
  joined,
  onChange,
}: {
  /** The meal that can be joined. */
  readonly meal: Meal | null
  /** Whether the shot joins it. */
  readonly joined: boolean
  /** Told whether the shot starts a new meal. */
  readonly onChange: (alone: boolean) => void
}) {
  if (!meal)
    return (
      <Glass
        accessible
        accessibilityLabel={copy.meal.fresh}
        style={{
          minHeight: 44,
          borderRadius: 22,
          paddingHorizontal: 16,
          justifyContent: 'center',
          backgroundColor: deepGlass,
        }}
      >
        <Text
          variant="footnote"
          maxScale={1.35}
          numberOfLines={1}
          style={{ fontWeight: '600' }}
        >
          {copy.meal.fresh}
        </Text>
      </Glass>
    )
  return (
    <Glass
      style={{
        borderRadius: 22,
        padding: 4,
        flexDirection: 'row',
        alignItems: 'center',
        backgroundColor: deepGlass,
      }}
    >
      <MealSide
        label={mealKind(meal)}
        count={`${meal.dishes.length + 1}${copy.meal.dishOrder}`}
        chosen={joined}
        onPress={() => onChange(false)}
      />
      <MealSide
        label={copy.meal.fresh}
        chosen={!joined}
        onPress={() => onChange(true)}
      />
    </Glass>
  )
}

/**
 * The place, on glass over the shutter: its name and ⌄, one button that opens 場所を変更 (place.md
 * "場所のボタン"). While the position is being found it says so, and the shutter and 保存 work
 * meanwhile.
 */
export function PlaceButton({
  place,
  position,
  onPress,
}: {
  readonly place: Place
  readonly position: Position
  readonly onPress: () => void
}) {
  const locating = place.type === 'none' && position === 'locating'
  const name = locating ? copy.place.locating : placeName(place)
  return (
    <Glass
      accessibilityLiveRegion="polite"
      style={{
        height: placeHeight,
        maxWidth: '100%',
        borderRadius: placeHeight / 2,
        backgroundColor: deepGlass,
      }}
    >
      <Pressable
        onPress={onPress}
        accessibilityRole="button"
        accessibilityLabel={name}
        accessibilityHint={copy.place.change}
        style={({ pressed }) => ({
          flex: 1,
          minWidth: 0,
          paddingHorizontal: 16,
          flexDirection: 'row',
          alignItems: 'center',
          gap: 7,
          opacity: pressed ? 0.7 : 1,
        })}
      >
        <View style={{ flexShrink: 0 }}>
          {locating ? (
            <Spinner size={16} />
          ) : (
            <Icon name="pin" size={18} color="gold" />
          )}
        </View>
        <Text
          variant={locating ? 'subhead' : 'name'}
          color={place.type === 'none' ? 'inkSecondary' : 'ink'}
          maxScale={1.35}
          numberOfLines={1}
          style={{ flexShrink: 1, minWidth: 0 }}
        >
          {name}
        </Text>
        <View style={{ flexShrink: 0 }}>
          <Icon name="down" size={16} />
        </View>
      </Pressable>
    </Glass>
  )
}

/** Lines break between phrases, not inside a word, when large text needs one more. */
const byPhrase = { wordBreak: 'auto-phrase' } as object

/**
 * Where the place will stand, before iOS has been asked for the position (はじめての 1 枚): an
 * invitation, and what allowing it is for, as it is asked right after the shot.
 */
export function FirstShotNote({ fresh }: { readonly fresh: boolean }) {
  return (
    <Glass
      style={{
        maxWidth: '100%',
        borderRadius: 20,
        paddingHorizontal: 12,
        paddingVertical: 8,
        alignItems: 'center',
        backgroundColor: deepGlass,
      }}
    >
      {fresh ? (
        <Text variant="name" align="center" maxScale={1.35} style={byPhrase}>
          {copy.camera.first}
        </Text>
      ) : null}
      <Text variant="caption" align="center" maxScale={1.35} style={byPhrase}>
        {copy.camera.firstNote}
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
        top: layout.clearTop,
        left: layout.frame.left,
        width: layout.frame.width,
        height: layout.frame.top + layout.frame.height - layout.clearTop,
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
