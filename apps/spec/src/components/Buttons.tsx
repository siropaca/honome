import { buttonStackGap, controlMaxWidth } from '@honome/design'
import type { ReactNode } from 'react'
import { Pressable, View } from 'react-native'
import { useSpace, useTheme } from '../theme/theme'
import { Text } from './Text'

/** Least height of a full-width button. */
export const buttonMinHeight = 52

/**
 * The widest a full-width button grows on a wide page (the iPhone Duo's inner screen): wider,
 * it stops reading as one button.
 */
export { controlMaxWidth }

/** Props of the full-width buttons. */
interface ButtonProps {
  readonly label: string
  readonly onPress?: () => void
  /** Read out after the label, when the label alone does not say where it goes. */
  readonly hint?: string
}

/**
 * The filled button: ink with words in the paper's color (patterns.md "ボタン": pressing is
 * ink; gold is kept for the ＋ of the strip).
 */
export function PrimaryButton({ label, onPress, hint }: ButtonProps) {
  const { colors } = useTheme()
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityHint={hint}
      style={({ pressed }) => ({
        minHeight: buttonMinHeight,
        maxWidth: controlMaxWidth,
        paddingVertical: 12,
        paddingHorizontal: 24,
        borderRadius: buttonMinHeight / 2,
        backgroundColor: colors.ink,
        alignItems: 'center',
        justifyContent: 'center',
        opacity: pressed ? 0.85 : 1,
      })}
    >
      <Text
        variant="body"
        color="paper"
        align="center"
        style={{ fontWeight: '600' }}
      >
        {label}
      </Text>
    </Pressable>
  )
}

/** The quiet button: ink words on a hairline, for the other way under a filled button. */
export function QuietButton({ label, onPress, hint }: ButtonProps) {
  const { colors } = useTheme()
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityHint={hint}
      style={({ pressed }) => ({
        minHeight: buttonMinHeight,
        maxWidth: controlMaxWidth,
        paddingVertical: 12,
        paddingHorizontal: 24,
        borderRadius: buttonMinHeight / 2,
        borderWidth: 1,
        borderColor: colors.rule,
        alignItems: 'center',
        justifyContent: 'center',
        backgroundColor: pressed ? colors.surface : 'transparent',
      })}
    >
      <Text
        variant="body"
        color="ink"
        align="center"
        style={{ fontWeight: '500' }}
      >
        {label}
      </Text>
    </Pressable>
  )
}

/**
 * A full-width button with the other way under it as a quiet button (patterns.md "並べ方と
 * 置き場"): one step apart, in one column.
 */
export function ButtonStack({ children }: { readonly children: ReactNode }) {
  const s = useSpace()
  return (
    <View
      style={{
        alignSelf: 'stretch',
        maxWidth: controlMaxWidth,
        gap: s(buttonStackGap),
      }}
    >
      {children}
    </View>
  )
}
