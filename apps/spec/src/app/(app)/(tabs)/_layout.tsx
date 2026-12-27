import type { TabKey } from '@honome/copy'
import { useRouter, useSegments } from 'expo-router'
import {
  TabList,
  TabSlot,
  Tabs,
  TabTrigger,
  useTabTrigger,
} from 'expo-router/ui'
import { useScreen } from '../../../frame/screen'
import { Bars } from '../../../shell/Bars'

/** The route group of each tab: the name its trigger is registered by. */
const groupOf: Record<TabKey, string> = {
  days: '(days)',
  library: '(library)',
  friends: '(friends)',
  search: '(search)',
}

/** The first page of each tab. */
const hrefOf: Record<TabKey, '/' | '/library' | '/friends' | '/search'> = {
  days: '/',
  library: '/library',
  friends: '/friends',
  search: '/search',
}

/**
 * Which tab the route is in.
 * @param segments - The route's segments.
 * @returns The tab (日々 when none matches).
 */
function activeTabOf(segments: readonly string[]): TabKey {
  const keys = Object.keys(groupOf) as TabKey[]
  return keys.find((k) => segments.includes(groupOf[k])) ?? 'days'
}

/**
 * The open tab's page and the bars over it. Each tab keeps the page it was left on: choosing
 * another tab opens it there, choosing the open tab again goes back to its first page
 * (navigation.md "戻り方"). On the iPhone Duo opened like a book, 設定 covers both pages and
 * the bars (layouts.md "本の形"), so they are not drawn under it; elsewhere it goes without the
 * strip.
 */
function TabsBody() {
  const router = useRouter()
  const segments = useSegments()
  const active = activeTabOf(segments)
  const screen = useScreen()
  const { switchTab } = useTabTrigger({ name: groupOf.days })
  const inSettings = (segments as readonly string[]).includes('settings')
  const covered = screen.fold?.axis === 'vertical' && inSettings
  return (
    <>
      <TabSlot style={{ flex: 1 }} />
      {covered ? null : (
        <Bars
          active={active}
          withStrip={!inSettings}
          onSelect={(k) => {
            if (k === active) router.navigate(hrefOf[k])
            else switchTab(groupOf[k], { resetOnFocus: false })
          }}
        />
      )}
    </>
  )
}

/**
 * The four tabs: 日々 · ライブラリ · 友だち · 検索. The bar is drawn by Bars; the router's own list of
 * triggers is kept out of sight.
 */
export default function TabsLayout() {
  return (
    <Tabs style={{ flex: 1 }}>
      <TabsBody />
      <TabList style={{ display: 'none' }}>
        <TabTrigger name="(days)" href="/" />
        <TabTrigger name="(library)" href="/library" />
        <TabTrigger name="(friends)" href="/friends" />
        <TabTrigger name="(search)" href="/search" />
      </TabList>
    </Tabs>
  )
}
