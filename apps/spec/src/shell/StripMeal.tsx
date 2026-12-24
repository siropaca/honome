import { copy } from '@honome/copy'
import {
  capsuleInset,
  emWidth,
  quietMotion,
  stampSize,
  stripTextCap,
  textStyles,
} from '@honome/design'
import { useEffect, useRef } from 'react'
import { Animated, Easing, Pressable, View } from 'react-native'
import { DateStamp } from '../components/DateStamp'
import { Print } from '../components/Print'
import { Text } from '../components/Text'
import type { ScreenLayout } from '../frame/screen'
import { type Box, countUnsent, type Meal } from '../mock/records'
import {
  mealDay,
  mealKind,
  mealPlaceName,
  mealTime,
} from '../screens/record/placeWords'
import { tokenScale } from '../theme/textSize'
import { useTheme } from '../theme/theme'
import { stripFrame } from './barLayout'
import { addInset, wordsGap } from './Strip'

/** Size of a print in the strip. */
const printSize = 32

/** Between the prints of the strip. */
const printGap = 3

/** Between the prints and the date stamp pressed beside them. */
const stampGap = 8

/** Leading of the strip's two lines, in a height the OS fixes. */
const lineLeading = 1.22

/**
 * Where a kept shot lands on the strip: its first print.
 * @param screen - The screen.
 * @returns The print's place on the screen.
 */
export function stripPrintBox(screen: ScreenLayout): Box {
  const strip = stripFrame(screen)
  return {
    left: strip.left + capsuleInset.regular,
    top: screen.height - strip.bottom - strip.height / 2 - printSize / 2,
    width: printSize,
    height: printSize,
  }
}

/**
 * How wide a number of prints stands, with the gap after them.
 * @param count - Prints.
 * @returns Points.
 */
function printsWidth(count: number): number {
  return count > 0 ? count * (printSize + printGap) - printGap + wordsGap : 0
}

/**
 * How many prints stand beside the words: two, one where the words would not fit beside two (a
 * narrow strip, a long name, large text), none at the largest text size. The place's name is cut
 * only after the second print has given way (navigation.md "いまの食事の帯").
 * @param meal - The meal.
 * @param room - Width for the prints and the words.
 * @param words - Width of the widest line.
 * @param over - Width of the line over the place: 未送信 at its end is never cut for a print.
 * @param largest - The largest text size.
 * @returns The number.
 */
function fittingPrints(
  meal: Meal,
  room: number,
  words: number,
  over: number,
  largest: boolean,
): number {
  if (largest) return 0
  const most = Math.min(2, meal.dishes.length)
  if (printsWidth(most) + words <= room) return most
  return printsWidth(1) + over <= room ? 1 : 0
}

/** The newest prints of the meal. A print just landed shifts the one before it aside. */
function StripPrints({
  meal,
  count,
  kept,
  flying,
}: {
  readonly meal: Meal
  readonly count: number
  readonly kept: boolean
  /** The newest is still on its way: its place stays empty. */
  readonly flying: boolean
}) {
  const { reduceMotion } = useTheme()
  const still = reduceMotion || !kept
  const shift = useRef(new Animated.Value(still ? 1 : 0)).current
  const newest = meal.dishes[0]?.id
  // biome-ignore lint/correctness/useExhaustiveDependencies: plays again for each dish kept
  useEffect(() => {
    if (still) {
      shift.setValue(1)
      return
    }
    shift.setValue(0)
    Animated.timing(shift, {
      toValue: 1,
      duration: quietMotion.slideMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [newest, still])
  return (
    <View style={{ flexDirection: 'row', gap: printGap }}>
      {meal.dishes.slice(0, count).map((dish, i) => (
        <Animated.View
          key={dish.id}
          style={
            i === 0
              ? { opacity: flying ? 0 : 1 }
              : {
                  transform: [
                    {
                      translateX: shift.interpolate({
                        inputRange: [0, 1],
                        outputRange: [-(printSize + printGap), 0],
                      }),
                    },
                  ],
                }
          }
        >
          <Print photo={dish.photo} size={printSize} />
        </Animated.View>
      ))}
    </View>
  )
}

/**
 * The meal in いまの食事の帯, pressed to open its sheet. Two lines whatever is known of the
 * place: over, whose meal it is, when it began, and 未送信 while some of it is on this iPhone
 * only; under, the place in mincho with the whole width of its line (店名, 家, 地域名, or 場所なし
 * in pencil). For a beat after 保存 the lines say 「保存しました」 and where, with the date stamp
 * pressed beside the new print; from the second dish of a meal, without where unless this 保存
 * changed it (recording.md "保存したあと").
 */
export function StripMeal({
  meal,
  kept,
  flying,
  width,
  onPress,
}: {
  readonly meal: Meal
  readonly kept: boolean
  readonly flying: boolean
  /** Width of the strip. */
  readonly width: number
  readonly onPress: () => void
}) {
  const { textSize } = useTheme()
  const unsent = countUnsent(meal)
  const place = mealPlaceName(meal)
  const when =
    meal.day === 'today' ? mealTime(meal) : `${mealDay(meal)} ${mealTime(meal)}`
  const sending = unsent > 0 ? [copy.meal.unsent] : []
  const over = [mealKind(meal), when, ...sending].join(' · ')
  // Where it is stands under 保存しました for the first dish, and for one whose 保存 gave the whole
  // meal its place, with how many dishes it now holds for.
  const where =
    meal.dishes.length === 1
      ? [place]
      : meal.dishes[0]?.placeBefore
        ? [place, `${meal.dishes.length}${copy.meal.dishes}`]
        : []
  const afterKeep = [...where, ...sending]
  const large = tokenScale(textStyles.name, textSize, stripTextCap)
  const small = tokenScale(textStyles.caption, textSize, stripTextCap)
  const words = kept
    ? Math.max(
        emWidth(copy.strip.kept) * textStyles.name.size * large,
        emWidth(afterKeep.join(' · ')) * textStyles.caption.size * small,
      )
    : Math.max(
        emWidth(over) * textStyles.caption.size * small,
        emWidth(place) * textStyles.name.size * large,
      )
  const stampRoom = kept ? stampSize.stampStrip + stampGap : 0
  const room =
    width - capsuleInset.regular - addInset / 2 - wordsGap - 36 - stampRoom
  const count = fittingPrints(
    meal,
    room,
    words,
    kept ? 0 : emWidth(over) * textStyles.caption.size * small,
    textSize === 'ax5',
  )
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={
        kept
          ? [copy.strip.kept, ...afterKeep].join('、')
          : [
              mealKind(meal),
              place,
              when,
              `${meal.dishes.length}${copy.meal.dishes}`,
              ...sending,
            ].join('、')
      }
      accessibilityHint={copy.strip.openHint}
      accessibilityLiveRegion="polite"
      style={({ pressed }) => ({
        flex: 1,
        minWidth: 0,
        alignSelf: 'stretch',
        flexDirection: 'row',
        alignItems: 'center',
        gap: wordsGap,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      {count > 0 ? (
        <StripPrints meal={meal} count={count} kept={kept} flying={flying} />
      ) : null}
      {kept ? (
        <View
          style={{
            width: stampSize.stampStrip,
            marginLeft: count > 0 ? stampGap - wordsGap : 0,
          }}
        >
          {flying ? null : <DateStamp size={stampSize.stampStrip} />}
        </View>
      ) : null}
      <View style={{ flex: 1, minWidth: 0 }}>
        {kept ? (
          <Text
            variant="name"
            maxScale={stripTextCap}
            leading={lineLeading}
            numberOfLines={1}
            style={{ fontWeight: '600' }}
          >
            {copy.strip.kept}
          </Text>
        ) : null}
        {!kept || afterKeep.length > 0 ? (
          <Text
            variant="caption"
            color="inkSecondary"
            maxScale={stripTextCap}
            leading={lineLeading}
            numberOfLines={1}
          >
            {kept ? afterKeep.join(' · ') : over}
          </Text>
        ) : null}
        {kept ? null : (
          <Text
            variant="name"
            color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
            maxScale={stripTextCap}
            leading={lineLeading}
            numberOfLines={1}
            style={{ fontWeight: '600' }}
          >
            {place}
          </Text>
        )}
      </View>
    </Pressable>
  )
}
