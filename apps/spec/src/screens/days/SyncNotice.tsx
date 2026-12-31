import { copy } from '@honome/copy'
import {
  type IconName,
  line,
  radius,
  screenMargin,
  textStyles,
  withAlpha,
} from '@honome/design'
import { type Href, useRouter } from 'expo-router'
import { Pressable, View } from 'react-native'
import { Icon } from '../../components/Icon'
import { Text } from '../../components/Text'
import {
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
      note: delay === 'offline' ? sync.listOffline : sync.listDown,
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
  const { colors, textSize } = useTheme()
  const s = useSpace()
  const { href } = notice
  const rowHeight =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  return (
    <Pressable
      role={href ? 'button' : undefined}
      disabled={!href}
      onPress={href ? () => router.push(href) : undefined}
      style={({ pressed }) => ({
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space2'),
        marginHorizontal: screenMargin,
        marginBottom: s('space3'),
        paddingHorizontal: s('space3'),
        paddingVertical: s('space2'),
        borderWidth: line.hairline,
        borderRadius: radius.radiusField,
        // Match Caution's tint on the current appearance, without adding a fill to other notices.
        borderColor: notice.caution ? withAlpha(colors.shu, 0.45) : colors.rule,
        backgroundColor: notice.caution
          ? withAlpha(colors.shu, 0.08)
          : undefined,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <View style={{ flex: 1, minWidth: 0 }}>
        <View style={{ flexDirection: 'row', gap: s('space1') }}>
          <View style={{ height: rowHeight, justifyContent: 'center' }}>
            <Icon
              name={notice.icon}
              size={20}
              color={notice.caution ? 'shu' : 'ink'}
            />
          </View>
          <Text
            variant="subhead"
            style={{ fontWeight: '600', flex: 1, minWidth: 0 }}
          >
            {notice.title}
          </Text>
        </View>
        <Text variant="footnote" color="inkSecondary">
          {notice.note}
        </Text>
      </View>
      {href ? <Icon name="forward" size={16} color="inkSecondary" /> : null}
    </Pressable>
  )
}
