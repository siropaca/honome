import { copy } from '@honome/copy'
import { radius, space, textStyles } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { View } from 'react-native'
import { Icon } from '../../components/Icon'
import { PhotoFill } from '../../components/Print'
import { Text } from '../../components/Text'
import type { TimeMove } from '../../mock/dishTime'
import type { Meal } from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { mealPlaceName, mealTime } from './placeWords'

/** Side of a photo, and between them. */
const printSize = 44
const printGap = 4

/** Photos shown of each meal: the dish and the ones next to it. */
const nextTo = 3

/** Width of a meal: its photos, and the frame of the dish. */
const sideWidth = printSize * nextTo + printGap * (nextTo - 1) + 8

/** Words larger than this have the two meals stand one under the other. */
const largeWords = 1.2

/** A dish that goes from one meal to another. */
type Move = Exclude<TimeMove, { readonly kind: 'same' }>

const heading = {
  next: copy.dish.movesNext,
  previous: copy.dish.movesPrevious,
  new: copy.dish.movesNew,
} as const

/** One of the two meals: its place, its time, and its photos around the dish. */
function Side({
  meal,
  dishId,
  photo,
  edge,
  gone = false,
  time,
}: {
  /** The meal with the dish in it. */
  readonly meal: Meal
  readonly dishId: string
  readonly photo: SamplePhoto
  /** The end of the row the dish is at. */
  readonly edge: 'first' | 'last'
  /** The dish leaves it: its place is empty. */
  readonly gone?: boolean
  readonly time: string
}) {
  const { colors } = useTheme()
  const dishes = [...meal.dishes].reverse()
  const at = dishes.findIndex(({ id }) => id === dishId)
  const from = Math.max(
    0,
    Math.min(edge === 'first' ? at : at - nextTo + 1, dishes.length - nextTo),
  )
  return (
    <View>
      <Text
        variant="nameSmall"
        color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
        numberOfLines={1}
      >
        {mealPlaceName(meal)}
      </Text>
      <Text variant="footnote" color="inkSecondary" numberOfLines={1}>
        {time}
      </Text>
      <View
        style={{
          flexDirection: 'row',
          gap: printGap,
          paddingTop: space.space2,
        }}
      >
        {dishes.slice(from, from + nextTo).map((dish) => {
          const mine = dish.id === dishId
          return mine && gone ? (
            <View
              key={dish.id}
              style={{
                width: printSize,
                height: printSize,
                borderRadius: radius.radiusPhoto,
                borderWidth: 1,
                borderStyle: 'dashed',
                borderColor: colors.inkPlaceholder,
              }}
            />
          ) : (
            <PhotoFill
              key={dish.id}
              photo={mine ? photo : dish.photo}
              cut="print"
              style={{
                width: printSize,
                height: printSize,
                borderRadius: radius.radiusPhoto,
                // The dish itself is framed as the photo shown is among small ones.
                boxShadow: mine
                  ? `0 0 0 1.5px ${colors.paper}, 0 0 0 3.5px ${colors.ink}`
                  : undefined,
                zIndex: mine ? 1 : 0,
              }}
            />
          )
        })}
      </View>
    </View>
  )
}

/**
 * Where the new time takes the dish, shown before it is kept: the meal it leaves and the one it
 * goes into, each with the photos next to it and the time it is known by until now. A time the meal
 * would change to was taken for the dish's own.
 */
export function MealMove({
  move,
  dishId,
  photo,
}: {
  readonly move: Move
  readonly dishId: string
  /** The photo of the dish, as it is on the card. */
  readonly photo: SamplePhoto
}) {
  const { textSize } = useTheme()
  const stacked = tokenScale(textStyles.nameSmall, textSize) > largeWords
  const { kind, from, joined, to } = move
  const back = kind === 'previous'
  return (
    <View testID="meal-move" style={{ gap: space.space3 }}>
      <Text variant="subhead" style={{ fontWeight: '600' }}>
        {heading[kind]}
      </Text>
      <View
        style={{
          flexDirection: stacked ? 'column' : 'row',
          alignItems: stacked ? 'stretch' : 'flex-end',
          justifyContent: 'space-between',
          gap: stacked ? space.space2 : 0,
        }}
      >
        <View style={stacked ? undefined : { width: sideWidth }}>
          <Side
            meal={from}
            dishId={dishId}
            photo={photo}
            edge={back ? 'first' : 'last'}
            gone
            time={mealTime(from)}
          />
        </View>
        <View
          style={
            stacked
              ? {
                  width: printSize,
                  alignItems: 'center',
                  transform: [{ rotate: '90deg' }],
                }
              : { height: printSize, justifyContent: 'center' }
          }
        >
          <Icon name="arrowRight" size={18} color="inkSecondary" />
        </View>
        <View style={stacked ? undefined : { width: sideWidth }}>
          <Side
            meal={to}
            dishId={dishId}
            photo={photo}
            edge={back ? 'last' : 'first'}
            time={mealTime(joined ?? to)}
          />
        </View>
      </View>
    </View>
  )
}
