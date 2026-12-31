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
  readonly href: Href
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
  if (state.elsewhere && !state.elsewhere.muted) {
    return {
      icon: 'iphone',
      title: `${state.elsewhere.count}${sync.elsewhere}`,
      note: sync.elsewhereShort,
      href: '/settings',
    }
  }
}

/** A compact link below the wordmark, on the same paper that scrolls with the days. */
export function SyncNotice({ notice }: { readonly notice: Notice }) {
  const router = useRouter()
  const { colors, textSize } = useTheme()
  const s = useSpace()
  const rowHeight =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  return (
    <Pressable
      role="button"
      onPress={() => router.push(notice.href)}
      style={({ pressed }) => ({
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
      <View style={{ flexDirection: 'row', gap: s('space2') }}>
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
        <View style={{ height: rowHeight, justifyContent: 'center' }}>
          <Icon name="forward" size={16} color="inkSecondary" />
        </View>
      </View>
      <Text variant="footnote" color="inkSecondary">
        {notice.note}
      </Text>
    </Pressable>
  )
}
