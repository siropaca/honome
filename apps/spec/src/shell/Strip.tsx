import { copy } from '@honome/copy'
import { capsuleInset, stripTextCap } from '@honome/design'
import type { ReactNode } from 'react'
import { Pressable, View } from 'react-native'
import { Glass } from '../components/Glass'
import { Icon } from '../components/Icon'
import { Spinner } from '../components/Spinner'
import { Text } from '../components/Text'
import { useRecords } from '../mock/records'
import { useSync } from '../mock/sync'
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
      role="button"
      onPress={onPress}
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
 * いまの食事の帯: the meal (`children`, StripMeal) and the gold ＋; before the first record, the
 * words that point to the ＋, or that the account's records are on their way. The words to the ＋
 * fill the strip and break onto a second line where it is narrow (SE, the Duo's outer screen) or
 * the text is large (navigation.md "いまの食事の帯"). Everything but the ＋ opens the meal.
 */
export function Strip({
  height,
  restoring = false,
  onAdd,
  children,
}: {
  readonly height: number
  /** The account's records are on their way: says so in place of the words to the ＋. */
  readonly restoring?: boolean
  readonly onAdd?: () => void
  /** The meal, once there is one. */
  readonly children?: ReactNode
}) {
  const { listDelay } = useSync()
  const { hasRecorded } = useRecords()
  const addSize = height - addInset
  return (
    <Glass
      style={{ height, borderRadius: height / 2, justifyContent: 'center' }}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          paddingRight: addInset / 2,
          height: '100%',
        }}
      >
        {children ??
          (restoring && !listDelay ? (
            <View
              style={{
                flex: 1,
                minWidth: 0,
                flexDirection: 'row',
                alignItems: 'center',
                gap: wordsGap,
                paddingLeft: capsuleInset.regular,
                paddingRight: wordsGap,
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
              style={{
                flex: 1,
                minWidth: 0,
                paddingLeft: capsuleInset.regular,
                paddingRight: wordsGap,
              }}
            >
              <Text
                variant="footnote"
                color="inkSecondary"
                maxScale={stripTextCap}
                leading={stripLeading}
                numberOfLines={2}
              >
                {hasRecorded || listDelay
                  ? copy.strip.emptyAfterRemoval
                  : copy.strip.empty}
              </Text>
            </View>
          ))}
        <AddButton size={addSize} onPress={onAdd} />
      </View>
    </Glass>
  )
}
