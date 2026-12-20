import { copy } from '@honome/copy'
import type { ReactNode } from 'react'
import { View } from 'react-native'
import { breakableEmail } from '../../components/email'
import { SymbolMark, Tagline, Wordmark } from '../../components/Logo'
import { Text } from '../../components/Text'
import { clockTime, noteDay, sampleDay } from '../../mock/welcome'
import { useSpace } from '../../theme/theme'

/** The gaps in the still title: under the symbol, and under the wordmark (r6-loop.md). */
const titleGaps = { symbol: 9, tagline: 12 } as const

/**
 * The title of ようこそ, still (at the larger text sizes, where the sample does not move): the
 * symbol 皿と箸, the wordmark under it and the tagline about half the wordmark's height under that
 * (docs/design/logo "添える言葉"), read out once as the page's heading. Moving, WelcomeFilm draws
 * it, up from the launch screen's lockup.
 */
export function WelcomeTitle({
  symbol,
  wordmark,
}: {
  /** Side of the symbol. */
  readonly symbol: number
  /** Height of the wordmark. */
  readonly wordmark: number
}) {
  return (
    <View
      accessible
      accessibilityRole="header"
      accessibilityLabel={copy.welcome.title}
    >
      {/* Read once, as the heading: what it is drawn with is not read again. */}
      <View
        aria-hidden
        accessibilityElementsHidden
        importantForAccessibility="no-hide-descendants"
        style={{ alignItems: 'center' }}
      >
        <SymbolMark size={symbol} />
        <View style={{ marginTop: titleGaps.symbol }}>
          <Wordmark height={wordmark} />
        </View>
        <View style={{ marginTop: titleGaps.tagline }}>
          <Tagline spacing={5} maxScale={2} />
        </View>
      </View>
    </View>
  )
}

/**
 * One moment's record in large type, under its still (the larger text sizes): the day, the time
 * and where, then what, never broken inside the day or the time. Not read by itself: the day is read as one
 * (SampleDayLarge).
 */
export function SampleRecordLarge({
  moment: index,
}: {
  readonly moment: number
}) {
  const s = useSpace()
  const moment = sampleDay[index]
  if (!moment) return null
  const words = copy.welcome.sample[moment.words]
  return (
    <View style={{ gap: s('space1') }}>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', columnGap: 10 }}>
        <Text
          variant="subhead"
          color="inkSecondary"
          maxScale={2}
          style={{ fontVariant: ['tabular-nums'] }}
        >
          {noteDay(moment.month, moment.day)}
        </Text>
        <Text
          variant="subhead"
          color="inkSecondary"
          maxScale={2}
          style={{ fontVariant: ['tabular-nums'] }}
        >
          {clockTime(moment.hour, moment.minute)}
        </Text>
        <Text variant="subhead" color="inkSecondary" maxScale={2}>
          {words.place}
        </Text>
      </View>
      <Text variant="title" maxScale={2}>
        {words.name}
      </Text>
    </View>
  )
}

/**
 * The sample day, still, at the larger text sizes: the three moments one under another, each
 * its still and its record in large type, so the drink and the café reach this page too. Read
 * out as one element, the sample's short sentence, so one swipe passes it.
 */
export function SampleDayLarge({
  still,
  recordGap,
  dishGap,
  onFirstRecordLayout,
}: {
  /** Moment i's still, or null where it is not on this page (a book's left page has the first). */
  readonly still: (i: number) => ReactNode
  /** Between a still and its record, and between one moment and the next. */
  readonly recordGap: number
  readonly dishGap: number
  /** Told the first record's height, once laid out. */
  readonly onFirstRecordLayout?: (height: number) => void
}) {
  return (
    <View
      accessible
      accessibilityRole="image"
      accessibilityLabel={copy.welcome.sampleSpoken}
      style={{ gap: dishGap }}
    >
      {sampleDay.map((moment, i) => {
        const picture = still(i)
        return (
          <View key={moment.words}>
            {picture}
            <View
              style={{ marginTop: picture ? recordGap : 0 }}
              onLayout={
                i === 0
                  ? (e) => onFirstRecordLayout?.(e.nativeEvent.layout.height)
                  : undefined
              }
            >
              <SampleRecordLarge moment={i} />
            </View>
          </View>
        )
      })}
    </View>
  )
}

/**
 * What just happened to signing in, set over the buttons that go on from it; with the address
 * being signed in, when the step that stopped was HONOME's own (so a wrong one is seen before
 * trying again).
 */
export function SignInNote({
  text,
  email,
}: {
  readonly text: string
  readonly email?: string
}) {
  const s = useSpace()
  return (
    <View accessibilityLiveRegion="polite" style={{ gap: s('space1') }}>
      <Text variant="subhead">{text}</Text>
      {email ? (
        <Text
          variant="footnote"
          color="inkSecondary"
          accessibilityLabel={email}
          style={{ overflowWrap: 'anywhere' } as object}
        >
          {breakableEmail(email)}
        </Text>
      ) : null}
    </View>
  )
}
