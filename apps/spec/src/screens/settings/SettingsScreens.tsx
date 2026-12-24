import { copy } from '@honome/copy'
import { longAccount } from '@honome/fixtures'
import { type Href, useRouter } from 'expo-router'
import { type ReactNode, useState } from 'react'
import { View } from 'react-native'
import { QuietButton } from '../../components/Buttons'
import { BandButtons, TopButtons } from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { RoundButton } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { contentWidth, type Span, useScreen } from '../../frame/screen'
import {
  countAllUnsent,
  freshRecords,
  setScene,
  useRecords,
} from '../../mock/records'
import { clearSignedInNotice, useSession } from '../../mock/session'
import { barsSpace } from '../../shell/barLayout'
import { useSpace } from '../../theme/theme'
import { AccountLine, AccountRow, SettingsGroup, SettingsPage } from './parts'

/**
 * Goes back one page, or, when the page was opened by its URL with nothing under it, to the
 * page it was opened from.
 * @param router - The router.
 * @param parent - Where the page is opened from.
 */
function goBack(router: ReturnType<typeof useRouter>, parent: Href): void {
  if (router.canGoBack()) router.back()
  else router.replace(parent)
}

/**
 * What 設定 holds, in this stage only the section アカウント; then, after every section, the way
 * to another account and ログアウト as a quiet button, so it is reached without opening a page
 * (作り手の指摘、2026-12-24).
 */
function SettingsRows({
  email,
  selected,
  onAccount,
  onSignOut,
}: {
  readonly email: string
  /** On the left page of a book: the row open on the right page. */
  readonly selected?: 'account'
  readonly onAccount?: () => void
  readonly onSignOut: () => void
}) {
  const s = useSpace()
  return (
    <>
      <SettingsGroup title={copy.settings.accountSection}>
        <AccountRow
          email={email}
          selected={selected === 'account'}
          onPress={onAccount}
        />
      </SettingsGroup>
      <View style={{ gap: s('space3') }}>
        <Text variant="footnote" color="inkSecondary">
          {copy.settings.signOutNote}
        </Text>
        <QuietButton label={copy.settings.signOut} onPress={onSignOut} />
      </View>
    </>
  )
}

/**
 * The page アカウント's own content, under its title: the account and where the records are.
 * Deleting the account joins it in stage 20.
 */
function AccountContent({ email }: { readonly email: string }) {
  const s = useSpace()
  return (
    <View style={{ gap: s('space3') }}>
      <AccountLine email={email} />
      <Text variant="footnote" color="inkSecondary">
        {copy.settings.accountNote}
      </Text>
    </View>
  )
}

/**
 * ログアウト, asked first with the OS's alert that the records are not deleted; then ようこそ
 * comes back, saying so. With records on this iPhone only, it says how many and what would lose
 * them, and whether a photo was taken and not kept. The same from 設定 and from 設定 opened across
 * a book.
 * @param initiallyAsking - Whether the alert is up from the start (the pattern sign-out).
 * @returns What starts it, and the alert while it is asked.
 */
function useSignOut(initiallyAsking: boolean): {
  readonly ask: () => void
  readonly alert: ReactNode
} {
  const router = useRouter()
  const [asking, setAsking] = useState(initiallyAsking)
  const records = useRecords()
  const { draft } = records
  const unsent = countAllUnsent(records)
  const message = [
    unsent > 0
      ? `${unsent}${copy.meal.dishes}${copy.settings.unsentMessage}`
      : copy.settings.signOutMessage,
    ...(draft
      ? [
          unsent > 0
            ? copy.settings.unsavedMessage
            : copy.settings.unsavedOnlyMessage,
        ]
      : []),
  ].join('')
  const alert = asking ? (
    <OsAlert
      title={
        unsent > 0
          ? copy.settings.unsentQuestion
          : copy.settings.signOutQuestion
      }
      message={message}
      actions={[
        {
          label: copy.settings.cancel,
          onPress: () => setAsking(false),
        },
        {
          label: copy.settings.signOut,
          destructive: true,
          onPress: () => {
            clearSignedInNotice()
            setScene(freshRecords)
            router.replace('/welcome/signed-out')
          },
        },
      ]}
    />
  ) : null
  return { ask: () => setAsking(true), alert }
}

/**
 * 設定 and its アカウント on the iPhone Duo opened like a book: a screen covering both pages
 * (layouts.md "本の形"), 設定 on the left with the ribbon at アカウント, アカウント on the right,
 * and × at the top of the side band, back to 日々.
 */
function SettingsSpread({
  email,
  onSignOut,
}: {
  readonly email: string
  readonly onSignOut: () => void
}) {
  const router = useRouter()
  const screen = useScreen()
  const s = useSpace()
  const pages = bookPages(screen)
  if (!pages) return null
  const bottom = screen.bottom + s('space6')
  return (
    <View style={{ flex: 1 }}>
      <SettingsPage
        span={pages.left}
        title={copy.settings.title}
        topRow={false}
        bottomSpace={bottom}
      >
        <SettingsRows email={email} selected="account" onSignOut={onSignOut} />
      </SettingsPage>
      <SettingsPage
        span={pages.right}
        title={copy.settings.account}
        topRow={false}
        bottomSpace={bottom}
      >
        <AccountContent email={email} />
      </SettingsPage>
      <BandButtons>
        <RoundButton
          icon="close"
          label={copy.settings.close}
          onPress={() => router.navigate('/')}
        />
      </BandButtons>
    </View>
  )
}

/**
 * A page of 設定 opened in 日々: back at the top left (or at the top of the side band on the
 * closed iPhone Duo), the bars staying under it.
 */
function SettingsPageInDays({
  title,
  parent,
  children,
}: {
  readonly title: string
  readonly parent: Href
  readonly children: ReactNode
}) {
  const router = useRouter()
  const screen = useScreen()
  const span: Span = { left: 0, width: contentWidth(screen) }
  const back = (
    <RoundButton
      icon="back"
      label={copy.nav.back}
      onPress={() => goBack(router, parent)}
    />
  )
  return (
    <View style={{ flex: 1 }}>
      <SettingsPage
        span={span}
        title={title}
        topRow={!screen.band}
        bottomSpace={barsSpace(screen)}
      >
        {children}
      </SettingsPage>
      {screen.band ? (
        <BandButtons>{back}</BandButtons>
      ) : (
        <TopButtons left={back} />
      )}
    </View>
  )
}

/**
 * 設定 (the gear at the top right of 日々), in this stage only its section アカウント: one row
 * with the address signed in with, opening アカウント (settings.md "設定"), and ログアウト at the
 * end. The other sections come in stage 20. ログアウト asks first, saying that the records are
 * not deleted; then ようこそ comes back, where Google's page lets any account be chosen, so
 * someone signed in with the wrong one chooses again there.
 */
export function SettingsScreen({
  asksSignOut = false,
}: {
  /** Whether the alert of ログアウト is up from the start (/settings/sign-out). */
  readonly asksSignOut?: boolean
}) {
  const router = useRouter()
  const screen = useScreen()
  const { account } = useSession()
  const { ask, alert } = useSignOut(asksSignOut)
  return (
    <View style={{ flex: 1 }}>
      {bookPages(screen) ? (
        <SettingsSpread email={account.email} onSignOut={ask} />
      ) : (
        <SettingsPageInDays title={copy.settings.title} parent="/">
          <SettingsRows
            email={account.email}
            onAccount={() => router.push('/settings/account')}
            onSignOut={ask}
          />
        </SettingsPageInDays>
      )}
      {alert}
    </View>
  )
}

/** Each look of アカウント, named as its path (/settings/account/<state>). */
export const accountStates = ['default', 'long-email'] as const

/** One look of アカウント. */
export type AccountState = (typeof accountStates)[number]

/**
 * Whether a string names a look of アカウント.
 * @param value - A path segment.
 * @returns True when it is one of accountStates.
 */
export function isAccountState(value: string): value is AccountState {
  return (accountStates as readonly string[]).includes(value)
}

/**
 * アカウント (onboarding.md): the Google account signed in with (the one chosen on Google's page,
 * kept while the mock is clicked through), and where its records are kept.
 */
export function AccountScreen({ initial }: { readonly initial: AccountState }) {
  const screen = useScreen()
  const { account } = useSession()
  const { ask, alert } = useSignOut(false)
  const email = initial === 'long-email' ? longAccount.email : account.email
  if (bookPages(screen))
    return (
      <View style={{ flex: 1 }}>
        <SettingsSpread email={email} onSignOut={ask} />
        {alert}
      </View>
    )
  return (
    <SettingsPageInDays title={copy.settings.account} parent="/settings">
      <AccountContent email={email} />
    </SettingsPageInDays>
  )
}
