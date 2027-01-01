import { copy } from '@honome/copy'
import { dishFeelingMotion, printGap, radius, space } from '@honome/design'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { PhotoViewer } from '../../components/PhotoViewer'
import { Print } from '../../components/Print'
import { Slip } from '../../components/Slip'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { useMockSettings } from '../../frame/settings'
import {
  type Dish,
  type Meal,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { useSync } from '../../mock/sync'
import { useSpace } from '../../theme/theme'
import { DishLines, DishMenu } from './DishLines'

/** Between the prints: one step, whatever the text size, so the page stays one grid. */
const gap = space[printGap]

/** How many photos stand in a row of the meal's sheet, however many there are. */
const sheetColumns = 2

/** The timestamp and removal menu in the stage 2 patterns. */
function LegacyDishLine({
  dish,
  removable,
}: {
  readonly dish: Dish
  readonly removable: boolean
}) {
  return (
    <View
      pointerEvents="box-none"
      style={{
        zIndex: 1,
        minHeight: 36,
        flexDirection: 'row',
        alignItems: 'center',
      }}
    >
      <View
        pointerEvents="none"
        style={{ flex: 1, flexDirection: 'row', flexWrap: 'wrap' }}
      >
        <Text variant="caption" color="inkSecondary">
          {dish.time}
        </Text>
        <Text variant="caption" color="inkSecondary">
          {copy.meal.takenAt}
        </Text>
        {dish.sync === 'waiting' ? (
          <Text
            variant="caption"
            color="inkSecondary"
          >{` · ${copy.meal.unsent}`}</Text>
        ) : null}
      </View>
      {removable ? <DishMenu dish={dish} removable legacy /> : null}
    </View>
  )
}

/**
 * The photo of a dish. Pressed, it grows to the whole screen; its place stays empty meanwhile. A
 * dish without one has nothing to see larger.
 */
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
  const { feelingOpen } = useRecords()
  const reason = useSync().photos?.get(dish.id)
  if (!dish.photo) return <Slip name={dish.name} width={size} />
  if (reason)
    return (
      <WaitingPhoto
        reason={reason}
        short={size}
        large
        style={{
          width: size,
          minHeight: size,
          borderRadius: radius.radiusPhoto,
        }}
      />
    )
  return (
    <>
      <Pressable
        ref={print}
        onPress={() => updateRecords({ dishShown: dish.id })}
        style={{ opacity: shown ? 0 : 1 }}
      >
        <Print photo={dish.photo} size={size} />
        {/* The panel would cut it in two. */}
        {feelingOpen ? null : <ZoomMark />}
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
 * the rows grow. The name and 好み form a group under each photo, with 「…」 on the name row. Pressing a photo shows it large. While the 好み of one is open, the others step back.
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
  const { slip } = useMockSettings().settings
  const cell = (width - gap * (sheetColumns - 1)) / sheetColumns
  return (
    <View
      style={{
        flexDirection: 'row',
        flexWrap: 'wrap',
        columnGap: gap,
        rowGap: s(naming ? 'space5' : 'space3'),
      }}
    >
      {meal.dishes.map((dish) => {
        return (
          <View
            key={dish.id}
            style={{
              width: cell,
              opacity:
                feelingOpen && feelingOpen !== dish.id
                  ? dishFeelingMotion.othersOpacity
                  : 1,
            }}
          >
            <DishPrint dish={dish} size={cell} shown={dishShown === dish.id} />
            {naming ? (
              <DishLines
                dish={dish}
                removable
                named={!dish.photo && slip === 'once'}
              />
            ) : (
              <LegacyDishLine dish={dish} removable={meal.now} />
            )}
          </View>
        )
      })}
    </View>
  )
}
