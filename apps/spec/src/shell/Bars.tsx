import type { TabKey } from '@honome/copy'
import { sheetMotion, space, withAlpha } from '@honome/design'
import { View } from 'react-native'
import { bookPages } from '../frame/pages'
import { contentWidth, listPage, useScreen } from '../frame/screen'
import { exampleMeals } from '../mock/dayScenes'
import { openFeeling, updateRecords, useRecords } from '../mock/records'
import { groupDays, receivedPhotos } from '../screens/days/dayGroups'
import { sampleInk } from '../theme/sample'
import { useTheme } from '../theme/theme'
import { type BarFrame, stripFrame, tabBarFrame } from './barLayout'
import { RecordLayers } from './RecordLayers'
import { Strip } from './Strip'
import { StripMeal } from './StripMeal'
import { TabBar } from './TabBar'
import { TabNotice } from './TabNotice'

/**
 * Places a capsule at its frame on the screen.
 * @param frame - Where it sits.
 * @returns Style for an absolutely placed View.
 */
function placed(frame: BarFrame) {
  return {
    position: 'absolute' as const,
    left: frame.left,
    width: frame.width,
    bottom: frame.bottom,
    height: frame.height,
  }
}

/** Props of Bars. */
export interface BarsProps {
  readonly active: TabKey
  readonly onSelect: (key: TabKey) => void
  /** Off in 設定, which records nothing (作り手の指摘、2026-12-27). */
  readonly withStrip?: boolean
  readonly reviewDays?: boolean
  readonly onReviewMeal?: () => void
  /** Something was done in 品をまとめる・分ける: its outcome is a page of 日々. */
  readonly onArranged?: () => void
}

/**
 * The tab bar and いまの食事の帯 where the OS puts them on this screen: stacked at the bottom (in
 * a capsule in the middle on the Duo's inner screen held upright), or, with the side band (the
 * Duo closed, or open like a book), the tab bar upright at the bottom of the band and the strip
 * at the bottom of the content area, across both pages of the book. What just happened is told
 * over them, at the top of the page (TabNotice).
 */
export function Bars({
  active,
  onSelect,
  withStrip = true,
  reviewDays = false,
  onReviewMeal,
  onArranged,
}: BarsProps) {
  const screen = useScreen()
  const { appearance, colors } = useTheme()
  const {
    meal,
    open,
    said,
    flight,
    restoring,
    photosReceived,
    mealSelection,
    mealRemoval,
    past,
  } = useRecords()
  const strip = stripFrame(screen)
  const received =
    reviewDays && photosReceived !== undefined
      ? receivedPhotos(groupDays(meal ? [meal, ...past] : past), photosReceived)
      : undefined
  // Before the first record, the strip of 日々 shows a sample too: the ＋ is told by the note over it.
  const sample =
    reviewDays && !meal && !past.length && !restoring
      ? { ...exampleMeals[0], now: true }
      : undefined
  // Opened as a book, the meal's sheet and the places are the right page and would cut the strip in two.
  const opened =
    (open === 'meal' ||
      open === 'mealPlace' ||
      mealRemoval?.layer === 'place') &&
    bookPages(screen) !== undefined
  const tabs = tabBarFrame(screen)
  return (
    <>
      {reviewDays &&
      (bookPages(screen) !== undefined || (!sample && !mealSelection)) ? (
        <View
          pointerEvents="none"
          style={
            {
              position: 'absolute',
              left: 0,
              width: bookPages(screen)
                ? listPage(screen).width
                : contentWidth(screen),
              bottom: 0,
              height: strip.bottom + strip.height + space.space8,
              backgroundImage: `linear-gradient(${withAlpha(colors.paper, 0)}, ${colors.paper} ${space.space10}px)`,
            } as object
          }
        />
      ) : null}
      {opened || !withStrip ? null : (
        <View pointerEvents="box-none" style={placed(strip)}>
          <Strip
            height={strip.height}
            restoring={restoring}
            onAdd={() => updateRecords({ open: 'menu' })}
          >
            {meal ? (
              <StripMeal
                meal={meal}
                kept={said === 'kept'}
                flying={flight !== null}
                width={strip.width}
                received={received}
                // Opened from its question, it has been asked: it is not asked again.
                onPress={() => {
                  updateRecords({
                    open: 'meal',
                    said: null,
                    meal: { ...meal, asks: undefined },
                  })
                  // Asked about its only dish, the words are open once the sheet has risen.
                  const only = meal.dishes.length === 1 && meal.dishes[0]?.id
                  if (meal.asks && !meal.now && only)
                    setTimeout(() => openFeeling(only), sheetMotion.openMs)
                }}
              />
            ) : sample ? (
              <View
                pointerEvents="none"
                style={[
                  { flex: 1, alignSelf: 'stretch', flexDirection: 'row' },
                  sampleInk(appearance),
                ]}
              >
                <StripMeal
                  meal={sample}
                  kept={false}
                  flying={false}
                  width={strip.width}
                  onPress={() => undefined}
                />
              </View>
            ) : undefined}
          </Strip>
        </View>
      )}
      <View pointerEvents="box-none" style={placed(tabs)}>
        <TabBar
          active={active}
          onSelect={onSelect}
          upright={screen.band !== undefined}
        />
      </View>
      <RecordLayers onReviewMeal={onReviewMeal} onArranged={onArranged} />
      <TabNotice />
    </>
  )
}
