import { copy } from '@honome/copy'
import { feelingStamp, textStyles, withAlpha } from '@honome/design'
import { type Feeling, feelingLabel, feelingOrder } from '@honome/domain'
import { Pressable, View } from 'react-native'
import { tokenScale } from '../theme/textSize'
import { useSpace, useTheme } from '../theme/theme'
import { Text } from './Text'
import { TextButton } from './TextButton'

/** Height of the line over the stamps, which takes 好みを外す (HIG: 44pt). */
export const feelingHead = 44

/** How far the ink of the frames is thinned on the paper, the outer and the inner. */
const outerInk = 0.62
const innerInk = 0.45

/** Words larger than this stand in seals set closer together. */
const largeWord = 1.2
const tightGap = 4

/**
 * Height of a stamp: 44pt at the default text size, growing with its word.
 * @param scale - The multiplier of its word.
 * @returns Points.
 */
export function stampHeight(scale: number): number {
  return Math.round(28 + 16 * scale)
}

/** One of the four words, a square seal filled with ink once chosen. */
function FeelingStamp({
  feeling,
  chosen,
  onPress,
}: {
  readonly feeling: Feeling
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
        flexBasis: 'auto',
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
          {feelingLabel[feeling]}
        </Text>
      </View>
    </Pressable>
  )
}

/**
 * 好み: the question while none is chosen, or its name and 好みを外す, in shu as it takes away what
 * was recorded, and the four words as square seals over the whole width. The one part for the card
 * and for under the photos, so both are pressed alike.
 */
export function FeelingStamps({
  feeling,
  question,
  onChoose,
  declined = false,
  onDecline,
}: {
  readonly feeling: Feeling | undefined
  /** Asked over the words, in place of their name and 好みを外す. */
  readonly question?: { readonly about?: string; readonly ask: string }
  /** Given nothing by 好みを外す. */
  readonly onChoose: (feeling: Feeling | undefined) => void
  /** 付けない was chosen before: it is checked, and pressing it again takes it back. */
  readonly declined?: boolean
  /** 付けない, at the end of the question: this dish is to have none. */
  readonly onDecline: () => void
}) {
  const s = useSpace()
  const { textSize } = useTheme()
  // Larger words take their room from between the seals.
  const large = tokenScale(textStyles.nameSmall, textSize) > largeWord
  return (
    <View>
      <View
        style={{
          minHeight: feelingHead,
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: s('space4'),
        }}
      >
        {question ? (
          // A long name gives way, so that the question is always read to its end. In larger words
          // next to nothing would be left of it, and the photo asked about stands right above.
          <View style={{ flex: 1, minWidth: 0, flexDirection: 'row' }}>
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
          </View>
        ) : (
          <Text variant="footnote" color="inkSecondary">
            {copy.dish.feeling}
          </Text>
        )}
        {feeling && !question ? (
          <TextButton
            label={copy.dish.feelingClear}
            color="shu"
            onPress={() => onChoose(undefined)}
          />
        ) : null}
        {question ? (
          <TextButton
            label={copy.dish.feelingDecline}
            color={declined ? 'ink' : 'inkSecondary'}
            icon={declined ? 'check' : undefined}
            onPress={onDecline}
          />
        ) : null}
      </View>
      <View
        style={{
          flexDirection: 'row',
          gap: large ? tightGap : feelingStamp.gap,
        }}
      >
        {feelingOrder.map((f) => (
          <FeelingStamp
            key={f}
            feeling={f}
            chosen={f === feeling}
            onPress={() => onChoose(f)}
          />
        ))}
      </View>
    </View>
  )
}
