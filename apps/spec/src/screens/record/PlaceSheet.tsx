import { copy } from '@honome/copy'
import { type IconName, line, radius, space, textStyles } from '@honome/design'
import { useRef, useState } from 'react'
import { Pressable, TextInput, type TextStyle, View } from 'react-native'
import { BottomSheet, type SheetHandle } from '../../components/BottomSheet'
import { Icon } from '../../components/Icon'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import { type Span, useScreen } from '../../frame/screen'
import {
  changeMealPlace,
  choosePlace,
  isDecided,
  type Meal,
  mealKey,
  offeredShops,
  openMeal,
  type Place,
  type Position,
  type Records,
  samePlace,
  shotPlace,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { fontOf, useSpace, useTheme } from '../../theme/theme'
import { mealKind, placeName, whyNoPlace } from './placeWords'

/** How much of the screen the sheet takes until its field is touched (place.md). */
const sheetShare = 0.66

/**
 * What choosing will do, said over the choices (place.md "知らせ").
 * @param state - The state.
 * @param of - Whose place it is.
 * @param meal - The meal, when it is a meal's.
 * @returns The words, or nothing when choosing only sets the place.
 */
function noticeOf(
  state: Records,
  of: 'draft' | 'meal',
  meal: Meal | null,
): string | undefined {
  const { position, draft } = state
  if (of === 'meal')
    return meal && meal.dishes.length > 1
      ? `${meal.now ? copy.place.mealBefore : copy.place.mealBeforeThis}${meal.dishes.length}${copy.place.mealAfter}`
      : undefined
  // Set to start a new meal: choosing touches no other dish.
  const alone = (draft ?? state.carried)?.alone ?? false
  const joined = alone ? null : openMeal(state)
  if (joined && isDecided(joined.place))
    return `${mealKind(joined)}${copy.place.ladderBefore}${placeName(joined.place)}${copy.place.ladderAfter}`
  if (joined)
    return `${copy.place.wholeBefore}${mealKind(joined)}${copy.place.wholeOf}${joined.dishes.length + 1}${copy.place.wholeAfter}`
  if (shotPlace(state).type !== 'none') return undefined
  return whyNoPlace(position, draft !== null)
}

/** The field a shop is looked for in by its name; a name not found is added from it. */
function NameField({
  value,
  onChange,
  onFocus,
  onDone,
}: {
  readonly value: string
  readonly onChange: (value: string) => void
  readonly onFocus: () => void
  /** 完了 on the keyboard. */
  readonly onDone: () => void
}) {
  const { colors, textSize, platform } = useTheme()
  const s = useSpace()
  const token = textStyles.body
  return (
    <View
      style={{
        minHeight: 50,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space2'),
        paddingLeft: s('space4'),
        borderRadius: radius.radiusField,
        backgroundColor: colors.surface,
      }}
    >
      <Icon name="search" size={18} color="inkSecondary" />
      <TextInput
        value={value}
        onChangeText={onChange}
        onFocus={onFocus}
        placeholder={copy.place.field}
        placeholderTextColor={colors.inkSecondary}
        returnKeyType="done"
        onSubmitEditing={onDone}
        style={[
          {
            ...fontOf(token.font, platform),
            flex: 1,
            minWidth: 0,
            minHeight: 50,
            paddingVertical: s('space2'),
            fontSize: token.size * tokenScale(token, textSize),
            color: colors.ink,
          },
          { outlineStyle: 'none' } as unknown as TextStyle,
        ]}
      />
      {value ? (
        <Pressable
          role="button"
          onPress={() => onChange('')}
          style={{
            width: 44,
            height: 44,
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <Icon name="close" size={16} color="inkSecondary" />
        </Pressable>
      ) : null}
    </View>
  )
}

/**
 * 家 or where the photo was taken: always there under the field, whatever else can be chosen. Two
 * tiles side by side; with large text two low rows, so the first shop named before still shows under them.
 */
function PlaceTile({
  icon,
  name,
  chosen,
  stacked,
  waiting = false,
  onPress,
}: {
  readonly icon: IconName
  readonly name: string
  readonly chosen: boolean
  /** Its name is still being found: it cannot be pressed yet. */
  readonly waiting?: boolean
  /** Large text: a low row, one over the other. */
  readonly stacked: boolean
  readonly onPress?: () => void
}) {
  const { colors } = useTheme()
  const mark = (
    <Icon name={icon} size={22} color={chosen ? 'ink' : 'inkSecondary'} />
  )
  const check = chosen ? <Icon name="check" size={18} /> : null
  const ink = waiting ? 'inkSecondary' : 'ink'
  return (
    <Pressable
      role="button"
      onPress={onPress}
      disabled={waiting}
      style={({ pressed }) => ({
        flexGrow: 1,
        flexShrink: 1,
        flexBasis: stacked ? 'auto' : 0,
        minWidth: 0,
        minHeight: stacked ? 52 : 84,
        paddingHorizontal: space.space4,
        paddingVertical: stacked ? space.space1 : space.space4,
        flexDirection: stacked ? 'row' : 'column',
        alignItems: stacked ? 'center' : 'stretch',
        justifyContent: stacked ? 'flex-start' : 'space-between',
        gap: space.space3,
        borderRadius: radius.radiusField,
        borderWidth: line.hairline,
        borderColor: chosen ? colors.ink : colors.rule,
        backgroundColor: pressed ? colors.surface : 'transparent',
      })}
    >
      {stacked ? (
        <>
          {mark}
          <Text
            variant="name"
            color={ink}
            numberOfLines={1}
            style={{ flex: 1, minWidth: 0 }}
          >
            {name}
          </Text>
          {check}
        </>
      ) : (
        <>
          <View
            style={{ flexDirection: 'row', justifyContent: 'space-between' }}
          >
            {mark}
            {check}
          </View>
          <Text variant="name" color={ink} numberOfLines={1}>
            {name}
          </Text>
        </>
      )}
    </Pressable>
  )
}

/**
 * The tile of where the photo was taken, beside 家: the area's name; that it is being found; or
 * 場所なし where there is no name to give, which is then what a press chooses. It is there in every
 * case, so 家 never stands alone across the sheet (作り手の指摘、2026-12-24).
 */
function AreaTile({
  position,
  area,
  current,
  stacked,
  onChoose,
}: {
  readonly position: Position
  readonly area: string
  readonly current: Place
  readonly stacked: boolean
  readonly onChoose: (place: Place) => void
}) {
  if (position === 'locating')
    return (
      <PlaceTile
        icon="pin"
        name={copy.place.areaLocating}
        stacked={stacked}
        chosen={false}
        waiting
      />
    )
  const named = position === 'known'
  const place: Place = named ? { type: 'area', name: area } : { type: 'none' }
  return (
    <PlaceTile
      icon="pin"
      name={placeName(place)}
      stacked={stacked}
      chosen={current.type === place.type}
      onPress={() => onChoose(place)}
    />
  )
}

/** One row of the list: a shop named before, or the shop to add. */
function PlaceRow({
  icon,
  name,
  note,
  chosen = false,
  testID,
  onPress,
}: {
  readonly icon: IconName
  readonly name: string
  readonly note?: string
  readonly chosen?: boolean
  readonly testID?: string
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <Pressable
      testID={testID}
      role="button"
      onPress={onPress}
      style={({ pressed }) => ({
        minHeight: 56,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space3'),
        paddingVertical: s('space2'),
        borderBottomWidth: line.hairline,
        borderBottomColor: colors.rule,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <Icon name={icon} size={20} color="inkSecondary" />
      <View style={{ flex: 1, minWidth: 0 }}>
        <Text variant="name">{name}</Text>
        {note ? (
          <Text variant="caption" color="inkSecondary">
            {note}
          </Text>
        ) : null}
      </View>
      {chosen ? <Icon name="check" size={18} /> : null}
    </Pressable>
  )
}

/**
 * 場所を変更, over the camera or the preview for the shot in it, or from the sheet of いまの食事 for the whole
 * meal (place.md "場所の変更"): a field to look for a shop by its name, 家 and where the photo was
 * taken as two places to press, and the shops named before near here. The shops nearby come under
 * them in stage 10. It opens two thirds up, so the photo is still seen, and to the top once the field is touched. One
 * press chooses and closes it.
 */
export function PlaceSheet({
  of = 'draft',
  target,
  typed = '',
  tall = false,
  over,
  dim = of === 'meal',
  onClose,
}: {
  /** Whose place it changes. */
  readonly of?: 'draft' | 'meal'
  /** The meal, when it is not the one of the strip. */
  readonly target?: Meal
  /** What is typed as it opens, the keyboard up (the pattern typing). */
  readonly typed?: string
  /** Opens to the top at once: there is no photo to keep in sight (recording.md). */
  readonly tall?: boolean
  /** The stretch of the photo it comes up over. */
  readonly over?: Span
  /** Dims the page above it: not a photo that is still being looked at. */
  readonly dim?: boolean
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const state = useRecords()
  const { textSize } = useTheme()
  const large = textSize.startsWith('ax')
  const s = useSpace()
  const [text, setText] = useState(typed)
  const [wide, setWide] = useState(tall || typed !== '')
  const [keyboard, setKeyboard] = useState(typed !== '')
  const { position, area } = state
  const meal = target ?? state.meal
  const shops = offeredShops(state)
  const current: Place =
    of === 'meal' ? (meal?.place ?? { type: 'none' }) : shotPlace(state)
  const choose = (place: Place) => {
    sheet.current?.leave(() => {
      if (of === 'meal') changeMealPlace(place, meal ? mealKey(meal) : '')
      else choosePlace(place)
      onClose()
    })
  }
  const sheet = useRef<SheetHandle>(null)
  const name = text.trim()
  const found = name ? shops.filter((shop) => shop.includes(name)) : shops
  const notice = noticeOf(state, of, meal)
  return (
    <>
      <BottomSheet
        handle={sheet}
        onClose={onClose}
        height={wide ? 1 : sheetShare}
        dim={dim}
        over={over}
      >
        <View style={{ gap: s('space4') }}>
          {notice ? (
            <Text variant="footnote" color="inkSecondary">
              {notice}
            </Text>
          ) : null}
          {position === 'denied' ? (
            <View
              style={{
                alignItems: 'flex-end',
                marginTop: -s('space4'),
                marginBottom: -s('space2'),
              }}
            >
              <TextButton
                label={copy.place.openSettings}
                onPress={() =>
                  updateRecords({
                    permissions: { ...state.permissions, location: 'allowed' },
                  })
                }
              />
            </View>
          ) : null}
          <NameField
            value={text}
            onChange={setText}
            onFocus={() => {
              setWide(true)
              setKeyboard(false)
            }}
            onDone={() => {
              if (name) choose({ type: 'shop', name })
            }}
          />
          {name ? null : (
            <View
              style={{
                flexDirection: large ? 'column' : 'row',
                gap: large ? space.space2 : s('space3'),
              }}
            >
              <PlaceTile
                icon="home"
                name={copy.place.home}
                stacked={large}
                chosen={current.type === 'home'}
                onPress={() => choose({ type: 'home' })}
              />
              <AreaTile
                position={position}
                area={area}
                current={current}
                stacked={large}
                onChoose={choose}
              />
            </View>
          )}
        </View>
        {found.length > 0 || name ? (
          <View style={{ paddingTop: s(name ? 'space2' : 'space6') }}>
            {found.length === 0 ? null : (
              <Text variant="footnote" color="inkSecondary">
                {name ? copy.place.results : copy.place.recorded}
              </Text>
            )}
            {found.map((shop, index) => (
              <PlaceRow
                key={shop}
                testID={`place-shop-${index + 1}`}
                icon="shop"
                name={shop}
                chosen={samePlace(current, { type: 'shop', name: shop })}
                onPress={() => choose({ type: 'shop', name: shop })}
              />
            ))}
            {name && !shops.includes(name) ? (
              <PlaceRow
                icon="plus"
                name={name}
                note={copy.place.addNote}
                onPress={() => choose({ type: 'shop', name })}
              />
            ) : null}
          </View>
        ) : null}
        {keyboard ? <View style={{ height: keyboardHeight(screen) }} /> : null}
      </BottomSheet>
      {keyboard ? <KeyboardStandIn across={over !== undefined} /> : null}
    </>
  )
}
