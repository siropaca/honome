import { copy } from '@honome/copy'
import { type IconName, screenMargin, textStyles } from '@honome/design'
import { type Href, useRouter } from 'expo-router'
import { Pressable, View } from 'react-native'
import { Icon } from '../../components/Icon'
import { NoticeBox } from '../../components/NoticeBox'
import { Text } from '../../components/Text'
import {
  type Connection,
  expiredLate,
  expiredNote,
  type SyncState,
  stuckTitle,
} from '../../mock/sync'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'

interface Notice {
  readonly icon: IconName
  readonly title: string
  readonly note: string
  /** Where to act. Absent where waiting is all there is to do. */
  readonly href?: Href
  readonly caution?: boolean
}

/** Chooses the only notice above the list, in the order the reader can act on it. */
export function syncNotice(
  state: SyncState,
  unsent: number,
): Notice | undefined {
  const { sync } = copy
  if (state.expired) {
    return {
      icon: 'person',
      title: copy.expired.title,
      note: expiredNote(state, unsent),
      href: '/expired/cancel',
      caution: expiredLate(state, unsent),
    }
  }
  if (state.progress?.kind === 'stuck') {
    return {
      icon: 'caution',
      title: stuckTitle(state.progress.days),
      note: `${unsent}${sync.onlyHere}`,
      href: '/settings',
      caution: true,
    }
  }
  if (state.incompatible) {
    return {
      icon: 'info',
      title: sync.updateTitle,
      note: `${state.incompatible}${sync.updateNote}`,
      href: { pathname: '/update', params: { sync: '1' } },
    }
  }
  const delay = state.listDelay ?? state.photoDelay
  if (delay) {
    return {
      icon: delay === 'offline' ? 'wifiOff' : 'info',
      title: state.listDelay ? sync.listTitle : sync.photosTitle,
      note: delay === 'offline' ? sync.photosOffline : sync.photosDown,
    }
  }
  if (state.elsewhere && !state.elsewhere.muted) {
    return {
      icon: 'iphone',
      title: `${state.elsewhere.count}${sync.elsewhere}`,
      note: sync.elsewhereShort,
      href: '/settings',
    }
  }
}

/**
 * The box below the wordmark, on the same paper that scrolls with the days: a link where there
 * is something to do, with its arrow at the middle of the whole box, and still where the reader
 * only waits.
 */
export function SyncNotice({ notice }: { readonly notice: Notice }) {
  const router = useRouter()
  const s = useSpace()
  const { href } = notice
  return (
    <Pressable
      role={href ? 'button' : undefined}
      disabled={!href}
      onPress={href ? () => router.push(href) : undefined}
      style={({ pressed }) => ({
        marginHorizontal: screenMargin,
        marginBottom: s('space3'),
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <NoticeBox
        icon={notice.icon}
        title={notice.title}
        note={notice.note}
        caution={notice.caution}
        opens={href !== undefined}
      />
    </Pressable>
  )
}

/**
 * In place of the days on a new iPhone while none of them can come: nothing else is on the page,
 * so it is set as the pages that ask to sign in again or to update are (CoverMessage), under the
 * wordmark that is already there.
 */
export function ListWaiting({ cause }: { readonly cause: Connection }) {
  const { textSize } = useTheme()
  const s = useSpace()
  const offline = cause === 'offline'
  return (
    <View style={{ marginHorizontal: screenMargin, gap: s('space4') }}>
      <View style={{ flexDirection: 'row', gap: s('space2') }}>
        <View
          style={{
            height:
              textStyles.title.lineHeight *
              tokenScale(textStyles.title, textSize),
            justifyContent: 'center',
          }}
        >
          <Icon name={offline ? 'wifiOff' : 'info'} size={26} color="ink" />
        </View>
        <Text variant="title" style={{ flex: 1, minWidth: 0 }}>
          {copy.sync.listTitle}
        </Text>
      </View>
      <Text variant="body">
        {offline ? copy.sync.listOffline : copy.sync.listDown}
      </Text>
    </View>
  )
}
