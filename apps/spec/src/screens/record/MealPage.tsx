import { copy } from '@honome/copy'
import { controlMaxWidth, screenMargin } from '@honome/design'
import { type ComponentRef, type RefObject, useRef, useState } from 'react'
import { ScrollView, View } from 'react-native'
import { Text } from '../../components/Text'
import { type Box, joinedMeal, useRecords } from '../../mock/records'
import { useSpace } from '../../theme/theme'
import { type CaptureLayout, saveHalf, shutterSize } from './captureLayout'
import { cellAt, cellSize, PastingBoard } from './MealBoard'
import { isLocating, mealLine, placeName } from './placeWords'

/**
 * The page facing the finder on the iPhone Duo opened (layouts.md): the meal the shots go into,
 * with its place, the prints pasted so far and the place of the next one. For a beat after 保存
 * its first line says so. The meal's name stays while its prints scroll, the newest in view.
 */
export function MealPage({
  layout,
  foot,
  nextCell,
}: {
  readonly layout: CaptureLayout
  /** Height of the shutter, or of the place's line and 保存, at the foot of the page. */
  readonly foot: number
  /** Told where the next print goes, for the shot to fly there. */
  readonly nextCell: RefObject<Box | null>
}) {
  const state = useRecords()
  const s = useSpace()
  const [head, setHead] = useState(0)
  const meal = joinedMeal(state)
  const { answers } = layout
  const width = Math.min(answers.width - screenMargin * 2, controlMaxWidth)
  const left = answers.left + (answers.width - width) / 2
  const top = answers.top + (answers.top === 0 ? layout.bar.top : 0) + 12
  const count = meal?.dishes.length ?? 0
  const cell = cellAt(count, width)
  const size = cellSize(width)
  /** Room for the page above what stands at its foot. */
  const roomOver = (height: number) =>
    answers.top +
    answers.height -
    top -
    head -
    layout.thumb -
    height +
    saveHalf -
    12
  // Once the shot is on the page, its foot (the place after it) is in view over the shutter.
  const scrolled = Math.max(
    0,
    cellAt(count + 1, width).top + size - roomOver(shutterSize),
  )
  const scroll = useRef<ComponentRef<typeof ScrollView>>(null)
  nextCell.current = {
    left: left + cell.left,
    top: top + head + cell.top - scrolled,
    width: size,
    height: size,
  }
  const place =
    meal?.place ??
    state.draft?.place ??
    (state.position === 'known'
      ? ({ type: 'area', name: state.area } as const)
      : ({ type: 'none' } as const))
  // The place's line under the photo says the same.
  const finding =
    place.type === 'none' &&
    (meal ? isLocating(meal) : state.position === 'locating')
  return (
    <View
      pointerEvents="box-none"
      style={{ position: 'absolute', top, left, width }}
    >
      <View
        onLayout={(e) => setHead(e.nativeEvent.layout.height)}
        style={{ paddingBottom: s('space4') }}
      >
        <Text
          variant="caption"
          color="inkSecondary"
          accessibilityLiveRegion="polite"
        >
          {state.said === 'kept' || state.said === 'rollFailed'
            ? copy.strip[state.said]
            : meal
              ? mealLine(meal)
              : `${copy.meal.fresh} · ${copy.meal.today}`}
        </Text>
        <Text
          variant="title"
          color={place.type === 'none' ? 'inkPlaceholder' : 'ink'}
          accessibilityRole="header"
          numberOfLines={2}
        >
          {finding ? copy.place.locating : placeName(place)}
        </Text>
      </View>
      <ScrollView
        ref={scroll}
        onLayout={() => scroll.current?.scrollToEnd({ animated: false })}
        onContentSizeChange={() =>
          scroll.current?.scrollToEnd({ animated: false })
        }
        style={{
          height: roomOver(foot),
        }}
        showsVerticalScrollIndicator={false}
      >
        <PastingBoard
          dishes={meal?.dishes ?? []}
          width={width}
          hideLast={state.flight !== null}
        />
      </ScrollView>
    </View>
  )
}
