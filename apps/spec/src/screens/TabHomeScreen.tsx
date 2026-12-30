import { copy, type TabKey } from '@honome/copy'
import { daysLayout, screenMargin } from '@honome/design'
import { useRouter } from 'expo-router'
import { ScrollView, View } from 'react-native'
import { Wordmark } from '../components/Logo'
import { BandButtons, navInset } from '../components/NavButtons'
import { RoundButton } from '../components/RoundButton'
import { Text } from '../components/Text'
import { listPage, useScreen } from '../frame/screen'
import type { DaysStart } from '../mock/dayScenes'
import { barsSpace } from '../shell/barLayout'
import { useSpace } from '../theme/theme'
import { DaysScreen } from './days/DaysScreen'

/**
 * Height of the row at the top of a tab's page, where the logo sits at the left and the tab's
 * buttons sit at the right (patterns.md "上の段"). It is the row of 日々, so that the logo stays
 * where it is when the tab changes. The other tabs' own buttons come in later stages, at the left
 * of 設定.
 */
const topRowHeight = daysLayout.header

/**
 * The gear of every tab, opening 設定 as a page of that tab (navigation.md "上の段のボタン"): at the right of the row at the
 * top, or, where the OS moves the row's buttons to the side band (the iPhone Duo, closed and
 * open like a book), at the top of the band (layouts.md "右の縦の帯").
 */
function SettingsGear() {
  const router = useRouter()
  return (
    <RoundButton icon="settings" onPress={() => router.push('/settings')} />
  )
}

/**
 * The first page of a tab (段 0: the shell, with nothing in it yet). The logo stays at the top
 * left in the row of the buttons, the large title (ライブラリ, 友だち, 検索) is set under it and
 * moves with the page (navigation.md "上の段のボタン"). 日々 shows no title. At the right is the gear of
 * 設定. On the iPhone Duo opened
 * like a book, the page is the left page of the spread; the right page stays empty, since
 * nothing can be opened on it yet.
 */
export function TabHomeScreen({
  tab,
  review = false,
  start,
}: {
  readonly tab: TabKey
  readonly review?: boolean
  readonly start?: DaysStart
}) {
  if (tab === 'days' && review)
    return <DaysScreen gear={<SettingsGear />} start={start} />
  return <EmptyTabHome tab={tab} />
}

/** Tabs and pattern scenes kept at the earlier stages' first page. */
function EmptyTabHome({ tab }: { readonly tab: TabKey }) {
  const screen = useScreen()
  const page = listPage(screen)
  const s = useSpace()
  const title = tab === 'days' ? null : copy.titles[tab]
  const shown = tab !== 'days'
  return (
    <View style={{ flex: 1 }}>
      <ScrollView
        style={{
          position: 'absolute',
          top: 0,
          bottom: 0,
          left: page.left,
          width: page.width,
        }}
        contentContainerStyle={{
          paddingTop: screen.top + topRowHeight + s('space4'),
          paddingHorizontal: screenMargin,
          paddingBottom: barsSpace(screen),
        }}
        showsVerticalScrollIndicator={false}
      >
        {shown ? <Text variant="titleLarge">{title}</Text> : null}
      </ScrollView>
      <View
        style={{
          position: 'absolute',
          top: screen.top,
          left: page.left + screenMargin,
          height: topRowHeight,
          justifyContent: 'center',
        }}
      >
        <Wordmark />
      </View>
      {screen.band ? (
        <BandButtons>
          <SettingsGear />
        </BandButtons>
      ) : (
        <View
          style={{
            position: 'absolute',
            top: screen.top,
            left: page.left + page.width - navInset - 44,
            height: topRowHeight,
            justifyContent: 'center',
          }}
        >
          <SettingsGear />
        </View>
      )}
    </View>
  )
}
