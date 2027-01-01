import { copy } from '@honome/copy'
import {
  capsuleInset,
  emWidth,
  quietMotion,
  radius,
  stripTextCap,
  textStyles,
} from '@honome/design'
import { useEffect, useRef } from 'react'
import { Animated, Easing, Pressable, View } from 'react-native'
import { Print } from '../components/Print'
import { Slip } from '../components/Slip'
import { Text } from '../components/Text'
import type { ScreenLayout } from '../frame/screen'
import { type Box, countUnsent, type Meal, useRecords } from '../mock/records'
import { useSync } from '../mock/sync'
import {
  isAfterMidnight,
  mealKind,
  mealPlaceName,
  mealTime,
  recordMealDay,
} from '../screens/record/placeWords'
import { tokenScale } from '../theme/textSize'
import { useTheme } from '../theme/theme'
import { stripFrame } from './barLayout'
import { addInset, wordsGap } from './Strip'
import { Swap } from './Swap'

/** Size of a print in the strip. */
const printSize = 32

/** How far each older print of the stack shows past the one over it. */
const printStep = 10

/** Most prints the stack shows. */
const maxPrints = 3

/** The paper edge that parts a print from the one under it. */
const printEdge = 1.5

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
 * How wide a stack of prints stands, with the gap after it.
 * @param count - Prints.
 * @returns Points.
 */
function printsWidth(count: number): number {
  return count > 0 ? printSize + (count - 1) * printStep + wordsGap : 0
}

/**
 * How many prints are stacked beside the words: up to three, fewer where the words would not fit
 * (a narrow strip, a long name, large text), none at the largest text size. The place's name is
 * cut only after the prints under the newest have given way (navigation.md "いまの食事の帯").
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
  for (let n = Math.min(maxPrints, meal.dishes.length); n > 0; n--) {
    if (printsWidth(n) + words <= room) return n
  }
  return printsWidth(1) + over <= room ? 1 : 0
}

/** The newest prints of the meal, stacked with the newest on top. One just landed shifts the others. */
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
  const { colors, reduceMotion } = useTheme()
  const still = reduceMotion || !kept
  const shift = useRef(new Animated.Value(still ? 1 : 0)).current
  const newest = meal.dishes[0]?.id
  // Plays again for each dish kept.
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
    <View
      style={{
        width: printSize + (count - 1) * printStep,
        height: printSize,
      }}
    >
      {meal.dishes.slice(0, count).map((dish, i) => (
        <Animated.View
          key={dish.id}
          style={{
            position: 'absolute',
            left: i * printStep,
            zIndex: count - i,
            borderRadius: radius.radiusPhoto,
            // Only the seam over the next print: around the stack it would stand off the glass.
            boxShadow:
              i < count - 1
                ? `${printEdge}px 0 0 0 ${colors.paper}`
                : undefined,
            opacity: i === 0 && flying ? 0 : 1,
            transform: [
              {
                translateX:
                  i === 0
                    ? 0
                    : shift.interpolate({
                        inputRange: [0, 1],
                        outputRange: [-printStep, 0],
                      }),
              },
            ],
          }}
        >
          {dish.photo ? (
            <Print photo={dish.photo} size={printSize} />
          ) : (
            <Slip width={printSize} covered={i > 0} />
          )}
        </Animated.View>
      ))}
    </View>
  )
}

/**
 * The meal in いまの食事の帯, pressed anywhere up to the ＋ to open its sheet (作り手の指摘、
 * 2026-12-27). Two lines whatever is known of the
 * place: over, whose meal it is, when it began, and 未送信 while some of it is on this iPhone
 * only; under, the place in mincho with the whole width of its line (店名, 家, 地域名, or 場所なし
 * in pencil). For a beat after 保存 the lines say 「保存しました」 and where; from the second dish of a
 * meal, without where unless this 保存 changed it (recording.md "保存したあと"). Once the meal is
 * over it asks how it was, with the place over the question (compare.md "そのときの好み").
 */
export function StripMeal({
  meal,
  kept,
  flying,
  width,
  received,
  onPress,
}: {
  readonly meal: Meal
  readonly kept: boolean
  readonly flying: boolean
  /** Width of the strip. */
  readonly width: number
  readonly received?: ReadonlySet<string>
  readonly onPress: () => void
}) {
  const { textSize } = useTheme()
  const unsent = countUnsent(meal)
  const place = mealPlaceName(meal)
  const time = mealTime(meal)
  const when =
    meal.day === 'today' && (meal.now || !isAfterMidnight(time))
      ? time
      : `${recordMealDay(meal)} ${time}`
  // Asking how it was, the place goes over the question; with none, which meal it was still does.
  const asks = meal.asks === true && !meal.now
  const sync = useSync()
  const { online } = useRecords()
  const canWait =
    !asks &&
    !sync.expired &&
    sync.progress?.kind !== 'stuck' &&
    (sync.progress?.kind === 'waiting' || !online)
  const sending =
    unsent > 0 ? [canWait ? copy.sync.later : copy.meal.unsent] : []
  const about = asks && meal.place.type !== 'none' ? place : mealKind(meal)
  const tail = [when, ...sending].join(' · ')
  const over = `${about} · ${tail}`
  const under = asks ? copy.dish.feelingAsk : place
  // Where it is stands under 保存しました for the first dish, and for one whose 保存 gave the whole
  // meal its place, with how many dishes it now holds for.
  const where =
    meal.dishes.length === 1
      ? [place]
      : meal.dishes[0]?.movedMeal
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
        emWidth(under) * textStyles.name.size * large,
      )
  const room = width - capsuleInset.regular - addInset / 2 - wordsGap - 36
  const prints = meal.dishes.filter(
    ({ id }) => !sync.photos?.has(id) && (received?.has(id) ?? true),
  )
  const count = Math.min(
    prints.length,
    fittingPrints(
      meal,
      room,
      words,
      // A place over the question gives way before the time, 未同期 and the last print do.
      kept
        ? 0
        : emWidth(asks ? ` · ${tail}` : over) * textStyles.caption.size * small,
      textSize === 'ax5',
    ),
  )
  return (
    <Pressable
      role="button"
      testID="strip-meal"
      onPress={onPress}
      style={({ pressed }) => ({
        flex: 1,
        minWidth: 0,
        alignSelf: 'stretch',
        flexDirection: 'row',
        alignItems: 'center',
        gap: wordsGap,
        paddingLeft: capsuleInset.regular,
        paddingRight: wordsGap,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      {count > 0 ? (
        <StripPrints
          meal={{ ...meal, dishes: prints }}
          count={count}
          kept={kept}
          flying={flying}
        />
      ) : null}
      <Swap what={kept ? 'kept' : `${about} ${under}`}>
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
        {!kept ? (
          <View style={{ flexDirection: 'row' }}>
            <Text
              variant="caption"
              color="inkSecondary"
              maxScale={stripTextCap}
              leading={lineLeading}
              numberOfLines={1}
              style={{ flexShrink: 1, minWidth: 0 }}
            >
              {about}
            </Text>
            <Text
              variant="caption"
              color="inkSecondary"
              maxScale={stripTextCap}
              leading={lineLeading}
              numberOfLines={1}
              style={{ flexShrink: 0, whiteSpace: 'pre' } as object}
            >
              {` · ${tail}`}
            </Text>
          </View>
        ) : afterKeep.length > 0 ? (
          <Text
            variant="caption"
            color="inkSecondary"
            maxScale={stripTextCap}
            leading={lineLeading}
            numberOfLines={1}
          >
            {afterKeep.join(' · ')}
          </Text>
        ) : null}
        {kept ? null : (
          <Text
            variant="name"
            color={
              !asks && meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'
            }
            maxScale={stripTextCap}
            leading={lineLeading}
            numberOfLines={1}
            style={{ fontWeight: '600' }}
          >
            {under}
          </Text>
        )}
      </Swap>
    </Pressable>
  )
}
