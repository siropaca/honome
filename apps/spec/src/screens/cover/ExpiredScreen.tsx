import { copy } from '@honome/copy'
import { line, radius } from '@honome/design'
import {
  accountsOnPhone,
  type MockAccount,
  otherAccount,
} from '@honome/fixtures'
import { useLocalSearchParams, useRouter } from 'expo-router'
import { useEffect, useState } from 'react'
import { View } from 'react-native'
import {
  ButtonStack,
  PrimaryButton,
  QuietButton,
} from '../../components/Buttons'
import { EmailText } from '../../components/EmailText'
import { GoogleBadge } from '../../components/Google'
import { Text } from '../../components/Text'
import { Toast, useToast } from '../../components/Toast'
import {
  GooglePageStandIn,
  SignInAlertStandIn,
} from '../../frame/GoogleStandIns'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { signIn, signInMs, useSession } from '../../mock/session'
import { resumeAfterLogin } from '../../mock/sync'
import { useSpace, useTheme } from '../../theme/theme'
import { AccountLine, useStackedRows } from '../settings/parts'
import { signInFoot } from '../welcome/WelcomeDock'
import { dockOf } from '../welcome/WelcomeScreen'
import { CoverMessage, CoverPage, closeCover } from './CoverPage'

/**
 * Each look of ログインが切れました, named as its path (/expired/<state>): as it opens, signing
 * in, what is said when signing in again did not go through (as on ようこそ), and another account
 * chosen on Google's page.
 */
export const expiredStates = [
  'default',
  'cancel',
  'signing-in',
  'cancelled',
  'failed',
  'offline',
  'lost-connection',
  'server-down',
  'other-account',
] as const

/** One look of ログインが切れました. */
export type ExpiredState = (typeof expiredStates)[number]

/**
 * Whether a string names a look of ログインが切れました.
 * @param value - A path segment.
 * @returns True when it is one of expiredStates.
 */
export function isExpiredState(value: string): value is ExpiredState {
  return (expiredStates as readonly string[]).includes(value)
}

/** Where the flow is on this screen. */
type Step = ExpiredState | 'ask' | 'google'

/**
 * The account the records are in, set out as the one to choose: Google's G and the address in
 * a frame, bigger than anything else under the heading. At the larger text sizes the address
 * takes the whole width under the G.
 */
function RecordsAccount({ email }: { readonly email: string }) {
  const { colors } = useTheme()
  const s = useSpace()
  const stacked = useStackedRows()
  return (
    <View
      style={{
        flexDirection: stacked ? 'column' : 'row',
        alignItems: stacked ? 'flex-start' : 'center',
        gap: s('space3'),
        padding: s('space4'),
        borderWidth: line.hairline,
        borderColor: colors.rule,
        borderRadius: radius.radiusPhoto * 3,
        backgroundColor: colors.surface,
      }}
    >
      <GoogleBadge size={40} />
      <EmailText
        variant="body"
        email={email}
        style={stacked ? undefined : { flex: 1 }}
      />
    </View>
  )
}

/** The account chosen on Google's page, set small, as the one that is not it. */
function ChosenAccount({ email }: { readonly email: string }) {
  return (
    <View style={{ gap: 2 }}>
      <Text variant="footnote" color="inkSecondary">
        {copy.expired.chosen}
      </Text>
      <EmailText variant="footnote" color="inkSecondary" email={email} />
    </View>
  )
}

/**
 * ログインが切れました: shown in place of the tabs when HONOME's server no longer takes the
 * sign-in. It says the records are still there and asks to sign in with the same Google account,
 * whose address is set by the button. Signing in again can fail as on ようこそ, and says so in
 * the same words, in the toast at the top. When another account is chosen on Google's page, it
 * says so: the earlier account, where the records are, comes first and the button chooses it
 * again; the one chosen is set small. Someone who cannot use the earlier account any more logs out, back to
 * ようこそ, where any account can be chosen (and the consent asked when it is a new one).
 */
export function ExpiredScreen({ initial }: { readonly initial: ExpiredState }) {
  const router = useRouter()
  const { start } = useLocalSearchParams<{ start?: string }>()
  const s = useSpace()
  const session = useSession()
  const previous = session.account
  const screen = useScreen()
  const pages = bookPages(screen)
  const book = pages !== undefined
  const canClose = initial === 'cancel'
  const first = canClose ? 'default' : initial
  const [step, setStep] = useState<Step>(
    canClose && start === 'signin' ? 'ask' : first,
  )
  const [back, setBack] = useState<ExpiredState>(
    first === 'signing-in' ? 'default' : first,
  )
  const onClose = canClose ? () => closeCover(router) : undefined
  const [chosen, setChosen] = useState<MockAccount>(otherAccount)
  const [moving, setMoving] = useState(false)

  useEffect(() => {
    if (step !== 'signing-in' || !moving) return
    const timer = setTimeout(() => {
      signIn(previous, true)
      if (canClose) {
        resumeAfterLogin()
        closeCover(router)
      } else {
        router.replace('/')
      }
    }, signInMs)
    return () => clearTimeout(timer)
  }, [step, moving, router, previous, canClose])

  /**
   * Opens the OS's alert on the way to Google's page.
   * @param from - The look to come back to when it is cancelled.
   */
  function ask(from: ExpiredState) {
    setBack(from)
    setStep('ask')
  }

  const look: ExpiredState = step === 'ask' || step === 'google' ? back : step
  const dock = dockOf(look)
  // Gone while signing in goes on (the OS's alert, Google's page, signing in).
  const notice =
    step === 'ask' || step === 'google' || dock.kind === 'signingIn'
      ? undefined
      : dock.note
  const [toastShown, closeToast] = useToast(notice)
  const [toastBottom, setToastBottom] = useState<number>()

  const overlays = (
    <>
      {step === 'ask' ? (
        <SignInAlertStandIn
          onCancel={() =>
            setStep(back === 'other-account' ? back : 'cancelled')
          }
          onContinue={() => setStep('google')}
        />
      ) : null}
      {step === 'google' ? (
        <GooglePageStandIn
          accounts={accountsOnPhone}
          onCancel={() =>
            setStep(back === 'other-account' ? back : 'cancelled')
          }
          onChoose={(a) => {
            if (a.email === previous.email) {
              setMoving(true)
              setStep('signing-in')
            } else {
              setChosen(a)
              setStep('other-account')
            }
          }}
        />
      ) : null}
    </>
  )

  if (look === 'other-account')
    return (
      <View style={{ flex: 1 }}>
        <CoverPage
          onClose={onClose}
          message={
            <CoverMessage
              title={copy.expired.otherTitle}
              body={copy.expired.otherBody}
            >
              <RecordsAccount email={previous.email} />
            </CoverMessage>
          }
          // Read under the earlier account on a narrow page, and level with it, over the
          // buttons, across a book.
          details={
            book ? undefined : (
              <View style={{ marginTop: s('space2') }}>
                <ChosenAccount email={chosen.email} />
              </View>
            )
          }
          near={book ? <ChosenAccount email={chosen.email} /> : undefined}
          buttons={
            <ButtonStack>
              <PrimaryButton
                label={copy.expired.chooseAgain}
                onPress={() => ask('other-account')}
              />
              <QuietButton
                label={copy.expired.signOut}
                onPress={() => router.replace('/welcome/signed-out')}
              />
            </ButtonStack>
          }
          after={
            <Text variant="footnote" color="inkSecondary">
              {copy.expired.signOutNote}
            </Text>
          }
        />
        {overlays}
      </View>
    )

  const foot = signInFoot(dock, {
    label: copy.expired.google,
    apple: false,
    consent: false,
    onGoogle: () => ask(look),
    onRetry: () => {
      setMoving(true)
      setStep('signing-in')
    },
    onChooseAgain: () => ask(look),
  })
  return (
    <View style={{ flex: 1 }}>
      <CoverPage
        onClose={onClose}
        message={
          <CoverMessage title={copy.expired.title} body={copy.expired.body} />
        }
        near={
          dock.kind === 'signingIn' ? undefined : (
            <AccountLine
              email={previous.email}
              caption={copy.expired.account}
            />
          )
        }
        buttons={foot.buttons}
        toastBottom={toastShown && notice ? toastBottom : undefined}
      />
      {toastShown && notice ? (
        <Toast
          text={notice}
          page={pages ? pages.right : { left: 0, width: contentWidth(screen) }}
          onClose={closeToast}
          onBottom={setToastBottom}
        />
      ) : null}
      {overlays}
    </View>
  )
}
