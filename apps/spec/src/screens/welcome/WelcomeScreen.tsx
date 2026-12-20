import { copy } from '@honome/copy'
import { paletteFor, screenMargin } from '@honome/design'
import { useLocalSearchParams, useRouter } from 'expo-router'
import { type ReactNode, useEffect, useMemo, useRef, useState } from 'react'
import { type TextInstance, View } from 'react-native'
import { Behind, inertProps } from '../../components/Behind'
import { buttonMinHeight, controlMaxWidth } from '../../components/Buttons'
import type { LegalDoc } from '../../components/Consent'
import { FootedPage, HeldFoot, useLargeText } from '../../components/FootedPage'
import { useReadableWidth } from '../../components/measure'
import {
  GooglePageStandIn,
  SignInAlertStandIn,
} from '../../frame/GoogleStandIns'
import { bookPages } from '../../frame/pages'
import { contentWidth, type Span, useScreen } from '../../frame/screen'
import { useHomeIndicatorStyle, useStatusBarStyle } from '../../frame/statusBar'
import {
  accountsOnPhone,
  type MockAccount,
  signInMs,
} from '../../mock/accounts'
import { signIn, useSession } from '../../mock/session'
import { OnPaper, useSpace, useTheme } from '../../theme/theme'
import { LegalSheet } from '../legal/LegalSheet'
import { FilmStill } from './FilmStill'
import { estimatedFoot, type FootPlace, filmGeometry } from './filmLayout'
import type { PaperOver, SampleStart } from './filmProps'
import { SampleDayLarge, WelcomeTitle } from './parts'
import { type DockState, signInFoot } from './WelcomeDock'
import { WelcomeFilm } from './WelcomeFilm'

/**
 * Each look of ようこそ, named as its path (/welcome/<state>): the page as it opens, the OS's
 * alert and Google's page on the way to signing in, signing in, what is said when signing in
 * did not go through, back after ログアウト, and the documents opened from the consent.
 */
export const welcomeStates = [
  'default',
  'ask',
  'google',
  'signing-in',
  'cancelled',
  'failed',
  'offline',
  'lost-connection',
  'server-down',
  'signed-out',
  'terms',
  'privacy',
] as const

/** One look of ようこそ. */
export type WelcomeState = (typeof welcomeStates)[number]

/**
 * Whether a string names a look of ようこそ.
 * @param value - A path segment.
 * @returns True when it is one of welcomeStates.
 */
export function isWelcomeState(value: string): value is WelcomeState {
  return (welcomeStates as readonly string[]).includes(value)
}

/** The note set over the button in each look that has one. */
export const signInNotes = {
  cancelled: copy.signIn.cancelled,
  failed: copy.signIn.failed,
  offline: copy.signIn.offline,
  'signed-out': copy.signIn.signedOut,
  'lost-connection': copy.signIn.lostConnection,
  'server-down': copy.signIn.serverDown,
} as const

/**
 * What the foot shows in a look of a page that signs in.
 * @param state - The look.
 * @param account - The account being signed in.
 * @returns The foot's state.
 */
export function dockOf(state: string, account: MockAccount): DockState {
  if (state === 'signing-in') return { kind: 'signingIn', email: account.email }
  if (state === 'lost-connection' || state === 'server-down')
    return {
      kind: 'retry',
      note: signInNotes[state],
      email: account.email,
    }
  const note =
    state in signInNotes
      ? signInNotes[state as keyof typeof signInNotes]
      : undefined
  return { kind: 'button', note }
}

/** The looks after a sign-in button was pressed: the sample has come to rest in them. */
const signInLooks: readonly WelcomeState[] = [
  'ask',
  'google',
  'signing-in',
  'cancelled',
  'failed',
  'offline',
  'lost-connection',
  'server-down',
]

/** The looks with something over the page (the OS's alert, Google's page, a document). */
const coveredLooks: readonly WelcomeState[] = [
  'ask',
  'google',
  'terms',
  'privacy',
]

/** The looks with a notice over the buttons: the record is set over the tallest of them. */
const noticeLooks = Object.keys(
  signInNotes,
) as readonly (keyof typeof signInNotes)[]

/** The ink of the dark paper: the page under the title and the way in, over no film. */
const ink = paletteFor('dark').paper

/**
 * The consent's line height for its size, at the usual text sizes: a little tighter than the
 * footnote's, so the foot takes less of the films and the record stays clear of the dishes.
 */
const consentLeading = 18 / 13

/**
 * The page at the larger text sizes (r6-loop.md "縦の並び", さらに大きな文字), and where the
 * question would not fit over the films: the title, still, from a little under the status bar;
 * then the day's three moments, each its still film the page's width across and its record in
 * large type under it. The first still is shorter on a short screen, and shorter still when it
 * must be, so the title, the first film, its time and place and the dish's name all show
 * before scrolling.
 */
const largePage = {
  top: { short: 16, tall: 22 },
  title: { symbol: 46, wordmark: 25 },
  stillGap: 30,
  stillHeight: { short: 200, tall: 300 },
  /** The least the first film is cut to, so it still reads as a picture of the dish. */
  stillLeast: 120,
  recordGap: 18,
  /** Between one moment's record and the next moment's still. */
  dishGap: 36,
  /** Kept between the first record and the held foot. */
  recordRoom: 16,
} as const

/**
 * The first still film's height at the larger text sizes: its own, or less, so the record under
 * it is whole over the held buttons before scrolling (never less than stillLeast).
 * @param most - Its own height on this screen.
 * @param room - What the title, the gaps and the record leave above the foot, if measured.
 * @returns The height.
 */
function largeStillHeight(most: number, room: number | undefined): number {
  if (room === undefined) return most
  return Math.max(largePage.stillLeast, Math.min(most, room))
}

/** A screen at most this tall is short (the iPhone SE). */
const shortScreen = 700

/**
 * Reads ?t=<ms>: the moving sample drawn at that time, as while running (for the patterns'
 * shots). It wins over Reduce Motion, which the shots are taken with.
 * @param value - The parameter.
 * @returns Seconds, or undefined.
 */
function heldTime(value: string | undefined): number | undefined {
  if (value === undefined || value === '') return undefined
  const ms = Number(value)
  return Number.isFinite(ms) && ms >= 0 ? ms / 1000 : undefined
}

/** A box laid out in its parent: its top and its height. */
interface Laid {
  readonly y: number
  readonly height: number
}

/**
 * A foot laid out where the page's own stands (the same width, on the bottom), unseen, unread
 * and out of reach: to measure where its parts would be in a look the page is not in.
 */
function HiddenFoot({
  page,
  onTop,
  children,
}: {
  readonly page: Span
  /** Told where it starts, from the top of the screen. */
  readonly onTop: (y: number) => void
  readonly children: ReactNode
}) {
  return (
    <View
      aria-hidden
      accessibilityElementsHidden
      importantForAccessibility="no-hide-descendants"
      {...inertProps(true)}
      pointerEvents="none"
      style={{
        position: 'absolute',
        left: page.left,
        width: page.width,
        bottom: 0,
        opacity: 0,
      }}
      onLayout={(e) => onTop(e.nativeEvent.layout.y)}
    >
      {children}
    </View>
  )
}

/**
 * ようこそ (onboarding.md "ようこそ", r6-loop.md): the one page shown before signing in, just
 * after the launch screen. A day's films fill the page and go round without end (WelcomeFilm):
 * the launch screen's logo goes up to the top as its paper is drawn away, and each dish slows as
 * its record comes on one line over it; after the last, the question on the empty table. The
 * title is at the top, the pause control at the right of the wordmark's line, and the foot holds
 * 「Google で続ける」 over Sign in with Apple, both white on either paper, and one consent under
 * both. Over the buttons there is only ever a notice; signing in stands in the middle of where
 * the buttons were. It covers the whole screen and cannot be closed. Pressing Google's button
 * brings the sample to rest where it is and goes through the OS's alert and Google's page to
 * signing in, then to the tabs; Apple's does nothing until stage 22. Still from the start (no
 * opening, no pause control) with Reduce Motion, with VoiceOver (?vo=1 here, as the browser
 * cannot tell), and when seen again (after ログアウト). At the larger text sizes, and where the
 * question would not fit between the title and the foot, nothing moves: the title and the day's
 * three moments, each a still film with its record in large type, scroll, and only the buttons
 * stay. On the iPhone Duo opened like a book, the left page is the films' and the right page is
 * ink, with the title over the way in. While the OS's alert, Google's page or a document is
 * over it, the page under it is not read out; closing a document gives focus back to its link.
 */
export function WelcomeScreen({ initial }: { readonly initial: WelcomeState }) {
  const router = useRouter()
  const screen = useScreen()
  const theme = useTheme()
  const s = useSpace()
  const readable = useReadableWidth()
  const large = useLargeText()
  const session = useSession()
  const params = useLocalSearchParams<{
    t?: string
    vo?: string
    nofilm?: string
  }>()
  const [state, setState] = useState<WelcomeState>(initial)
  const [before, setBefore] = useState<WelcomeState>('default')
  // Signing in again with another account started from this look (「アカウントを選び直す」):
  // cancelling goes back to it.
  const [retryFrom, setRetryFrom] = useState<WelcomeState | null>(null)
  // The document just closed: focus goes back to its link.
  const [returnTo, setReturnTo] = useState<LegalDoc | null>(null)
  const [account, setAccount] = useState<MockAccount>(session.account)
  const [moving, setMoving] = useState(false)
  // Once a sign-in button is pressed, the sample stays at rest.
  const [locked, setLocked] = useState(signInLooks.includes(initial))
  const [start] = useState<SampleStart>(() => {
    const at = heldTime(params.t)
    if (at !== undefined) return { kind: 'held', at }
    if (
      theme.reduceMotion ||
      params.vo === '1' ||
      initial === 'signed-out' ||
      signInLooks.includes(initial)
    )
      return { kind: 'still' }
    return { kind: 'opening' }
  })
  const opening = start.kind === 'opening' && theme.appearance === 'light'
  const [paper, setPaper] = useState<PaperOver>({
    status: opening,
    home: opening,
    consent: opening,
    appleEdge: opening ? 1 : 0,
  })
  const [footY, setFootY] = useState<number>()
  const [buttonsLaid, setButtonsLaid] = useState<Laid>()
  const [consentLaid, setConsentLaid] = useState<Laid>()
  const [probeY, setProbeY] = useState<number>()
  // Where each look with a notice would have its foot start.
  const [noticeFeet, setNoticeFeet] = useState<
    Partial<Record<keyof typeof signInNotes, number>>
  >({})
  const [probeButtons, setProbeButtons] = useState<Laid>()
  const [largeFootTop, setLargeFootTop] = useState<number>()
  const [largeTitleHeight, setLargeTitleHeight] = useState<number>()
  const [largeRecordHeight, setLargeRecordHeight] = useState<number>()
  const links = useRef<Partial<Record<LegalDoc, TextInstance | null>>>({})
  const pages = bookPages(screen)
  const noFilm = params.nofilm === '1'

  useEffect(() => {
    if (state !== 'signing-in' || !moving) return
    const timer = setTimeout(() => {
      signIn(account)
      router.replace('/')
    }, signInMs)
    return () => clearTimeout(timer)
  }, [state, moving, router, account])

  /**
   * Opens a document over the page, remembering the look to come back to.
   * @param doc - The document.
   */
  function open(doc: LegalDoc) {
    setBefore(state)
    setState(doc)
  }

  /**
   * Closes the document: the look before it, and focus back on the link that opened it.
   * @param doc - The document.
   */
  function close(doc: LegalDoc) {
    setState(before)
    setReturnTo(doc)
  }

  /**
   * Signing in was cancelled (the OS's alert or Google's page): the look it was started from
   * when it was 「アカウントを選び直す」, with its notice, its address and 「もう一度試す」;
   * otherwise the button again, with what happened.
   */
  function cancel() {
    setState(retryFrom ?? 'cancelled')
    setRetryFrom(null)
  }

  const covered = coveredLooks.includes(state)
  useEffect(() => {
    if (covered || returnTo === null) return
    links.current[returnTo]?.focus()
    setReturnTo(null)
  }, [covered, returnTo])

  const page: Span = pages
    ? pages.right
    : { left: 0, width: contentWidth(screen) }
  const column = Math.min(page.width - screenMargin * 2, readable ?? Infinity)
  // Under a document the foot stays as it was; on the way to Google it is the plain button, or
  // the look 「アカウントを選び直す」 was pressed on, which cancelling comes back to.
  const footLook: WelcomeState =
    state === 'terms' || state === 'privacy'
      ? before
      : state === 'ask' || state === 'google'
        ? (retryFrom ?? 'default')
        : state
  const dock = dockOf(footLook, account)

  // Where the foot is: measured on the foot itself (over the films, or held under the still
  // page), and on a hidden copy of the two sign-in buttons when they give way (to a notice with
  // other buttons, or to signing in), so the record and signing in keep to where they stood.
  const estimate = estimatedFoot(screen)
  const buttonsShown = dock.kind === 'button'
  const shownButtonsTop =
    footY !== undefined && buttonsLaid !== undefined
      ? footY + buttonsLaid.y
      : undefined
  const probeButtonsTop =
    probeY !== undefined && probeButtons !== undefined
      ? probeY + probeButtons.y
      : undefined
  const buttonsTop =
    (buttonsShown ? shownButtonsTop : probeButtonsTop) ?? estimate.buttonsTop
  // The record stands over the tallest notice the page can show, so it never moves when one
  // comes (nor while signing in).
  const wordsTop = noticeLooks.reduce((top, look) => {
    const y = noticeFeet[look]
    return y === undefined ? top : Math.min(top, y + s('space3'))
  }, buttonsTop)
  const appleMid =
    buttonsShown && shownButtonsTop !== undefined && buttonsLaid !== undefined
      ? shownButtonsTop + buttonsLaid.height - buttonMinHeight / 2
      : estimate.appleMid
  const consentMid =
    footY !== undefined && consentLaid !== undefined
      ? footY + s('space3') + consentLaid.y + consentLaid.height / 2
      : estimate.consentMid
  const footRight =
    page.left + page.width / 2 + Math.min(column, controlMaxWidth) / 2
  const geometry = useMemo(
    () =>
      filmGeometry(screen, {
        buttonsTop,
        wordsTop,
        right: footRight,
        appleMid,
        consentMid,
      } satisfies FootPlace),
    [screen, buttonsTop, wordsTop, footRight, appleMid, consentMid],
  )
  // Over the films, unless the text is large, or the question would not fit between the title
  // and the foot (it is never set over the title): then the still page.
  const onFilm = !large && geometry.ask.fits

  useStatusBarStyle(onFilm && paper.status ? 'auto' : 'lightContent')
  useHomeIndicatorStyle(onFilm && paper.home ? 'auto' : 'lightContent')

  const appleEdge = onFilm ? paper.appleEdge : 0
  const footOptions = {
    label: copy.welcome.google,
    apple: true,
    googleTheme: 'light',
    appleLook: appleEdge > 0 ? 'whiteOutline' : 'white',
    appleEdge,
    consent: true,
    consentLeading: large ? undefined : consentLeading,
  } as const
  const foot = signInFoot(dock, {
    ...footOptions,
    onGoogle: () => {
      setLocked(true)
      setState('ask')
    },
    onRetry: () => {
      setMoving(true)
      setState('signing-in')
    },
    onChooseAgain: () => {
      setRetryFrom(state)
      setState('ask')
    },
    onOpen: open,
    linkRef: (doc) => (node) => {
      links.current[doc] = node
    },
  })
  // The consent, measured (where the paper's edge turns it), on its own paper while the launch
  // screen's is still under it.
  const after = foot.after ? (
    <View onLayout={(e) => setConsentLaid(e.nativeEvent.layout)}>
      <OnPaper appearance={onFilm && paper.consent ? 'light' : 'dark'}>
        {foot.after}
      </OnPaper>
    </View>
  ) : undefined

  const short = !pages && screen.height <= shortScreen
  const largeTop = screen.top + largePage.top[short ? 'short' : 'tall']
  const largeRoom =
    largeFootTop !== undefined &&
    largeTitleHeight !== undefined &&
    largeRecordHeight !== undefined
      ? largeFootTop -
        largeTop -
        largeTitleHeight -
        largePage.stillGap -
        largePage.recordGap -
        largeRecordHeight -
        largePage.recordRoom
      : undefined
  const stillHeight = largePage.stillHeight[short ? 'short' : 'tall']
  const overlays = (
    <>
      {state === 'ask' ? (
        <SignInAlertStandIn
          onCancel={cancel}
          onContinue={() => setState('google')}
        />
      ) : null}
      {state === 'google' ? (
        <GooglePageStandIn
          accounts={accountsOnPhone}
          onCancel={cancel}
          onChoose={(a) => {
            setAccount(a)
            setRetryFrom(null)
            setMoving(true)
            setState('signing-in')
          }}
        />
      ) : null}
      {state === 'terms' || state === 'privacy' ? (
        <LegalSheet doc={state} onClose={() => close(state)} />
      ) : null}
    </>
  )
  // Measured, hidden: where the two sign-in buttons would stand when they are not shown, and
  // where the foot would start in each look with a notice.
  const footProbes = large ? null : (
    <>
      {buttonsShown ? null : (
        <HiddenFoot page={page} onTop={setProbeY}>
          <HeldFoot
            column={column}
            {...signInFoot({ kind: 'button' }, footOptions)}
            onButtonsLayout={setProbeButtons}
          />
        </HiddenFoot>
      )}
      {noticeLooks.map((look) => (
        <HiddenFoot
          key={look}
          page={page}
          onTop={(y) =>
            setNoticeFeet((feet) =>
              feet[look] === y ? feet : { ...feet, [look]: y },
            )
          }
        >
          <HeldFoot
            column={column}
            {...signInFoot(dockOf(look, account), footOptions)}
          />
        </HiddenFoot>
      ))}
    </>
  )

  if (!onFilm) {
    // At the larger text sizes, signing in is read with the rest (at the end of the scroll),
    // not held at the foot as the buttons are.
    const still =
      large && dock.kind === 'signingIn'
        ? { near: foot.buttons, buttons: undefined, after: undefined }
        : { near: foot.near, buttons: foot.buttons, after }
    return (
      <View style={{ flex: 1, backgroundColor: ink }}>
        <Behind covered={covered}>
          {pages ? (
            <View
              style={{
                position: 'absolute',
                top: 0,
                left: pages.left.left,
                width: pages.left.width,
              }}
            >
              <FilmStill
                moment={0}
                width={pages.left.width}
                height={screen.height}
                noFilm={noFilm}
              />
            </View>
          ) : null}
          {footProbes}
          <View
            style={{
              position: 'absolute',
              top: 0,
              bottom: 0,
              left: page.left,
              width: page.width,
            }}
          >
            <OnPaper appearance="dark">
              <FootedPage
                column={column}
                top={largeTop}
                onFootLayout={(y) => {
                  setLargeFootTop(y)
                  if (!large) setFootY(y)
                }}
                onButtonsLayout={large ? undefined : setButtonsLaid}
                {...still}
              >
                <View>
                  <View
                    onLayout={(e) =>
                      setLargeTitleHeight(e.nativeEvent.layout.height)
                    }
                  >
                    <WelcomeTitle
                      symbol={largePage.title.symbol}
                      wordmark={largePage.title.wordmark}
                    />
                  </View>
                  <View style={{ marginTop: largePage.stillGap }}>
                    <SampleDayLarge
                      recordGap={largePage.recordGap}
                      dishGap={largePage.dishGap}
                      onFirstRecordLayout={setLargeRecordHeight}
                      still={(i) =>
                        pages && i === 0 ? null : (
                          <View
                            style={{ marginLeft: -(page.width - column) / 2 }}
                          >
                            <FilmStill
                              moment={i}
                              width={page.width}
                              height={
                                i === 0
                                  ? largeStillHeight(stillHeight, largeRoom)
                                  : stillHeight
                              }
                              fade
                              noFilm={noFilm}
                            />
                          </View>
                        )
                      }
                    />
                  </View>
                </View>
              </FootedPage>
            </OnPaper>
          </View>
        </Behind>
        {overlays}
      </View>
    )
  }

  // Signing in stands in the middle of where the two buttons stood, so the eye stays there.
  const signingInBox =
    dock.kind === 'signingIn' &&
    probeButtonsTop !== undefined &&
    probeButtons !== undefined
      ? { top: probeButtonsTop, height: probeButtons.height }
      : undefined
  return (
    <View style={{ flex: 1, backgroundColor: ink }}>
      <Behind covered={covered}>
        <WelcomeFilm
          start={start}
          locked={locked}
          geometry={geometry}
          light={theme.appearance === 'light'}
          noFilm={noFilm}
          onPaper={setPaper}
        />
        {footProbes}
        {signingInBox ? (
          <View
            style={{
              position: 'absolute',
              left: page.left,
              width: page.width,
              top: signingInBox.top,
              height: signingInBox.height,
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <OnPaper appearance="dark">
              <View style={{ width: Math.min(column, controlMaxWidth) }}>
                {foot.buttons}
              </View>
            </OnPaper>
          </View>
        ) : (
          <View
            style={{
              position: 'absolute',
              left: page.left,
              width: page.width,
              bottom: 0,
            }}
            onLayout={(e) => setFootY(e.nativeEvent.layout.y)}
          >
            <OnPaper appearance="dark">
              <HeldFoot
                column={column}
                near={foot.near}
                buttons={foot.buttons}
                after={after}
                onButtonsLayout={setButtonsLaid}
              />
            </OnPaper>
          </View>
        )}
      </Behind>
      {overlays}
    </View>
  )
}
