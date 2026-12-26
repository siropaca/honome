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
function dishLabel(dish: Dish, last: boolean): string {
  const parts = [last ? copy.meal.latest : copy.meal.photo, takenAt(dish)]
  if (dish.sync === 'waiting') parts.push(copy.meal.unsent)
  return parts.join('、')
}

/**
 * 「…」 at the end of the line under a photo, and its menu: what can be done with that dish.
 * 編集する opens its card; 記録から外す is for いまの食事 only until stage 5.
 */
function DishMore({
  dish,
  name,
  removable,
}: {
  readonly dish: Dish
  readonly name: string
  readonly removable: boolean
}) {
  const { dishMenu, naming } = useRecords()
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
      {meal.dishes.map((dish, i) => {
        const name = dishLabel(dish, i === 0)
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
              pointerEvents="box-none"
              style={{
                zIndex: 1,
                minHeight: lineHeight,
                flexDirection: 'row',
                alignItems: 'center',
              }}
            >
              <View
                aria-hidden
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
                <DishMore dish={dish} name={name} removable={meal.now} />
              ) : null}
            </View>
            {naming ? <DishLines dish={dish} label={name} /> : null}
          </View>
        )
      })}
    </View>
  )
}
