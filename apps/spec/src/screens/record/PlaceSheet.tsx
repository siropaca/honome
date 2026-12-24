import { copy } from '@honome/copy'
import { type IconName, line, radius, space, textStyles } from '@honome/design'
import { useState } from 'react'
import { Pressable, TextInput, type TextStyle, View } from 'react-native'
import { BottomSheet } from '../../components/BottomSheet'
import { Icon } from '../../components/Icon'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import {
  changeMealPlace,
  choosePlace,
  isDecided,
  offeredShops,
  openMeal,
  type Place,
  type Records,
  samePlace,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { fontOf, useSpace, useTheme } from '../../theme/theme'
import { mealKind, placeName } from './placeWords'

/** How much of the screen the sheet takes until its field is touched (place.md). */
const sheetShare = 0.66

/**
 * What choosing will do, said over the choices (place.md "知らせ").
 * @param state - The state.
 * @param of - Whose place it is.
 * @returns The words, or nothing when choosing only sets the place.
 */
function noticeOf(state: Records, of: 'draft' | 'meal'): string | undefined {
  const { meal, position, draft } = state
  if (of === 'meal')
    return meal && meal.dishes.length > 1
      ? `${copy.place.mealBefore}${meal.dishes.length}${copy.place.mealAfter}`
      : undefined
  const joined = openMeal(state)
  if (joined && isDecided(joined.place))
    return `${mealKind(joined)}${copy.place.ladderBefore}${placeName(joined.place)}${copy.place.ladderAfter}`
  if (joined)
    return `${copy.place.wholeBefore}${mealKind(joined)}${copy.place.wholeOf}${joined.dishes.length + 1}${copy.place.wholeAfter}`
  if (draft?.place.type !== 'none') return undefined
  if (position === 'denied' || position === 'missing')
    return copy.place.noPosition
  return position === 'unnamed' ? copy.place.unnamed : undefined
}

/** The field a shop's name is typed in. */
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
      <Icon name="shop" size={20} color="inkSecondary" />
      <TextInput
        value={value}
        onChangeText={onChange}
        onFocus={onFocus}
        placeholder={copy.place.field}
        placeholderTextColor={colors.inkSecondary}
        accessibilityLabel={copy.place.field}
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
          onPress={() => onChange('')}
          accessibilityRole="button"
          accessibilityLabel={copy.place.clear}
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
 * 家 or the area: always there under the field, whatever else can be chosen. Two tiles side by
 * side; with large text two low rows, so the first shop named before still shows under them.
 */
function PlaceTile({
  icon,
  name,
  hint,
  chosen,
  stacked,
  onPress,
}: {
  readonly icon: IconName
  readonly name: string
  readonly hint?: string
  readonly chosen: boolean
  /** Large text: a low row, one over the other. */
  readonly stacked: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  const mark = (
    <Icon name={icon} size={22} color={chosen ? 'ink' : 'inkSecondary'} />
  )
  const check = chosen ? <Icon name="check" size={18} /> : null
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={name}
      accessibilityHint={hint}
      accessibilityState={{ selected: chosen }}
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
          <Text variant="name" numberOfLines={1}>
            {name}
          </Text>
        </>
      )}
    </Pressable>
  )
}

/** One row of the list: a shop named before, or the shop to add. */
function PlaceRow({
  icon,
  name,
  note,
  chosen = false,
  onPress,
}: {
  readonly icon: IconName
  readonly name: string
  readonly note?: string
  readonly chosen?: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityHint={note}
      accessibilityState={{ selected: chosen }}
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
 * 場所を変更, over the preview for the shot in it, or from the sheet of いまの食事 for the whole
 * meal (place.md "場所の変更"). Until the shops nearby come from a map
 * (stage 10), it holds a field to name the shop, 家 and the area as two places to press, and the
 * shops named before near here; until there is one, a line says that they will be found here. It
 * opens two thirds up, so the photo is still seen, and to the top once the field is touched. One
 * press chooses and closes it.
 */
export function PlaceSheet({
  of = 'draft',
  typed = '',
  onClose,
}: {
  /** Whose place it changes. */
  readonly of?: 'draft' | 'meal'
  /** What is typed as it opens, the keyboard up (the pattern typing). */
  readonly typed?: string
  readonly onClose: () => void
}) {
  const state = useRecords()
  const { textSize } = useTheme()
  const large = textSize.startsWith('ax')
  const s = useSpace()
  const [text, setText] = useState(typed)
  const [wide, setWide] = useState(typed !== '')
  const [keyboard, setKeyboard] = useState(typed !== '')
  const { draft, meal, position, area } = state
  const shops = offeredShops(state)
  const current = (of === 'meal' ? meal : draft)?.place ?? {
    type: 'none' as const,
  }
  const choose = (place: Place) => {
    if (of === 'meal') changeMealPlace(place)
    else choosePlace(place)
    onClose()
  }
  const name = text.trim()
  const found = name ? shops.filter((shop) => shop.includes(name)) : shops
  const notice = noticeOf(state, of)
  const named = position === 'known' || position === 'locating'
  return (
    <>
      <BottomSheet
        label={copy.place.change}
        closeLabel={copy.nav.close}
        onClose={onClose}
        height={wide ? 1 : sheetShare}
        dim={of === 'meal'}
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
                alignItems: 'flex-start',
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
              {named ? (
                <PlaceTile
                  icon="pin"
                  name={area}
                  hint={copy.place.areaHint}
                  stacked={large}
                  chosen={current.type === 'area'}
                  onPress={() => choose({ type: 'area', name: area })}
                />
              ) : null}
            </View>
          )}
          {shops.length === 0 && !name && named ? (
            <Text variant="footnote" color="inkSecondary">
              {copy.place.hint}
            </Text>
          ) : null}
        </View>
        {found.length > 0 || name ? (
          <View style={{ paddingTop: s(name ? 'space2' : 'space6') }}>
            {name ? null : (
              <Text
                variant="footnote"
                color="inkSecondary"
                accessibilityRole="header"
              >
                {copy.place.recorded}
              </Text>
            )}
            {found.map((shop) => (
              <PlaceRow
                key={shop}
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
        {keyboard ? <View style={{ height: keyboardHeight }} /> : null}
      </BottomSheet>
      {keyboard ? <KeyboardStandIn /> : null}
    </>
  )
}
