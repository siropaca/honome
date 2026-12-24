import type { TabKey } from '@honome/copy'
import { copy } from '@honome/copy'
import { noticeEmail } from '@honome/design'
import { useRouter } from 'expo-router'
import { View } from 'react-native'
import { breakableEmail } from '../components/email'
import { bookPages } from '../frame/pages'
import { useScreen } from '../frame/screen'
import {
  openCamera,
  type Said,
  updateRecords,
  useRecords,
} from '../mock/records'
import { useSession } from '../mock/session'
import { type BarFrame, stripFrame, tabBarFrame } from './barLayout'
import { RecordLayers } from './RecordLayers'
import { Strip, type StripNotice } from './Strip'
import { StripMeal } from './StripMeal'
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

/** What the strip says in place of the meal, for a beat. */
const tellings: Readonly<Record<Exclude<Said, 'kept'>, string>> = {
  undone: copy.strip.undone,
  undoneInRoll: `${copy.strip.undone}${copy.strip.undoneInRoll}`,
  rollFailed: copy.strip.rollFailed,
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
 * the strip says which account was signed in with, and after a dish is taken back, that it was.
 */
export function Bars({ active, onSelect }: BarsProps) {
  const router = useRouter()
  const screen = useScreen()
  const { meal, open, said, flight, addWay, restoring } = useRecords()
  const { signedInAs, created } = useSession()
  const signed = created ? copy.signIn.created : copy.signIn.signedIn
  const told = said && said !== 'kept' ? tellings[said] : undefined
  const notice: StripNotice | undefined = signedInAs
    ? {
        text: `${breakableEmail(noticeEmail(signedInAs))} ${signed}`,
        label: `${signedInAs} ${signed}`,
      }
    : told
      ? { text: told, label: told }
      : undefined
  const add = () => {
    if (addWay !== 'direct') {
      updateRecords({ open: 'menu' })
      return
    }
    openCamera()
    router.push('/camera')
  }
  const strip = stripFrame(screen)
  // Opened as a book, the meal's sheet is the right page and would cut the strip in two.
  const opened =
    (open === 'meal' || open === 'mealPlace') && bookPages(screen) !== undefined
  const tabs = tabBarFrame(screen)
  return (
    <>
      {opened ? null : (
        <View pointerEvents="box-none" style={placed(strip)}>
          <Strip
            height={strip.height}
            width={strip.width}
            notice={notice}
            restoring={restoring}
            onAdd={add}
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
    </>
  )
}
