import { bottomEdgeMin, footNoteGap, textStyles } from '@honome/design'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import {
  Animated,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewStyle,
} from 'react-native'
import { useScreen } from '../frame/screen'
import { tokenScale } from '../theme/textSize'
import { useSpace, useTheme } from '../theme/theme'
import { controlMaxWidth } from './Buttons'
import { Rule } from './Rule'

/** From this text size on (the accessibility sizes), only what is pressed stays at the foot. */
const largeTextScale = 1.5

/**
 * The most of the page the held buttons may take. Past it (two buttons of two lines each at the
 * largest sizes on the SE), they would leave the page too little room to read, so they go to the
 * end of the page and scroll with it.
 */
const maxFootShare = 0.3

/**
 * At the accessibility sizes, as a page opens running on under its foot, the scroll bar shows for
 * a moment and goes, so it is seen that the page goes on: how long it stays and how long it takes
 * to go, in ms.
 */
const flash = { hold: 1500, fade: 350 } as const

/** The scroll bar shown then: its width, its inset from the edge, its least length, its ink. */
const bar = { width: 3, inset: 3, least: 28, opacity: 0.32 } as const

/** A notice brought into sight is set this far under the status bar. */
const noticeInset = 16

/**
 * Whether the text is at the accessibility sizes, where a page keeps only its buttons at the
 * foot and lets everything read scroll.
 * @returns True at the accessibility sizes.
 */
export function useLargeText(): boolean {
  const { textSize } = useTheme()
  return tokenScale(textStyles.body, textSize) >= largeTextScale
}

/** Props of FootedPage. */
export interface FootedPageProps {
  /** What the page says, scrolling. */
  readonly children: ReactNode
  /** Read first over the buttons: what they are for (why signing in). */
  readonly lead?: ReactNode
  /** Read just over the buttons: what just happened, the account the buttons are for. */
  readonly near?: ReactNode
  /** What is pressed, held at the bottom of the page. */
  readonly buttons?: ReactNode
  /** Read under the buttons: the consent, a line on the other way. */
  readonly after?: ReactNode
  /** Width of the column of words. */
  readonly column: number
  /** Room at the top of the scrolling part. */
  readonly top: number
  /** Where the scrolling part's column sits. */
  readonly align?: ViewStyle['alignItems']
  /** Told where the held foot starts, from the page's top, once laid out. */
  readonly onFootLayout?: (top: number) => void
  /** Told where the held buttons are, from the held foot's top, once laid out. */
  readonly onButtonsLayout?: (layout: {
    readonly y: number
    readonly height: number
  }) => void
}

/**
 * A page whose buttons are held at its bottom while what it says scrolls over them (ようこそ,
 * ログインが切れました, the update screen). At the usual text sizes the words that go with the
 * buttons stay with them at the foot (what they are for and what just happened over them, the
 * consent under them). At the accessibility sizes only the buttons stay, and those words go to
 * the end of the scrolling part, just over the buttons (what they are for first, what happened
 * last, nearest them), so the foot never takes the page. When something just happened, the
 * page is scrolled until the start of what is said about it is in sight (not to the end, which
 * would hide the head of a long notice). As the page opens, the scroll bar shows for a moment, so
 * it is seen that the page goes on (what is seen first may look whole, as ようこそ's first dish
 * and its record do). When even the buttons alone would take too much of the page, they go to
 * the end too, and the whole page scrolls. When the page runs under the foot, a hairline marks
 * where it goes on.
 */
export function FootedPage({
  children,
  lead,
  near,
  buttons,
  after,
  column,
  top,
  align = 'center',
  onFootLayout,
  onButtonsLayout,
}: FootedPageProps) {
  const screen = useScreen()
  const s = useSpace()
  const { colors, reduceMotion } = useTheme()
  const large = useLargeText()
  const scroll = useRef<ScrollViewInstance>(null)
  const [page, setPage] = useState(0)
  const [viewport, setViewport] = useState(0)
  const [content, setContent] = useState(0)
  const [buttonsHeight, setButtonsHeight] = useState(0)
  const [wordsY, setWordsY] = useState<number>()
  const [nearY, setNearY] = useState<number>()
  const runsOn = content > viewport + 1
  const wordsInScroll = large
  const buttonsInScroll =
    large && page > 0 && buttonsHeight > page * maxFootShare
  const measured = buttons ? (
    <View
      style={{ alignSelf: 'stretch' }}
      onLayout={(e) => setButtonsHeight(e.nativeEvent.layout.height)}
    >
      {buttons}
    </View>
  ) : null
  const footHeld = buttonsInScroll
    ? false
    : Boolean(buttons || (!wordsInScroll && (lead || near || after)))

  // What just happened, set at the end: the page is scrolled to the start of it, once for each
  // place it comes to (the user's own scrolling is left alone after that).
  const nearTop =
    wordsInScroll && near && wordsY !== undefined && nearY !== undefined
      ? top + wordsY + nearY
      : undefined
  const shownAt = useRef<number | undefined>(undefined)
  useEffect(() => {
    if (nearTop === undefined) {
      shownAt.current = undefined
      return
    }
    if (shownAt.current === nearTop) return
    shownAt.current = nearTop
    scroll.current?.scrollTo({
      y: Math.max(0, nearTop - screen.top - noticeInset),
      animated: false,
    })
  }, [nearTop, screen.top])

  // The scroll bar, shown for a moment as the page opens at the accessibility sizes.
  const scrolled = useRef(new Animated.Value(0)).current
  const barOpacity = useRef(new Animated.Value(0)).current
  const flashed = useRef(false)
  const barTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  useEffect(() => {
    if (!large || !runsOn || flashed.current) return
    flashed.current = true
    barOpacity.setValue(bar.opacity)
    barTimer.current = setTimeout(() => {
      if (reduceMotion) barOpacity.setValue(0)
      else
        Animated.timing(barOpacity, {
          toValue: 0,
          duration: flash.fade,
          useNativeDriver: false,
        }).start()
    }, flash.hold)
  }, [large, runsOn, reduceMotion, barOpacity])
  useEffect(() => () => clearTimeout(barTimer.current), [])
  const track = Math.max(0, viewport - screen.top - 2 * bar.inset)
  const thumb = Math.min(
    track,
    Math.max(bar.least, (track * viewport) / Math.max(content, 1)),
  )
  const barAt = scrolled.interpolate({
    inputRange: [0, Math.max(1, content - viewport)],
    outputRange: [0, Math.max(0, track - thumb)],
    extrapolate: 'clamp',
  })

  return (
    <View
      style={{ flex: 1 }}
      onLayout={(e) => setPage(e.nativeEvent.layout.height)}
    >
      <ScrollView
        ref={scroll}
        style={{ flex: 1 }}
        contentContainerStyle={{
          paddingTop: top,
          paddingBottom: buttonsInScroll
            ? Math.max(screen.bottom, bottomEdgeMin) + s('space1')
            : s('space3'),
          alignItems: align,
        }}
        onLayout={(e) => setViewport(e.nativeEvent.layout.height)}
        onContentSizeChange={(_, h) => setContent(h)}
        onScroll={Animated.event(
          [{ nativeEvent: { contentOffset: { y: scrolled } } }],
          { useNativeDriver: false },
        )}
        scrollEventThrottle={16}
        showsVerticalScrollIndicator={false}
      >
        <View style={{ width: column, gap: s('space4') }}>
          {children}
          {wordsInScroll && (lead || near || after || buttonsInScroll) ? (
            <View
              style={{ gap: s('space3'), marginTop: s('space2') }}
              onLayout={(e) => setWordsY(e.nativeEvent.layout.y)}
            >
              {lead}
              {after}
              {near ? (
                <View onLayout={(e) => setNearY(e.nativeEvent.layout.y)}>
                  {near}
                </View>
              ) : null}
              {buttonsInScroll ? measured : null}
            </View>
          ) : null}
        </View>
      </ScrollView>
      {large ? (
        <Animated.View
          aria-hidden
          pointerEvents="none"
          style={{
            position: 'absolute',
            top: screen.top + bar.inset,
            right: bar.inset,
            width: bar.width,
            height: thumb,
            borderRadius: bar.width,
            backgroundColor: colors.ink,
            opacity: barOpacity,
            transform: [{ translateY: barAt }],
          }}
        />
      ) : null}
      {runsOn && footHeld ? <Rule /> : null}
      {footHeld ? (
        <View onLayout={(e) => onFootLayout?.(e.nativeEvent.layout.y)}>
          <HeldFoot
            column={column}
            lead={wordsInScroll ? undefined : lead}
            near={wordsInScroll ? undefined : near}
            buttons={buttons}
            after={wordsInScroll ? undefined : after}
            onButtonsLayout={(layout) => {
              setButtonsHeight(layout.height)
              onButtonsLayout?.(layout)
            }}
          />
        </View>
      ) : null}
    </View>
  )
}

/**
 * The foot held at the bottom of a page (FootedPage, and ようこそ over its film): what the buttons
 * are for and what just happened over them, the buttons, and what is read under them, in one
 * column no wider than a button grows, above the home indicator. What is read under the buttons
 * stands a little further from them than they stand from each other (footNoteGap), so it reads
 * as a note on all of them.
 */
export function HeldFoot({
  column,
  lead,
  near,
  buttons,
  after,
  onButtonsLayout,
}: {
  readonly column: number
  readonly lead?: ReactNode
  readonly near?: ReactNode
  readonly buttons?: ReactNode
  readonly after?: ReactNode
  /** Where the buttons are, from the foot's top, once laid out. */
  readonly onButtonsLayout?: (layout: {
    readonly y: number
    readonly height: number
  }) => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const top = s('space3')
  const gap = s('space3')
  return (
    <View
      style={{
        paddingTop: top,
        paddingBottom: Math.max(screen.bottom, bottomEdgeMin) + s('space1'),
        alignItems: 'center',
      }}
    >
      <View
        style={{
          width: column,
          maxWidth: controlMaxWidth,
          gap,
        }}
      >
        {lead}
        {near}
        {buttons ? (
          <View
            style={{
              alignSelf: 'stretch',
              marginBottom: after ? s(footNoteGap) - gap : 0,
            }}
            onLayout={(e) =>
              onButtonsLayout?.({
                y: top + e.nativeEvent.layout.y,
                height: e.nativeEvent.layout.height,
              })
            }
          >
            {buttons}
          </View>
        ) : null}
        {after}
      </View>
    </View>
  )
}
