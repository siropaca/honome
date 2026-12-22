import type { TabKey } from '@honome/copy'
import { copy } from '@honome/copy'
import { noticeEmail } from '@honome/design'
import { View } from 'react-native'
import { breakableEmail } from '../components/email'
import { useScreen } from '../frame/screen'
import { useSession } from '../mock/session'
import { type BarFrame, stripFrame, tabBarFrame } from './barLayout'
import { Strip, type StripNotice } from './Strip'
import { TabBar } from './TabBar'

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
}

/**
 * The tab bar and いまの食事の帯 where the OS puts them on this screen: stacked at the bottom (in
 * a capsule in the middle on the Duo's inner screen held upright), or, with the side band (the
 * Duo closed, or open like a book), the tab bar upright at the bottom of the band and the strip
 * at the bottom of the content area, across both pages of the book. For a beat after signing in,
 * the strip says which account was signed in with.
 */
export function Bars({ active, onSelect }: BarsProps) {
  const screen = useScreen()
  const { signedInAs, created } = useSession()
  const said = created ? copy.signIn.created : copy.signIn.signedIn
  const notice: StripNotice | undefined = signedInAs
    ? {
        text: `${breakableEmail(noticeEmail(signedInAs))} ${said}`,
        label: `${signedInAs} ${said}`,
      }
    : undefined
  const strip = stripFrame(screen)
  const tabs = tabBarFrame(screen)
  return (
    <>
      <View pointerEvents="box-none" style={placed(strip)}>
        <Strip height={strip.height} notice={notice} />
      </View>
      <View pointerEvents="box-none" style={placed(tabs)}>
        <TabBar
          active={active}
          onSelect={onSelect}
          upright={screen.band !== undefined}
        />
      </View>
    </>
  )
}
