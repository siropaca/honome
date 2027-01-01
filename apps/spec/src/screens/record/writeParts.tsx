import { copy } from '@honome/copy'
import { emWidth, line, space, textStyles } from '@honome/design'
import { type ReactNode, type Ref, type RefObject, useState } from 'react'
import {
  Pressable,
  type TextInputInstance,
  View,
  type ViewInstance,
} from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { SymbolMark } from '../../components/Logo'
import { cornersPath } from '../../components/PhotoCorners'
import { SelectionRibbon } from '../../components/Ribbon'
import { Rule } from '../../components/Rule'
import { Slip } from '../../components/Slip'
import { Spinner } from '../../components/Spinner'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import type { Place, Position } from '../../mock/records'
import { writeName } from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { placeName, whyNoPlace } from './placeWords'
import { WritingField } from './WritingField'

/** The photo of a dish on the page, or what stands in its place. */
export const slotSize = 104

/** The same in a row of the left page of a book. */
const rowSlotSize = 72

/** The symbol in an empty place for a photo, against its side (direction.md). */
const markShare = 0.4

/** The row over the name: what it is, and, of several dishes, the 「…」 of each. */
const nameHeadHeight = 28

/** From this size of text on, the name goes under the photo: beside it its lines would be cut up. */
const stackedScale = 1.3

/** The line of the place, as it is on one line. */
const placeLineHeight = 44

/**
 * What the field holds after a change. 完了 on the keyboard puts one line break in and leaves the
 * name as it is; several lines pasted become one, a blank between them, as there is no memo here.
 * @param name - The name before.
 * @param text - The text of the field.
 * @returns The name, and whether 完了 was pressed.
 */
function typedName(
  name: string,
  text: string,
): { readonly name: string; readonly done: boolean } {
  if (text !== name && text.replace('\n', '') === name)
    return { name, done: true }
  const lines = text.split(/[\n\r\u2028\u2029]+/u).filter((part) => part !== '')
  return { name: lines.join(' '), done: false }
}

/**
 * The place at the head of the meal (place.md "場所の行"): its name, and 場所を変更, whose words alone
 * take a press. Why it is not known is told under it. Of a meal a dish is added to, only its name.
 */
export function PlaceLine({
  name,
  place,
  position,
  onChange,
}: {
  /** In place of the name of `place`. */
  readonly name?: string
  readonly place: Place
  readonly position: Position
  /** Without it the place is the meal's, and is changed there. */
  readonly onChange?: () => void
}) {
  const unknown = place.type === 'none'
  const locating = unknown && position === 'locating' && onChange !== undefined
  const why = unknown && onChange ? whyNoPlace(position, false) : undefined
  return (
    <View>
      <View
        style={{
          minHeight: placeLineHeight,
          flexDirection: 'row',
          alignItems: 'center',
          columnGap: space.space4,
        }}
      >
        <View
          style={{
            flex: 1,
            minWidth: 0,
            flexDirection: 'row',
            alignItems: 'center',
            gap: space.space2,
          }}
        >
          {locating ? <Spinner size={18} /> : null}
          <Text
            variant={locating ? 'body' : 'title'}
            color={
              locating ? 'inkSecondary' : unknown ? 'inkPlaceholder' : 'ink'
            }
            style={{ flexShrink: 1 }}
          >
            {locating ? copy.place.locating : (name ?? placeName(place))}
          </Text>
        </View>
        {onChange ? (
          <TextButton
            label={copy.place.change}
            testID="write-place"
            onPress={onChange}
          />
        ) : null}
      </View>
      {why ? (
        <Text variant="caption" color="inkSecondary">
          {why}
        </Text>
      ) : null}
    </View>
  )
}

/**
 * What stands in the place of the photo: the name as it will be in 日々, set while it is written,
 * and before that the empty place, held by photo corners with the symbol between them (作り手の指摘、
 * 2026-12-10).
 */
export function NameSlot({
  name,
  size = slotSize,
}: {
  readonly name: string
  readonly size?: number
}) {
  const { colors } = useTheme()
  if (name.trim()) return <Slip name={name.trim()} width={size} />
  return (
    <View
      style={{
        width: size,
        height: size,
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <Svg width={size} height={size} style={{ position: 'absolute' }}>
        <Path
          d={cornersPath(size, size, Math.round(size * 0.17), {
            top: 1,
            side: 1,
          })}
          stroke={colors.inkPlaceholder}
          strokeWidth={1.25}
          fill="none"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </Svg>
      <SymbolMark size={Math.round(size * markShare)} color="rule" />
    </View>
  )
}

/**
 * The name of a dish, over a line: what is asked while it is empty, and an example under it, which
 * stays while it is written (recording.md "名前の欄").
 */
export function NameEntry({
  name,
  writing,
  field,
  trailing,
  onWriting,
  onHeight,
}: {
  readonly name: string
  readonly writing: boolean
  readonly field: RefObject<TextInputInstance | null>
  /** At the end of the row over the name. */
  readonly trailing?: ReactNode
  readonly onWriting: (writing: boolean) => void
  readonly onHeight?: (height: number) => void
}) {
  const { colors, textSize } = useTheme()
  const [width, setWidth] = useState(0)
  // One line (layouts.md "小さな画面"), a step smaller where it would not be; larger text wraps.
  const small =
    width > 0 &&
    tokenScale(textStyles.caption, textSize) <= 1 &&
    emWidth(copy.write.example) * textStyles.caption.size > width
  return (
    <View onLayout={(event) => setWidth(event.nativeEvent.layout.width)}>
      <View
        style={{
          minHeight: nameHeadHeight,
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-between',
        }}
      >
        <Text variant="footnote" color="inkSecondary">
          {copy.write.name}
        </Text>
        {trailing}
      </View>
      <View
        style={{
          paddingVertical: space.space1,
          borderBottomWidth: line.hairline,
          borderBottomColor: colors.inkPlaceholder,
        }}
      >
        <WritingField
          ref={field}
          variant="nameField"
          value={name}
          placeholder={copy.write.ask}
          placeholderColor="inkPlaceholder"
          onHeight={onHeight}
          onChangeText={(text) => {
            const typed = typedName(name, text)
            writeName(typed.name)
            if (typed.done) field.current?.blur()
          }}
          onFocus={() => onWriting(true)}
          onBlur={() => onWriting(false)}
        />
      </View>
      {writing || !name.trim() ? (
        <Text
          variant={small ? 'caption2' : 'caption'}
          color="inkSecondary"
          style={{ paddingTop: space.space1 }}
        >
          {copy.write.example}
        </Text>
      ) : null}
    </View>
  )
}

/**
 * One dish of the page: its photo or what stands in its place at the left, its name at the right,
 * and under both what else is written of it. On the facing page of a book, and with large text,
 * the name goes under the photo.
 */
export function DishEntry({
  slot,
  slotRef,
  stacked,
  onPress,
  children,
  under,
}: {
  readonly slot: ReactNode
  readonly slotRef?: Ref<ViewInstance>
  readonly stacked: boolean
  /** Pressed beside the words: goes on writing. */
  readonly onPress: () => void
  /** The name. */
  readonly children: ReactNode
  readonly under?: ReactNode
}) {
  return (
    <View style={{ gap: space.space4 }}>
      <Pressable
        testID="write-slip"
        onPress={onPress}
        style={{
          flexDirection: stacked ? 'column' : 'row',
          alignItems: 'flex-start',
          gap: space.space4,
        }}
      >
        <View ref={slotRef}>{slot}</View>
        <View
          style={stacked ? { alignSelf: 'stretch' } : { flex: 1, minWidth: 0 }}
        >
          {children}
        </View>
      </Pressable>
      {under}
    </View>
  )
}

/** A dish as a row of the left page of a book, the one written on the facing page marked. */
export function DishRow({
  slot,
  name,
  chosen,
}: {
  readonly slot?: ReactNode
  readonly name: string
  readonly chosen: boolean
}) {
  const written = name.trim()
  return (
    <View>
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          gap: space.space3,
          paddingBottom: space.space3,
        }}
      >
        {slot ?? <NameSlot name={name} size={rowSlotSize} />}
        <Text
          variant="name"
          color={written ? 'ink' : 'inkPlaceholder'}
          numberOfLines={2}
          style={{ flex: 1, minWidth: 0 }}
        >
          {written || copy.dish.unnamed}
        </Text>
        {chosen ? <SelectionRibbon /> : null}
      </View>
      <Rule />
    </View>
  )
}

/**
 * Whether the name goes under the photo.
 * @returns True with large text.
 */
export function useStacked(): boolean {
  const { textSize } = useTheme()
  return tokenScale(textStyles.nameField, textSize) >= stackedScale
}
