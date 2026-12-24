import { copy } from '@honome/copy'
import { printGap, space } from '@honome/design'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { Icon } from '../../components/Icon'
import { Menu } from '../../components/Menu'
import { Overlay } from '../../components/Overlay'
import { EmptyPlace } from '../../components/PhotoCorners'
import { PhotoViewer } from '../../components/PhotoViewer'
import { Print } from '../../components/Print'
import { Text } from '../../components/Text'
import { ZoomMark } from '../../components/ZoomMark'
import {
  type Dish,
  type Meal,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { useSpace } from '../../theme/theme'

/** Between the prints: one step, whatever the text size, so the page stays one grid. */
const gap = space[printGap]

/** How many prints stand in a row beside the finder. */
export const boardColumns = 4

/** How many photos stand in a row of the meal's sheet, however many there are. */
const sheetColumns = 2

/** The place 「…」 takes a press in (HIG: 44pt), and its dots. */
const moreSize = 44
const moreIcon = 20

/** Least height of the line under a photo. */
const lineHeight = 36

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
 * @param last - Whether it is the last one taken.
 * @returns The words.
 */
function dishLabel(dish: Dish, last = false): string {
  const parts = [last ? copy.meal.latest : copy.meal.photo, takenAt(dish)]
  if (dish.sync === 'waiting') parts.push(copy.meal.unsent)
  return parts.join('、')
}

/**
 * 「…」 at the end of the line under a photo, and its menu: what can be done with that dish. In
 * this stage it is 記録から外す alone; 編集する, which opens the dish's card, joins it in stage 3.
 */
function DishMore({
  dish,
  name,
}: {
  readonly dish: Dish
  readonly name: string
}) {
  const { dishMenu } = useRecords()
  const button = useRef<ViewInstance>(null)
  const close = () => updateRecords({ dishMenu: null })
  return (
    <>
      <Pressable
        ref={button}
        onPress={() => updateRecords({ dishMenu: dish.id })}
        accessibilityRole="button"
        accessibilityLabel={`${name}、${copy.meal.more}`}
        style={({ pressed }) => ({
          width: moreSize,
          height: moreSize,
          // The dots end where the photo ends, and the line stays lower than the place to press.
          marginRight: (moreIcon - moreSize) / 2,
          marginVertical: (lineHeight - moreSize) / 2,
          alignItems: 'center',
          justifyContent: 'center',
          opacity: pressed ? 0.6 : 1,
        })}
      >
        <Icon name="more" size={moreIcon} color="inkSecondary" />
      </Pressable>
      {dishMenu === dish.id ? (
        <Overlay>
          <Menu
            items={[
              {
                label: copy.meal.remove,
                icon: 'exclude',
                destructive: true,
                onPress: () =>
                  updateRecords({ dishMenu: null, removing: dish.id }),
              },
            ]}
            from={button}
            closeLabel={copy.nav.close}
            onClose={close}
          />
        </Overlay>
      ) : null}
    </>
  )
}

/**
 * The photos of a meal, newest first, every one of the same size: none of them is worth more for
 * having been taken last (作り手の指摘、2026-12-24). One dish and ten stand on the same grid: only
 * the rows grow. Under each stands when it was taken and, for いまの食事, its 「…」 at the right
 * end; its name and 好み join that line in stage 3. Pressing a photo shows it large.
 */
export function MealBoard({
  meal,
  width,
}: {
  readonly meal: Meal
  readonly width: number
}) {
  const s = useSpace()
  const { dishShown } = useRecords()
  const cell = (width - gap * (sheetColumns - 1)) / sheetColumns
  return (
    <View
      style={{
        flexDirection: 'row',
        flexWrap: 'wrap',
        columnGap: gap,
        rowGap: s('space3'),
      }}
    >
      {meal.dishes.map((dish, i) => {
        const name = dishLabel(dish, i === 0)
        const words = [
          dish.time,
          copy.meal.takenAt,
          ...(dish.sync === 'waiting' ? [` · ${copy.meal.unsent}`] : []),
        ]
        return (
          <View key={dish.id} style={{ width: cell }}>
            <Pressable
              onPress={() => updateRecords({ dishShown: dish.id })}
              accessibilityRole="imagebutton"
              accessibilityLabel={name}
              accessibilityHint={copy.meal.showHint}
            >
              <Print photo={dish.photo} size={cell} />
              <ZoomMark />
            </Pressable>
            {dishShown === dish.id ? (
              <PhotoViewer
                photo={dish.photo}
                label={name}
                closeLabel={copy.nav.close}
                onClose={() => updateRecords({ dishShown: null })}
              />
            ) : null}
            <View
              style={{
                minHeight: lineHeight,
                flexDirection: 'row',
                alignItems: 'center',
              }}
            >
              <View
                aria-hidden
                style={{ flex: 1, flexDirection: 'row', flexWrap: 'wrap' }}
              >
                {words.map((word) => (
                  <Text key={word} variant="caption" color="inkSecondary">
                    {word}
                  </Text>
                ))}
              </View>
              {meal.now ? <DishMore dish={dish} name={name} /> : null}
            </View>
          </View>
        )
      })}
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
