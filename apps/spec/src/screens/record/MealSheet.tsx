import { copy } from '@honome/copy'
import { controlMaxWidth, screenMargin } from '@honome/design'
import { useRouter } from 'expo-router'
import { View } from 'react-native'
import { BottomSheet } from '../../components/BottomSheet'
import { PrimaryButton } from '../../components/Buttons'
import { Caution } from '../../components/Caution'
import { OsAlert } from '../../components/OsAlert'
import { Overlay } from '../../components/Overlay'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import {
  countUnsent,
  type Meal,
  openCamera,
  removeDish,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'
import { DishCard } from './DishCard'
import { MealBoard, steppedBack } from './MealBoard'
import { mealLine, mealPlaceName } from './placeWords'

/**
 * What the sheet holds: when the meal was, its place with 場所を変更 for いまの食事, and its
 * photos.
 */
function MealContent({
  meal,
  stacked,
}: {
  readonly meal: Meal
  /** Large text: what stands side by side goes one under the other. */
  readonly stacked: boolean
}) {
  const screen = useScreen()
  const s = useSpace()
  const book = bookPages(screen)
  const page = book?.right.width ?? contentWidth(screen)
  const width = Math.min(page - screenMargin * 2, controlMaxWidth)
  const unsent = countUnsent(meal)
  const { feelingOpen } = useRecords()
  return (
    <>
      <View
        style={{
          paddingBottom: s('space4'),
          opacity: feelingOpen ? steppedBack : 1,
        }}
      >
        <Text variant="caption" color="inkSecondary">
          {mealLine(meal)}
        </Text>
        <View
          style={{
            flexDirection: stacked ? 'column' : 'row',
            alignItems: stacked ? 'flex-start' : 'center',
            columnGap: s('space4'),
          }}
        >
          <Text
            variant="title"
            color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
            accessibilityRole="header"
            style={stacked ? undefined : { flex: 1, minWidth: 0 }}
          >
            {mealPlaceName(meal)}
          </Text>
          {meal.now ? (
            <TextButton
              label={copy.place.change}
              onPress={() => updateRecords({ open: 'mealPlace' })}
            />
          ) : null}
        </View>
        {unsent > 0 ? (
          <View style={{ paddingTop: s('space2') }}>
            <Caution
              title={copy.meal.unsentTitle}
              note={`${unsent}${copy.meal.dishes}${copy.meal.unsentNote}`}
            />
          </View>
        ) : null}
      </View>
      <MealBoard meal={meal} width={width} />
    </>
  )
}

/**
 * What the sheet asks or tells over itself: whether a dish is to be taken away, or that the
 * iPhone could not write a change.
 */
function MealAlert({ meal }: { readonly meal: Meal }) {
  const { removing, removeFailed, placeFailed } = useRecords()
  const dish = meal.dishes.find((d) => d.id === removing)
  if (dish)
    return (
      <OsAlert
        title={copy.meal.removeAsk}
        message={
          dish.inRoll ? copy.meal.removeNoteInRoll : copy.meal.removeNote
        }
        actions={[
          {
            label: copy.meal.removeNo,
            onPress: () => updateRecords({ removing: null }),
          },
          {
            label: copy.meal.removeYes,
            destructive: true,
            onPress: () => removeDish(dish.id),
          },
        ]}
      />
    )
  if (!removeFailed && !placeFailed) return null
  return (
    <OsAlert
      title={removeFailed ? copy.meal.removeFailed : copy.meal.placeFailed}
      message={
        removeFailed ? copy.meal.removeFailedNote : copy.meal.placeFailedNote
      }
      actions={[
        {
          label: copy.meal.ok,
          preferred: true,
          onPress: () =>
            updateRecords({ removeFailed: false, placeFailed: false }),
        },
      ]}
    />
  )
}

/**
 * The sheet いまの食事の帯 opens: the meal's place as its title, its photos in a grid, each with
 * its own 「…」, and 品を足す at the foot. A meal that is over (前の食事) is looked at and written on:
 * dishes are added to it from stage 7, taken away from stage 5. 編集する opens a dish's card over it.
 */
export function MealSheet() {
  const router = useRouter()
  const { meal, editing, cardStart, feelingOpen } = useRecords()
  const { textSize } = useTheme()
  if (!meal) return null
  const edited = meal.dishes.find((d) => d.id === editing)
  return (
    <>
      <BottomSheet
        label={mealLine(meal)}
        closeLabel={copy.nav.close}
        onClose={() => updateRecords({ open: null })}
        footer={
          meal.now ? (
            // The words opened in the last row would lie half over it.
            <View style={{ opacity: feelingOpen ? 0 : 1 }}>
              <PrimaryButton
                label={copy.meal.add}
                icon="camera"
                onPress={() => {
                  openCamera()
                  router.push('/camera')
                }}
              />
            </View>
          ) : undefined
        }
      >
        <MealContent meal={meal} stacked={textSize.startsWith('ax')} />
      </BottomSheet>
      <MealAlert meal={meal} />
      {edited ? (
        <Overlay>
          <DishCard dish={edited} meal={meal} start={cardStart} />
        </Overlay>
      ) : null}
    </>
  )
}
