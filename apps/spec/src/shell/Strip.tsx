import { copy } from '@honome/copy'
import { capsuleInset, emWidth, stripTextCap, textStyles } from '@honome/design'
import type { ReactNode } from 'react'
import { Pressable, View } from 'react-native'
import { Glass } from '../components/Glass'
import { Icon } from '../components/Icon'
import { Spinner } from '../components/Spinner'
import { Text } from '../components/Text'
import { type TextSize, tokenScale } from '../theme/textSize'
import { useTheme } from '../theme/theme'

/** How much shorter the gold ＋ is than the strip it sits in: it keeps 6pt to the strip's edge. */
export const addInset = 12

/** Least size of the place that takes a press on the ＋ (HIG: 44pt). */
const minTarget = 44

/** Gap between the words and the ＋. */
export const wordsGap = 10

/**
 * Leading of the strip's words. Where they take two lines (a narrow strip, larger text), the
 * running-text leading of the token would not fit the 47pt the OS gives the strip on the Duo.
 */
const stripLeading = 1.3

/**
 * The gold ＋, where every record starts (recording.md). Its size follows the strip's height
 * (54pt above the tab bar, 47pt on the iPhone Duo), and the place that takes a press grows past
 * it to 44pt.
 * @returns The button.
 */
export function AddButton({
  size,
  onPress,
}: {
  readonly size: number
  readonly onPress?: () => void
}) {
  const { colors } = useTheme()
  const slop = Math.max(0, Math.ceil((minTarget - size) / 2))
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={copy.strip.add}
      accessibilityHint={copy.strip.addHint}
      hitSlop={slop}
      style={({ pressed }) => ({
        width: size,
        height: size,
        borderRadius: size / 2,
        backgroundColor: colors.gold,
        alignItems: 'center',
        justifyContent: 'center',
        transform: [{ scale: pressed ? 0.94 : 1 }],
        boxShadow:
          '0 6px 16px rgba(22, 19, 15, 0.22), inset 0 0 0 0.75px rgba(255,255,255,0.3)',
      })}
    >
      <Icon name="plus" size={Math.round(size * 0.52)} color="onGold" />
    </Pressable>
  )
}

/**
 * How far the words of a notice may grow: as the strip's others, but of two sentences no further
 * than each fits its line, so that the end of the second is not cut.
 * @param text - The words.
 * @param room - Width of a line.
 * @param textSize - The text size.
 * @returns The largest scale.
 */
function noticeScale(text: string, room: number, textSize: TextSize): number {
  const sentences = text.split(/(?<=。)/)
  const token = textStyles.footnote
  const scale = tokenScale(token, textSize, stripTextCap)
  if (sentences.length < 2 || scale <= 1) return stripTextCap
  // Half an em to spare: the letters come out a little wider than their count.
  const widest = Math.max(
    ...sentences.map((one) => (emWidth(one) + 0.5) * token.size),
  )
  return Math.max(1, Math.min(scale, room / widest))
}

/** What the strip says for a beat, in place of its words (「… でログインしました。」). */
export interface StripNotice {
  readonly text: string
  /** Read out in place of the text, when the text is shortened. */
  readonly label: string
}

/**
 * いまの食事の帯: the meal (`children`, StripMeal) and the gold ＋; before the first record, the
 * words that point to the ＋, or that the account's records are on their way. The words to the ＋
 * fill the strip and break onto a second line where it is narrow (SE, the Duo's outer screen) or
 * the text is large. VoiceOver skips them and reads the ＋ with its hint, which says the same.
 * For a beat after something happened (signing in), the strip says so in ink in
 * place of its words, and VoiceOver reads it out without taking the focus (navigation.md
 * "いまの食事の帯").
 */
export function Strip({
  height,
  width,
  notice,
  restoring = false,
  onAdd,
  children,
}: {
  readonly height: number
  readonly width: number
  readonly notice?: StripNotice
  /** The account's records are on their way: says so in place of the words to the ＋. */
  readonly restoring?: boolean
  readonly onAdd?: () => void
  /** The meal, once there is one. */
  readonly children?: ReactNode
}) {
  const addSize = height - addInset
  const { textSize } = useTheme()
  const room = width - capsuleInset.regular - addSize - addInset / 2 - wordsGap
  const noticeCap = notice ? noticeScale(notice.text, room, textSize) : 1
  return (
    <Glass
      style={{ height, borderRadius: height / 2, justifyContent: 'center' }}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          gap: wordsGap,
          paddingLeft: capsuleInset.regular,
          paddingRight: addInset / 2,
          height: '100%',
        }}
      >
        {notice ? (
          <View
            accessible
            accessibilityLabel={notice.label}
            accessibilityLiveRegion="polite"
            style={{ flex: 1, minWidth: 0 }}
          >
            <Text
              variant="footnote"
              maxScale={noticeCap}
              leading={stripLeading}
              numberOfLines={2}
              style={
                // Japanese words are kept whole, so a line breaks between the address and
                // what is said of it rather than in the middle of a word.
                { wordBreak: 'keep-all', overflowWrap: 'anywhere' } as object
              }
            >
              {notice.text}
            </Text>
          </View>
        ) : (
          (children ??
          (restoring ? (
            <View
              accessible
              accessibilityLabel={copy.strip.restoring}
              accessibilityLiveRegion="polite"
              style={{
                flex: 1,
                minWidth: 0,
                flexDirection: 'row',
                alignItems: 'center',
                gap: wordsGap,
              }}
            >
              <Spinner size={16} />
              <Text
                variant="footnote"
                color="inkSecondary"
                maxScale={stripTextCap}
                leading={stripLeading}
                numberOfLines={2}
                style={{ flexShrink: 1 }}
              >
                {copy.strip.restoring}
              </Text>
            </View>
          ) : (
            <View
              aria-hidden
              accessibilityElementsHidden
              importantForAccessibility="no-hide-descendants"
              style={{ flex: 1, minWidth: 0 }}
            >
              <Text
                variant="footnote"
                color="inkSecondary"
                maxScale={stripTextCap}
                leading={stripLeading}
                numberOfLines={2}
              >
                {copy.strip.empty}
              </Text>
            </View>
          )))
        )}
        <AddButton size={addSize} onPress={onAdd} />
      </View>
    </Glass>
  )
}
