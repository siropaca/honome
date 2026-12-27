import { copy } from '@honome/copy'
import { printGap, space } from '@honome/design'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { Icon } from '../../components/Icon'
import { Menu } from '../../components/Menu'
import { Overlay } from '../../components/Overlay'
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
import { DishLines } from './DishLines'

/** Between the prints: one step, whatever the text size, so the page stays one grid. */
const gap = space[printGap]

/** How many photos stand in a row of the meal's sheet, however many there are. */
const sheetColumns = 2

/** The place 「…」 takes a press in (HIG: 44pt), and its dots. */
const moreSize = 44
const moreIcon = 20

/** How much is left of the other dishes while the 好み of one is open. */
export const steppedBack = 0.32

/** Least height of the line under a photo. */
const lineHeight = 36

/**
 * 「…」 at the end of the line under a photo, and its menu: what can be done with that dish.
 * 編集する opens its card; 記録から外す is for いまの食事 only until stage 5.
 */
function DishMore({
  dish,
  removable,
}: {
  readonly dish: Dish
  readonly removable: boolean
}) {
  const { dishMenu, naming } = useRecords()
  const button = useRef<ViewInstance>(null)
  const close = () => updateRecords({ dishMenu: null })
  return (
    <>
      <Pressable
        role="button"
        ref={button}
        onPress={() => updateRecords({ dishMenu: dish.id })}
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
              ...(naming
                ? [
                    {
                      label: copy.dish.edit,
                      icon: 'edit' as const,
                      onPress: () =>
                        updateRecords({ dishMenu: null, editing: dish.id }),
                    },
                  ]
                : []),
              ...(removable
                ? [
                    {
                      label: copy.meal.remove,
                      icon: 'exclude' as const,
                      destructive: true,
                      onPress: () =>
                        updateRecords({ dishMenu: null, removing: dish.id }),
                    },
                  ]
                : []),
            ]}
            from={button}
            onClose={close}
          />
        </Overlay>
      ) : null}
    </>
  )
}

/** The photo of a dish. Pressed, it grows to the whole screen; its place stays empty meanwhile. */
function DishPrint({
  dish,
  size,
  shown,
}: {
  readonly dish: Dish
  readonly size: number
  readonly shown: boolean
}) {
  const print = useRef<ViewInstance>(null)
  return (
    <>
      <Pressable
        ref={print}
        onPress={() => updateRecords({ dishShown: dish.id })}
        style={{ opacity: shown ? 0 : 1 }}
      >
        <Print photo={dish.photo} size={size} />
        <ZoomMark />
      </Pressable>
      {shown ? (
        <PhotoViewer
          photo={dish.photo}
          from={print}
          onClose={() => updateRecords({ dishShown: null })}
        />
      ) : null}
    </>
  )
}

/**
 * The photos of a meal, newest first, every one of the same size: none of them is worth more for
 * having been taken last (作り手の指摘、2026-12-24). One dish and ten stand on the same grid: only
 * the rows grow. Under each stand when it was taken, with its 「…」 at the right end, its name and
 * its 好み. Pressing a photo shows it large. While the 好み of one is open, the others step back.
 */
export function MealBoard({
  meal,
  width,
}: {
  readonly meal: Meal
  readonly width: number
}) {
  const s = useSpace()
  const { dishShown, naming, feelingOpen } = useRecords()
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
      {meal.dishes.map((dish) => {
        const words = [
          dish.time,
          copy.meal.takenAt,
          ...(dish.sync === 'waiting' ? [` · ${copy.meal.unsent}`] : []),
        ]
        return (
          <View
            key={dish.id}
            style={{
              width: cell,
              opacity: feelingOpen && feelingOpen !== dish.id ? steppedBack : 1,
            }}
          >
            <DishPrint dish={dish} size={cell} shown={dishShown === dish.id} />
            <View
              pointerEvents="box-none"
              style={{
                zIndex: 1,
                minHeight: lineHeight,
                flexDirection: 'row',
                alignItems: 'center',
              }}
            >
              <View
                pointerEvents="none"
                style={{ flex: 1, flexDirection: 'row', flexWrap: 'wrap' }}
              >
                {words.map((word) => (
                  <Text key={word} variant="caption" color="inkSecondary">
                    {word}
                  </Text>
                ))}
              </View>
              {meal.now || naming ? (
                <DishMore dish={dish} removable={meal.now} />
              ) : null}
            </View>
            {naming ? <DishLines dish={dish} /> : null}
          </View>
        )
      })}
    </View>
  )
}
