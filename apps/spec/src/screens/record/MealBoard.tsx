import { copy } from '@honome/copy'
import { photo, pressGap, printGap, radius, space } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import { Animated, Easing, Pressable, View } from 'react-native'
import { EmptyPlace } from '../../components/PhotoCorners'
import { PhotoFill, Print } from '../../components/Print'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import type { Dish, Meal } from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'

/** Between the prints: one step, whatever the text size, so the page stays one grid. */
const gap = space[printGap]

/** How many prints stand in a row. */
export const boardColumns = 4

/**
 * The side of a print on a page of this width.
 * @param width - Width of the page.
 * @returns Points.
 */
export function cellSize(width: number): number {
  return (width - gap * (boardColumns - 1)) / boardColumns
}

/**
 * Where a print stands on a page of prints only, from the page's own corner.
 * @param index - Which print, from 0.
 * @param width - Width of the page.
 * @returns Its left and top.
 */
export function cellAt(
  index: number,
  width: number,
): { readonly left: number; readonly top: number } {
  const step = cellSize(width) + gap
  return {
    left: (index % boardColumns) * step,
    top: Math.floor(index / boardColumns) * step,
  }
}

/**
 * When a photo was taken, said as that: the line over the meal's place has a time too, when the
 * meal began (作り手の指摘、2026-12-24).
 * @param dish - The dish.
 * @returns The words (21:46に撮影).
 */
function takenAt(dish: Dish): string {
  return `${dish.time}${copy.meal.takenAt}`
}

/**
 * What a dish reads out: that it is a photo, its time, and that it is on this iPhone only.
 * @param dish - The dish.
 * @returns The words.
 */
function dishLabel(dish: Dish): string {
  const parts = [copy.meal.photo, takenAt(dish)]
  if (dish.sync === 'waiting') parts.push(copy.meal.unsent)
  return parts.join('、')
}

/** How much of the first row of small prints shows before the page is scrolled; a lone row, all. */
const peekShare = 0.45

/** The large photo is never lower than this, however large the text. */
const leadMin = 120

/** The large photo is cut to fill the page's width where this share of it or more would show. */
const fillShare = 0.9

/** How long the large photo takes to change into another. */
const changeMs = 320

/** The large photo. Another one comes up through it, so it is seen that it changed. */
function LeadPhoto({
  photo: shown,
  width,
  height,
}: {
  readonly photo: SamplePhoto
  readonly width: number
  readonly height: number
}) {
  const { reduceMotion } = useTheme()
  const [under, setUnder] = useState(shown)
  const v = useRef(new Animated.Value(1)).current
  useEffect(() => {
    if (under === shown) return
    v.setValue(0)
    const run = Animated.timing(v, {
      toValue: 1,
      duration: reduceMotion ? 0 : changeMs,
      easing: Easing.out(Easing.quad),
      useNativeDriver: false,
    })
    run.start(({ finished }) => {
      if (finished) setUnder(shown)
    })
    return () => run.stop()
  }, [under, shown, v, reduceMotion])
  const size = { width, height, borderRadius: radius.radiusPhoto }
  return (
    <View style={size}>
      <PhotoFill photo={under} style={size} />
      {under === shown ? null : (
        <Animated.View style={{ position: 'absolute', opacity: v }}>
          <PhotoFill photo={shown} style={size} />
        </Animated.View>
      )}
    </View>
  )
}

/**
 * この記録を取り消す; for a beat after a dish was taken back, that it was, so that a second press
 * does not take the one before too.
 */
export function UndoButton({
  undoing,
  onUndo,
}: {
  readonly undoing: boolean
  readonly onUndo: () => void
}) {
  if (!undoing)
    return <TextButton label={copy.meal.undo} color="shu" onPress={onUndo} />
  return (
    <View
      accessibilityLiveRegion="polite"
      style={{ minHeight: 44, justifyContent: 'center' }}
    >
      <Text variant="subhead" color="inkSecondary">
        {copy.meal.undone}
      </Text>
    </View>
  )
}

/**
 * The photos of a meal, laid as a page of an album: one photo as wide as the page, and under it
 * the others as small prints in rows of four. One dish and ten stand on the same page: only the
 * rows grow. The newest is large; pressing a print changes places with it. Under the large photo
 * stand when it was taken and, for the newest of いまの食事, この記録を取り消す; its name and 好み join that
 * line in stage 3. The large photo takes what is left once that line, and the head of the first
 * row of prints, have their room, so they are in view as the sheet opens on any screen and at any
 * text size (recording.md). On the iPhone Duo opened it is shown whole, narrower than the page
 * where it must be.
 */
export function MealBoard({
  meal,
  width,
  room,
  whole,
  chosen,
  onChoose,
  undo,
}: {
  readonly meal: Meal
  readonly width: number
  /** Height the board has before the sheet scrolls. */
  readonly room: number
  /** Show the large photo whole (the iPhone Duo opened). */
  readonly whole: boolean
  /** The dish shown large, when it is not the newest. */
  readonly chosen?: string
  readonly onChoose: (id: string) => void
  /** この記録を取り消す, beside the time of the newest; none for a meal that is over. */
  readonly undo?: ReactNode
}) {
  const s = useSpace()
  const [lineHeight, setLineHeight] = useState(44)
  const newest = meal.dishes[0]
  const lead = meal.dishes.find((d) => d.id === chosen) ?? newest
  if (!lead || !newest) return null
  const cell = cellSize(width)
  const small = meal.dishes.filter((d) => d !== lead)
  const peek =
    small.length > boardColumns ? cell * peekShare : small.length > 0 ? cell : 0
  // The sheet leaves 24pt over the button at its foot; the line of この記録を取り消す wants more.
  const foot = undo && small.length === 0 ? space[pressGap] - space.space6 : 0
  const height = Math.min(
    width / photo.photoCapture,
    Math.max(leadMin, room - lineHeight - peek - foot),
  )
  const wholeWidth = height * photo.photoCapture
  const leadWidth = whole && wholeWidth < width * fillShare ? wholeWidth : width
  const note =
    lead.sync === 'waiting'
      ? `${takenAt(lead)} · ${copy.meal.unsent}`
      : takenAt(lead)
  return (
    <View style={{ paddingBottom: foot }}>
      <View
        accessible
        accessibilityRole="image"
        accessibilityLabel={
          lead === newest
            ? `${copy.meal.latest}、${dishLabel(lead)}`
            : dishLabel(lead)
        }
      >
        <LeadPhoto photo={lead.photo} width={leadWidth} height={height} />
      </View>
      <View
        onLayout={(e) => setLineHeight(e.nativeEvent.layout.height)}
        style={{
          minHeight: 44,
          flexDirection: 'row',
          flexWrap: 'wrap',
          alignItems: 'center',
          alignContent: 'center',
          justifyContent: 'space-between',
          columnGap: s('space3'),
        }}
      >
        <Text variant="caption" color="inkSecondary" aria-hidden>
          {note}
        </Text>
        {lead === newest ? undo : null}
      </View>
      {small.length > 0 ? (
        <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap }}>
          {small.map((dish) => (
            <Pressable
              key={dish.id}
              onPress={() => onChoose(dish.id)}
              accessibilityRole="button"
              accessibilityLabel={dishLabel(dish)}
              accessibilityHint={copy.meal.showHint}
              style={({ pressed }) => ({ opacity: pressed ? 0.8 : 1 })}
            >
              <Print photo={dish.photo} size={cell} />
            </Pressable>
          ))}
        </View>
      ) : null}
    </View>
  )
}

/**
 * The page the camera's shots are pasted on, facing the finder on the iPhone Duo opened: small
 * prints in the order they were taken, then the place the next one goes into.
 */
export function PastingBoard({
  dishes,
  width,
  hideLast,
}: {
  /** Newest first. */
  readonly dishes: readonly Dish[]
  readonly width: number
  /** The newest is still flying to its place. */
  readonly hideLast: boolean
}) {
  const cell = cellSize(width)
  const inOrder = [...dishes].reverse()
  return (
    <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap }}>
      {inOrder.map((dish, i) => (
        <View
          key={dish.id}
          accessible
          accessibilityRole="image"
          accessibilityLabel={dishLabel(dish)}
          style={{
            opacity: hideLast && i === inOrder.length - 1 ? 0 : 1,
          }}
        >
          <Print photo={dish.photo} size={cell} />
        </View>
      ))}
      <View aria-hidden>
        <EmptyPlace size={cell} icon="photo" />
      </View>
    </View>
  )
}
