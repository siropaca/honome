import {
  type ColorName,
  type IconName,
  iconLabelGap,
  iconLabelRatio,
  textStyles,
} from '@honome/design'
import { Pressable } from 'react-native'
import { tokenScale } from '../theme/textSize'
import { useSpace, useTheme } from '../theme/theme'
import { Icon } from './Icon'
import { Text } from './Text'

/** Least height of the place that takes a press (HIG: 44pt). */
const minTarget = 44

/**
 * A button of words only (文字のボタン): gold, or shu for what takes a record away. Only its
 * words take a press, in a place at least 44pt high.
 */
export function TextButton({
  label,
  onPress,
  color = 'gold',
  icon,
  hint,
}: {
  readonly label: string
  readonly onPress?: () => void
  readonly color?: ColorName
  readonly icon?: IconName
  readonly hint?: string
}) {
  const { textSize } = useTheme()
  const s = useSpace()
  const token = textStyles.subhead
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityHint={hint}
      style={({ pressed }) => ({
        minHeight: minTarget,
        maxWidth: '100%',
        flexDirection: 'row',
        alignItems: 'center',
        gap: s(iconLabelGap),
        opacity: pressed ? 0.6 : 1,
      })}
    >
      {icon ? (
        <Icon
          name={icon}
          size={Math.round(
            token.size * iconLabelRatio * tokenScale(token, textSize),
          )}
          color={color}
        />
      ) : null}
      <Text
        variant="subhead"
        color={color}
        style={{ fontWeight: '500', flexShrink: 1 }}
      >
        {label}
      </Text>
    </Pressable>
  )
}
