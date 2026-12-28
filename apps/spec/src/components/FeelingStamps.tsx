import { copy } from '@honome/copy'
import { feelingStamp, textStyles, withAlpha } from '@honome/design'
import { type Feeling, feelingLabel, feelingOrder } from '@honome/domain'
import { useRef } from 'react'
import { Pressable, View } from 'react-native'
import type { Dish } from '../mock/records'
import { tokenScale } from '../theme/textSize'
import { useTheme } from '../theme/theme'
import { Text } from './Text'

/** Height of the line over the stamps. */
const feelingHead = 44

/** How far the ink of the frames is thinned on the paper, the outer and the inner. */
const outerInk = 0.62
const innerInk = 0.45

/** Words larger than this stand in seals set closer together. */
const largeWord = 1.2
const tightGap = 4

/** Between the two rows of seals. */
const rowGap = 8

/** Seals of the first row: 大好き, 好き and ふつう. */
const firstRow = 3

/** A press this soon after another is of a double tap. */
const doublePressMs = 500

/** What a dish is given: one of the four, 付けない, or neither. */
export type FeelingAnswer = Pick<Dish, 'feeling' | 'declined'>
const unanswered: FeelingAnswer = { feeling: undefined, declined: undefined }

/**
 * Height of a stamp: 44pt at the default text size, growing with its word.
 * @param scale - The multiplier of its word.
 * @returns Points.
 */
function stampHeight(scale: number): number {
  return Math.round(28 + 16 * scale)
}

/**
 * Height of the whole part: the line over the seals and their two rows.
 * @param scale - The multiplier of their words.
 * @returns Points.
 */
export function stampsHeight(scale: number): number {
  return feelingHead + stampHeight(scale) * 2 + rowGap
}

/** One of the words, a square seal filled with ink once chosen. */
function FeelingStamp({
  label,
  chosen,
  onPress,
}: {
  readonly label: string
  readonly chosen: boolean
  readonly onPress: () => void
}) {
  const { colors, textSize } = useTheme()
  const { innerInset, innerStroke, outerStroke, radius } = feelingStamp
  return (
    <Pressable
      onPress={onPress}
      style={({ pressed }) => ({
        flexGrow: 1,
        flexShrink: 1,
        // As wide as the others of its row, whatever its word.
        flexBasis: 0,
        height: stampHeight(tokenScale(textStyles.nameSmall, textSize)),
        padding: innerInset - outerStroke,
        borderWidth: outerStroke,
        borderRadius: radius,
        borderColor: chosen ? colors.ink : withAlpha(colors.ink, outerInk),
        backgroundColor: chosen ? colors.ink : 'transparent',
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <View
        style={{
          flex: 1,
          alignItems: 'center',
          justifyContent: 'center',
          borderWidth: innerStroke,
          borderRadius: radius - 1.5,
          borderColor: chosen ? colors.paper : withAlpha(colors.ink, innerInk),
        }}
      >
        <Text
          variant="nameSmall"
          color={chosen ? 'paper' : 'ink'}
          numberOfLines={1}
        >
          {label}
        </Text>
      </View>
    </Pressable>
  )
}

/**
 * 好み: the question while none is chosen, or its name, and the five answers as square seals in two
 * rows, 付けない last. Whichever is chosen is filled with ink; pressed again, it is chosen no
 * longer (作り手の判断、2026-12-29). The one part for the card and for under the photos, so both are
 * pressed alike.
 */
export function FeelingStamps({
  feeling,
  declined = false,
  question,
  onChoose,
}: {
  readonly feeling: Feeling | undefined
  /** 付けない was chosen: this dish is to have none. */
  readonly declined?: boolean
  /** Asked over the words, in place of their name. */
  readonly question?: { readonly about?: string; readonly ask: string }
  readonly onChoose: (answer: FeelingAnswer) => void
}) {
  const { textSize } = useTheme()
  const chosenAt = useRef(0)
  // Larger words take their room from between the seals.
  const large = tokenScale(textStyles.nameSmall, textSize) > largeWord
  const gap = large ? tightGap : feelingStamp.gap
  function press(answer: FeelingAnswer, chosen: boolean): void {
    // The second press of a double tap does not take away what the first one chose.
    if (chosen && Date.now() - chosenAt.current < doublePressMs) return
    chosenAt.current = Date.now()
    onChoose(chosen ? unanswered : answer)
  }
  const stamp = (f: Feeling) => (
    <FeelingStamp
      key={f}
      label={feelingLabel[f]}
      chosen={f === feeling}
      onPress={() => press({ feeling: f, declined: undefined }, f === feeling)}
    />
  )
  return (
    <View>
      <View
        style={{
          minHeight: feelingHead,
          flexDirection: 'row',
          alignItems: 'center',
        }}
      >
        {question ? (
          // A long name gives way, so that the question is always read to its end. In larger words
          // next to nothing would be left of it, and the photo asked about stands right above.
          <>
            {question.about && !large ? (
              <Text
                variant="subhead"
                numberOfLines={1}
                style={{ flexShrink: 1, minWidth: 0 }}
              >
                {question.about}
              </Text>
            ) : null}
            <Text variant="subhead" numberOfLines={1} style={{ flexShrink: 0 }}>
              {large ? copy.dish.feelingAsk : question.ask}
            </Text>
          </>
        ) : (
          <Text variant="footnote" color="inkSecondary">
            {copy.dish.feeling}
          </Text>
        )}
      </View>
      <View style={{ gap: rowGap }}>
        <View style={{ flexDirection: 'row', gap }}>
          {feelingOrder.slice(0, firstRow).map(stamp)}
        </View>
        <View style={{ flexDirection: 'row', gap }}>
          {feelingOrder.slice(firstRow).map(stamp)}
          <FeelingStamp
            label={copy.dish.feelingDecline}
            chosen={declined}
            onPress={() =>
              press({ feeling: undefined, declined: true }, declined)
            }
          />
        </View>
      </View>
    </View>
  )
}
