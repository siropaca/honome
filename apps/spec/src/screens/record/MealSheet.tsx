import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  dishFeelingMotion,
  screenMargin,
} from '@honome/design'
import { useRouter } from 'expo-router'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { BottomSheet } from '../../components/BottomSheet'
import { PrimaryButton } from '../../components/Buttons'
import { Caution } from '../../components/Caution'
import { Icon } from '../../components/Icon'
import { Menu } from '../../components/Menu'
import { OsAlert } from '../../components/OsAlert'
import { Overlay } from '../../components/Overlay'
import { roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { canArrange } from '../../mock/arrange'
import {
  countUnsent,
  type Meal,
  mealKey,
  openCamera,
  openWriting,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { recordWays } from '../../shell/recordWays'
import { useSpace, useTheme } from '../../theme/theme'
import { DishCard } from './DishCard'
import { DishRemovalAlert } from './DishLines'
import { MealBoard } from './MealBoard'
import { mealLine, mealPlaceName } from './placeWords'

/**
 * The meal sheet starts with its place, with 場所を変更, then the photos, then 品を分ける・まとめる.
 */
function MealContent({
  meal,
  stacked,
  onReviewMeal,
}: {
  readonly meal: Meal
  /** Large text: what stands side by side goes one under the other. */
  readonly stacked: boolean
  readonly onReviewMeal?: () => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const book = bookPages(screen)
  const page = book?.right.width ?? contentWidth(screen)
  const width = Math.min(page - screenMargin * 2, controlMaxWidth)
  const unsent = countUnsent(meal)
  const { feelingOpen, naming, past } = useRecords()
  return (
    <>
      <View
        style={{
          paddingBottom: s(naming ? 'space5' : 'space4'),
          opacity: feelingOpen ? dishFeelingMotion.othersOpacity : 1,
        }}
      >
        {naming ? null : (
          <Text variant="caption" color="inkSecondary">
            {mealLine(meal)}
          </Text>
        )}
        <View
          style={{
            flexDirection: stacked ? 'column' : 'row',
            alignItems: stacked ? 'flex-start' : 'center',
            columnGap: s('space4'),
            minHeight: naming ? roundButtonSize : undefined,
          }}
        >
          {onReviewMeal ? (
            <Pressable
              onPress={onReviewMeal}
              style={{
                ...(stacked ? {} : { flex: 1, minWidth: 0 }),
                flexDirection: 'row',
                alignItems: 'center',
                gap: s('space2'),
              }}
            >
              <Text
                variant="title"
                style={{ flexShrink: 1 }}
                color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
              >
                {mealPlaceName(meal)}
              </Text>
              <Icon name="forward" size={14} color="inkSecondary" />
            </Pressable>
          ) : (
            <Text
              variant="title"
              color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
              style={stacked ? undefined : { flex: 1, minWidth: 0 }}
            >
              {mealPlaceName(meal)}
            </Text>
          )}
          <TextButton
            label={copy.place.change}
            testID="meal-sheet-place"
            onPress={() => updateRecords({ open: 'mealPlace' })}
          />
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
      {naming && canArrange({ meal, past }, mealKey(meal)) ? (
        <View
          style={{
            alignItems: 'flex-end',
            paddingTop: s('space2'),
            opacity: feelingOpen ? dishFeelingMotion.othersOpacity : 1,
          }}
        >
          <TextButton
            label={copy.arrange.title}
            icon="split"
            testID="meal-sheet-arrange"
            onPress={() =>
              updateRecords({ arranging: { mealId: mealKey(meal) } })
            }
          />
        </View>
      ) : null}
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
  if (dish) return <DishRemovalAlert dish={dish} meal={meal} />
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
 * its own 「…」, and 品を足す at the foot: with the camera for いまの食事, and for a meal that is over
 * (前の食事) in a way chosen in a menu over the button. 編集する opens a dish's card over it.
 */
export function MealSheet({
  onReviewMeal,
}: {
  readonly onReviewMeal?: () => void
}) {
  const router = useRouter()
  const screen = useScreen()
  const add = useRef<ViewInstance>(null)
  const {
    meal,
    editing,
    cardStart,
    feelingOpen,
    mealSheetSettled,
    mealAdding,
  } = useRecords()
  const { textSize } = useTheme()
  if (!meal) return null
  const edited = meal.dishes.find((d) => d.id === editing)
  return (
    <>
      <BottomSheet
        settled={mealSheetSettled}
        onClose={() =>
          updateRecords({ open: null, mealSheetSettled: undefined })
        }
        footer={
          // The words opened in the last row would lie half over it.
          <View style={{ opacity: feelingOpen ? 0 : 1 }}>
            <View ref={add}>
              <PrimaryButton
                label={copy.meal.add}
                icon={meal.now ? 'camera' : 'plus'}
                testID="meal-sheet-add"
                onPress={() => {
                  if (!meal.now) {
                    updateRecords({ mealAdding: true })
                    return
                  }
                  openCamera()
                  router.push('/camera')
                }}
              />
            </View>
          </View>
        }
      >
        <MealContent
          meal={meal}
          stacked={textSize.startsWith('ax')}
          onReviewMeal={
            onReviewMeal &&
            (() => {
              updateRecords({ mealSheetSettled: undefined })
              onReviewMeal()
            })
          }
        />
      </BottomSheet>
      {mealAdding ? (
        <Menu
          from={add}
          span={bookPages(screen)?.right}
          items={recordWays({
            onWrite: () => {
              openWriting({ mealId: mealKey(meal), fromSheet: true })
              router.push('/write')
            },
          })}
          onClose={() => updateRecords({ mealAdding: undefined })}
        />
      ) : null}
      <MealAlert meal={meal} />
      {edited ? (
        <Overlay>
          <DishCard dish={edited} start={cardStart} />
        </Overlay>
      ) : null}
    </>
  )
}
