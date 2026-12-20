import { copy } from '@honome/copy'
import type { Ref } from 'react'
import { type TextInstance, View } from 'react-native'
import {
  ButtonStack,
  PrimaryButton,
  QuietButton,
} from '../../components/Buttons'
import { Consent, type LegalDoc } from '../../components/Consent'
import { breakableEmail } from '../../components/email'
import type { FootedPageProps } from '../../components/FootedPage'
import { GoogleButton } from '../../components/Google'
import { Spinner } from '../../components/Spinner'
import { Text } from '../../components/Text'
import {
  type AppleButtonLook,
  AppleSignInButton,
} from '../../frame/AppleButton'
import { useSpace } from '../../theme/theme'
import { SignInNote } from './parts'

/**
 * What the foot of a page that signs in shows: the button (with what happened just before, when
 * something did), signing in, or the way to go on when signing in stopped half way.
 */
export type DockState =
  | { readonly kind: 'button'; readonly note?: string }
  | { readonly kind: 'signingIn'; readonly email: string }
  | { readonly kind: 'retry'; readonly note: string; readonly email: string }

/** The wheel and the address being signed in, in place of the button. */
export function SigningIn({ email }: { readonly email: string }) {
  const s = useSpace()
  return (
    <View
      accessible
      accessibilityLiveRegion="polite"
      accessibilityLabel={`${copy.signIn.signingIn} ${email}`}
      style={{
        alignSelf: 'stretch',
        alignItems: 'center',
        gap: s('space2'),
        paddingVertical: s('space2'),
      }}
    >
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
        <Spinner />
        <Text variant="body">{copy.signIn.signingIn}</Text>
      </View>
      <Text
        variant="footnote"
        color="inkSecondary"
        align="center"
        style={{ overflowWrap: 'anywhere' } as object}
      >
        {breakableEmail(email)}
      </Text>
    </View>
  )
}

/**
 * The parts of the foot of a page that signs in (FootedPage), for its state: over the buttons,
 * what just happened; the buttons (Google's over Sign in with Apple, the same size; Google first
 * is the maker's call, 作り手の判断 2026-12-18), the wheel, or 「もう一度試す」 with
 * 「アカウントを選び直す」; under the buttons, one consent for both when they may make an
 * account. Sign in with Apple does nothing until stage 22, so it has no failures of its own.
 * @param state - What the foot shows.
 * @param options - Google's button's words, whether Apple's is with it, whether the consent goes
 * under them, and what pressing does.
 * @returns The foot's parts.
 */
export function signInFoot(
  state: DockState,
  options: {
    readonly label: string
    /**
     * Whether Sign in with Apple is offered under Google's button (ようこそ; a page signing in
     * again offers only the way signed in with before).
     */
    readonly apple: boolean
    /**
     * The buttons' own styles when they stand on something other than the paper (ようこそ's
     * films): Google's theme, and Apple's look.
     */
    readonly googleTheme?: 'light' | 'dark'
    readonly appleLook?: AppleButtonLook
    /** How strongly Apple's outline shows, 0 to 1 (its whiteOutline look). */
    readonly appleEdge?: number
    readonly consent: boolean
    /** The consent's line height as a ratio of its size (set tighter over a film). */
    readonly consentLeading?: number
    /** Gets each link of the consent (to give focus back to it). */
    readonly linkRef?: (doc: LegalDoc) => Ref<TextInstance>
    readonly onGoogle?: () => void
    readonly onRetry?: () => void
    readonly onChooseAgain?: () => void
    readonly onOpen?: (doc: LegalDoc) => void
  },
): Pick<FootedPageProps, 'near' | 'buttons' | 'after'> {
  if (state.kind === 'signingIn')
    return { buttons: <SigningIn email={state.email} /> }
  if (state.kind === 'retry')
    return {
      near: <SignInNote text={state.note} email={state.email} />,
      buttons: (
        <ButtonStack>
          <PrimaryButton label={copy.signIn.retry} onPress={options.onRetry} />
          <QuietButton
            label={copy.signIn.chooseAgain}
            onPress={options.onChooseAgain}
          />
        </ButtonStack>
      ),
    }
  const google = (
    <GoogleButton
      label={options.label}
      onPress={options.onGoogle}
      theme={options.googleTheme}
    />
  )
  return {
    near: state.note ? <SignInNote text={state.note} /> : undefined,
    buttons: options.apple ? (
      <ButtonStack>
        {google}
        <AppleSignInButton look={options.appleLook} edge={options.appleEdge} />
      </ButtonStack>
    ) : (
      google
    ),
    after: options.consent ? (
      <Consent
        onOpen={options.onOpen}
        align="left"
        leading={options.consentLeading}
        linkRef={options.linkRef}
      />
    ) : undefined,
  }
}
