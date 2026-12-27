import type { TabKey } from '@honome/copy'
import { View } from 'react-native'
import { bookPages } from '../frame/pages'
import { useScreen } from '../frame/screen'
import { updateRecords, useRecords } from '../mock/records'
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
}

/**
 * The tab bar and いまの食事の帯 where the OS puts them on this screen: stacked at the bottom (in
 * a capsule in the middle on the Duo's inner screen held upright), or, with the side band (the
 * Duo closed, or open like a book), the tab bar upright at the bottom of the band and the strip
 * at the bottom of the content area, across both pages of the book. What just happened is told
 * over them, at the top of the page (TabNotice).
 */
export function Bars({ active, onSelect, withStrip = true }: BarsProps) {
  const screen = useScreen()
  const { meal, open, said, flight, restoring } = useRecords()
  const strip = stripFrame(screen)
  // Opened as a book, the meal's sheet is the right page and would cut the strip in two.
  const opened =
    (open === 'meal' || open === 'mealPlace') && bookPages(screen) !== undefined
  const tabs = tabBarFrame(screen)
  return (
    <>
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
                onPress={() => updateRecords({ open: 'meal', said: null })}
              />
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
      <RecordLayers />
      <TabNotice />
    </>
  )
}
