import { bottomEdgeMin, screenMargin } from '@honome/design'
import type { useRouter } from 'expo-router'
import type { ReactNode } from 'react'
import { Animated, ScrollView, View } from 'react-native'
import { buttonMinHeight } from '../../components/Buttons'
import { FootedPage } from '../../components/FootedPage'
import { Lockup, lockupHeight } from '../../components/Logo'
import { useReadableWidth } from '../../components/measure'
import {
  BandButtons,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { PaperGrain } from '../../components/PaperGrain'
import { RoundButton } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { useRoomUnderToast } from '../../components/Toast'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { useSpace, useTheme } from '../../theme/theme'

/**
 * Over and under the logo of a cover: it stands in the middle of a row as tall as the row at the
 * top of a tab's first page, as the wordmark does there, so the title starts where a tab's large
 * title does (patterns.md "上の段").
 */
const logoInset = (navRowHeight - lockupHeight) / 2

/**
 * The heading and the words of a cover, under the logo: the symbol and the wordmark HONOME, set
 * across (the horizontal lockup, at the size of the tabs' wordmark), so a page that stops
 * everything still says whose it is (作り手の指摘、2026-12-21).
 */
export function CoverMessage({
  title,
  body,
  children,
}: {
  readonly title: string
  readonly body: string
  /** What goes on from the words (a line on what to do, an address). */
  readonly children?: ReactNode
}) {
  const s = useSpace()
  return (
    <View style={{ gap: s('space4') }}>
      <View style={{ marginBottom: logoInset }}>
        <Lockup />
      </View>
      <Text variant="title">{title}</Text>
      <Text variant="body">{body}</Text>
      {children}
    </View>
  )
}

/** Returns to the page under the cover, or to 日々 when opened by its own URL. */
export function closeCover(router: ReturnType<typeof useRouter>): void {
  if (router.canGoBack()) router.back()
  else router.replace('/')
}

/**
 * A page that covers the whole screen (ログインが切
 * れました, the update screen): the message scrolls, the buttons are held at the bottom, and
 * the words that go with them stay by them at the usual text sizes (FootedPage). On the iPhone
 * Duo opened like a book, the message is the left page and the answer the right one (layouts.md
 * "全面を覆う画面": what is shown on the left, what is answered on the right), the buttons at
 * the bottom of the right page and the message set low on the left, so its words end level with
 * the words over the buttons.
 */
export function CoverPage({
  message,
  details,
  near,
  buttons,
  after,
  toastBottom,
  onClose,
}: {
  readonly message: ReactNode
  /** What goes with the answer but is read before it, at the top of the answer's page. */
  readonly details?: ReactNode
  readonly near?: ReactNode
  readonly buttons?: ReactNode
  readonly after?: ReactNode
  /**
   * Where a toast at the top ends, while one is up: the words of the page it stands over (the
   * answer's page, on a book) move down under it.
   */
  readonly toastBottom?: number
  readonly onClose?: () => void
}) {
  const screen = useScreen()
  const { colors } = useTheme()
  const s = useSpace()
  const readable = useReadableWidth()
  const pages = bookPages(screen)
  const top = screen.top + logoInset
  const roomHeight = useRoomUnderToast(toastBottom, top)
  const room = <Animated.View style={{ height: roomHeight }} />
  const button = onClose ? <RoundButton icon="close" onPress={onClose} /> : null
  const controls = button ? (
    screen.band ? (
      <BandButtons>{button}</BandButtons>
    ) : (
      <TopButtons right={button} />
    )
  ) : null
  const ground = {
    flex: 1,
    backgroundColor: onClose ? colors.paper : undefined,
  }
  if (pages) {
    // The message ends where the answer's words do, just over the buttons, so the two pages
    // read across at one height while the buttons stay under the right thumb.
    const leftBottom =
      Math.max(screen.bottom, bottomEdgeMin) +
      s('space1') +
      (buttons ? buttonMinHeight + s('space3') : 0)
    return (
      <View style={ground}>
        {onClose ? <PaperGrain /> : null}
        <View
          style={{
            position: 'absolute',
            top: 0,
            bottom: 0,
            left: pages.left.left,
            width: pages.left.width,
          }}
        >
          <ScrollView
            style={{ flex: 1 }}
            contentContainerStyle={{
              flexGrow: 1,
              justifyContent: 'flex-end',
              paddingTop: screen.top + s('space8'),
              paddingBottom: leftBottom,
              paddingHorizontal: screenMargin + s('space4'),
            }}
            showsVerticalScrollIndicator={false}
          >
            {message}
          </ScrollView>
        </View>
        <View
          style={{
            position: 'absolute',
            top: 0,
            bottom: 0,
            left: pages.right.left,
            width: pages.right.width,
            paddingHorizontal: screenMargin,
          }}
        >
          <FootedPage
            column={pages.right.width - screenMargin * 2}
            top={top}
            near={near}
            buttons={buttons}
            after={after}
          >
            <View>
              {room}
              {details}
            </View>
          </FootedPage>
        </View>
        {controls}
      </View>
    )
  }
  const width = contentWidth(screen)
  return (
    <View style={ground}>
      {onClose ? <PaperGrain /> : null}
      <View
        style={{
          position: 'absolute',
          top: 0,
          bottom: 0,
          left: 0,
          width,
          paddingHorizontal: screenMargin,
        }}
      >
        <FootedPage
          column={Math.min(width - screenMargin * 2, readable ?? Infinity)}
          top={top}
          near={near}
          buttons={buttons}
          after={after}
        >
          <View>
            {room}
            {message}
          </View>
          {details}
        </FootedPage>
      </View>
      {controls}
    </View>
  )
}
