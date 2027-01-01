import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  type IconName,
  line,
  printGap,
  screenMargin,
  space,
  textStyles,
} from '@honome/design'
import { useRouter } from 'expo-router'
import type { ReactNode } from 'react'
import { ScrollView, View } from 'react-native'
import { PrimaryButton } from '../../components/Buttons'
import { Caution } from '../../components/Caution'
import { GoogleButton } from '../../components/Google'
import { Icon } from '../../components/Icon'
import { OsAlert } from '../../components/OsAlert'
import { Print } from '../../components/Print'
import { Slip } from '../../components/Slip'
import { Spinner } from '../../components/Spinner'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { type Dish, useRecords } from '../../mock/records'
import {
  askToMuteElsewhere,
  expiredLate,
  expiredNote,
  muteElsewhere,
  retrySync,
  stuckTitle,
  syncCause,
  useSync,
} from '../../mock/sync'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'
import { PageRow, SettingsGroup } from './parts'

/** The heading and reason of one sync condition, with an icon when it has one. */
function Summary({
  title,
  note,
  icon,
  caution = false,
  running = false,
}: {
  readonly title: string
  readonly note?: string
  readonly icon?: IconName
  readonly caution?: boolean
  readonly running?: boolean
}) {
  const { textSize } = useTheme()
  const s = useSpace()
  const firstLine =
    textStyles.body.lineHeight * tokenScale(textStyles.body, textSize)
  return (
    <View style={{ flexDirection: 'row', gap: s('space2') }}>
      {icon || running ? (
        <View style={{ height: firstLine, justifyContent: 'center' }}>
          {running ? (
            <Spinner />
          ) : icon ? (
            <Icon name={icon} size={20} color={caution ? 'shu' : 'ink'} />
          ) : null}
        </View>
      ) : null}
      <View style={{ flex: 1, minWidth: 0, gap: s('space1') }}>
        <Text variant="body" style={{ fontWeight: '600' }}>
          {title}
        </Text>
        {note ? (
          <Text variant="footnote" color="inkSecondary">
            {note}
          </Text>
        ) : null}
      </View>
    </View>
  )
}

/** Prints across the row, the last cut in half to show that more follow. */
const pendingShown = 4.5

/** Each queued photo has an equal place in a sideways scroll, including the last one. */
function PendingPrints({ dishes }: { readonly dishes: readonly Dish[] }) {
  const s = useSpace()
  const screen = useScreen()
  const page = bookPages(screen)?.left.width ?? contentWidth(screen)
  const width = Math.min(page - screenMargin * 2, controlMaxWidth)
  const gap = space[printGap]
  const size = (width - gap * Math.floor(pendingShown)) / pendingShown
  if (!dishes.length) return null
  return (
    <View style={{ gap: s('space2') }}>
      <Text variant="footnote" color="inkSecondary">
        {copy.sync.waiting}
      </Text>
      <ScrollView
        horizontal
        showsHorizontalScrollIndicator={false}
        contentContainerStyle={{ gap }}
      >
        {dishes.map(({ id, photo, name }) =>
          photo ? (
            <Print key={id} photo={photo} size={size} />
          ) : (
            <Slip key={id} name={name} width={size} />
          ),
        )}
      </ScrollView>
    </View>
  )
}

/** The same warning the meal's sheet gives, with the number of local dishes. */
function LocalCaution({ count }: { readonly count: number }) {
  return (
    <Caution
      title={copy.sync.cautionTitle}
      note={`${copy.sync.cautionBefore}${count}${copy.sync.cautionAfter}`}
    />
  )
}

/** The sync section, above the account, with one row group per active condition. */
export function SyncSettings() {
  const { sync } = copy
  const state = useSync()
  const { meal, past } = useRecords()
  const router = useRouter()
  const { colors } = useTheme()
  const screen = useScreen()
  const s = useSpace()
  const pending = [meal, ...past].flatMap(
    (item) => item?.dishes.filter(({ sync }) => sync !== 'sent') ?? [],
  )
  const count = pending.length
  const { expired, incompatible, elsewhere, total } = state
  // Records left by another scene are waiting, whatever this one says of the sync.
  const progress =
    state.progress?.kind === 'done' && count > 0
      ? ({ kind: 'waiting', cause: 'offline' } as const)
      : state.progress
  const sections: { readonly key: string; readonly content: ReactNode }[] = []

  if (expired) {
    sections.push({
      key: 'expired',
      content: (
        <>
          <Summary
            title={copy.expired.title}
            note={expiredNote(state, count)}
            icon="person"
            caution={expiredLate(state, count)}
          />
          {count > 0 ? <LocalCaution count={count} /> : null}
          <GoogleButton
            label={copy.expired.google}
            onPress={() =>
              router.push({
                pathname: '/expired/cancel',
                params: { start: 'signin' },
              })
            }
          />
          <PendingPrints dishes={pending} />
        </>
      ),
    })
  } else if (progress?.kind === 'stuck' || progress?.kind === 'waiting') {
    const stuck = progress.kind === 'stuck'
    sections.push({
      key: 'waiting',
      content: (
        <>
          <Summary
            title={
              count === 0 && state.removed
                ? `${sync.removedWaitingBefore}${state.removed}${sync.waitingTitle}`
                : stuck
                  ? stuckTitle(progress.days)
                  : `${count}${sync.waitingTitle}`
            }
            note={syncCause(progress.cause)}
            icon={stuck && count > 0 ? 'caution' : 'info'}
            caution={stuck && count > 0}
          />
          {count > 0 ? <LocalCaution count={count} /> : null}
          {progress.cause === 'unknown' ? (
            <PrimaryButton label={sync.now} onPress={retrySync} />
          ) : null}
          <PendingPrints dishes={pending} />
        </>
      ),
    })
  } else if (progress?.kind === 'running') {
    sections.push({
      key: 'running',
      content: (
        <Summary
          title={`${count}${sync.syncing}`}
          note={sync.syncingNote}
          running
        />
      ),
    })
  } else if (progress?.kind === 'done' || (!elsewhere && !incompatible)) {
    sections.push({
      key: 'done',
      content: (
        <Summary
          title={total ? `${total}${sync.done}` : sync.doneNone}
          note={total ? sync.doneNote : undefined}
          icon="check"
        />
      ),
    })
  }
  if (elsewhere) {
    sections.push({
      key: 'elsewhere',
      content: (
        <>
          <Summary
            title={`${elsewhere.count}${sync.elsewhere}`}
            note={sync.elsewhereNote}
            icon="iphone"
          />
          {elsewhere.muted ? null : (
            <PageRow
              label={sync.elsewhereGone}
              onPress={() => askToMuteElsewhere(true)}
            />
          )}
        </>
      ),
    })
  }
  if (incompatible) {
    sections.push({
      key: 'update',
      content: (
        <>
          <Summary
            title={sync.updateTitle}
            note={`${incompatible}${sync.updateNote}`}
            icon="info"
          />
          <PrimaryButton
            label={copy.update.appStore}
            onPress={() =>
              router.push({ pathname: '/update', params: { sync: '1' } })
            }
          />
        </>
      ),
    })
  }
  return (
    <SettingsGroup title={sync.section}>
      {sections.map(({ key, content }, index) => (
        <View
          key={key}
          style={{
            paddingTop: s('space3'),
            paddingBottom:
              index < sections.length - 1 ? s('space4') : undefined,
            gap: s('space3'),
            borderTopWidth: index ? line.hairline : 0,
            borderTopColor: colors.rule,
          }}
        >
          {content}
        </View>
      ))}
      {state.asksElsewhere && elsewhere && !elsewhere.muted ? (
        <OsAlert
          page={
            bookPages(screen)?.left ?? { left: 0, width: contentWidth(screen) }
          }
          title={sync.elsewhereGoneAsk}
          message={sync.elsewhereGoneNote}
          actions={[
            {
              label: copy.settings.cancel,
              onPress: () => askToMuteElsewhere(false),
            },
            {
              label: sync.elsewhereGoneYes,
              onPress: muteElsewhere,
            },
          ]}
        />
      ) : null}
    </SettingsGroup>
  )
}
