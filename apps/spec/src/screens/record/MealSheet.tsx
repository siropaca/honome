import { copy } from '@honome/copy'
import { controlMaxWidth, pressGap, screenMargin, space } from '@honome/design'
import { useRouter } from 'expo-router'
import { type ReactNode, useState } from 'react'
import { View } from 'react-native'
import { BottomSheet, useSheetRoom } from '../../components/BottomSheet'
import { PrimaryButton } from '../../components/Buttons'
import { OsAlert } from '../../components/OsAlert'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import {
  countUnsent,
  type Meal,
  openCamera,
  undoLatest,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'
import { MealBoard, UndoButton } from './MealBoard'
import { mealLine, mealPlaceName } from './placeWords'

/**
 * What the sheet holds: when the meal was, its place with 場所を変更 for いまの食事, and its
 * photos.
 */
function MealContent({
  meal,
  stacked,
  chosen,
  onChoose,
  undo,
}: {
  readonly meal: Meal
  /** Large text: what stands side by side goes one under the other. */
  readonly stacked: boolean
  readonly chosen?: string
  readonly onChoose: (id: string) => void
  readonly undo?: ReactNode
}) {
  const screen = useScreen()
  const s = useSpace()
  const room = useSheetRoom()
  const [head, setHead] = useState(0)
  const book = bookPages(screen)
  const page = book?.right.width ?? contentWidth(screen)
  const width = Math.min(page - screenMargin * 2, controlMaxWidth)
  const unsent = countUnsent(meal)
  return (
    <>
      <View
        onLayout={(e) => setHead(e.nativeEvent.layout.height)}
        style={{ paddingBottom: s('space4') }}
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
          <Text
            variant="footnote"
            color="inkSecondary"
            style={{ paddingTop: s('space1') }}
          >
            {`${unsent}${copy.meal.dishes}${copy.meal.unsentNote}`}
          </Text>
        ) : null}
      </View>
      <MealBoard
        meal={meal}
        width={width}
        room={room - head}
        whole={book !== undefined || screen.fold !== undefined}
        chosen={chosen}
        onChoose={onChoose}
        undo={undo}
      />
    </>
  )
}

/**
 * The sheet いまの食事の帯 opens: the meal's place as its title, its photos as a page of an album,
 * この記録を取り消す by the newest one, and 品を足す at the foot. A meal that is over (前の食事) is
 * only looked at in this stage: dishes are added to it from stage 7, taken away from stage 5.
 * With large text この記録を取り消す joins 品を足す at the foot: beside the photo it would be out of
 * view until scrolled to. At the two largest sizes it goes back under the photo, for the photo to
 * be seen at all.
 */
export function MealSheet() {
  const router = useRouter()
  const { meal, undoFailed, placeFailed, undoing } = useRecords()
  const { textSize } = useTheme()
  const s = useSpace()
  const [chosen, setChosen] = useState<string>()
  if (!meal) return null
  const stacked = textSize.startsWith('ax')
  // At the largest sizes two buttons at the foot leave the photo no room: it scrolls instead.
  const pinned = stacked && textSize !== 'ax4' && textSize !== 'ax5'
  const others = meal.dishes.slice(1)
  const newestShown = !others.some((dish) => dish.id === chosen)
  const undo = meal.now ? (
    <UndoButton undoing={undoing} onUndo={undoLatest} />
  ) : undefined
  return (
    <>
      <BottomSheet
        label={mealLine(meal)}
        closeLabel={copy.nav.close}
        onClose={() => updateRecords({ open: null })}
        footer={
          meal.now ? (
            <View style={{ gap: space[pressGap] }}>
              {pinned && newestShown ? (
                <View style={{ alignItems: 'flex-end' }}>{undo}</View>
              ) : null}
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
        <MealContent
          meal={meal}
          stacked={stacked}
          chosen={chosen}
          onChoose={setChosen}
          undo={pinned ? undefined : undo}
        />
      </BottomSheet>
      {undoFailed || placeFailed ? (
        <OsAlert
          title={undoFailed ? copy.meal.undoFailed : copy.meal.placeFailed}
          message={
            undoFailed ? copy.meal.undoFailedNote : copy.meal.placeFailedNote
          }
          actions={[
            {
              label: copy.meal.ok,
              preferred: true,
              onPress: () =>
                updateRecords({ undoFailed: false, placeFailed: false }),
            },
          ]}
        />
      ) : null}
    </>
  )
}
