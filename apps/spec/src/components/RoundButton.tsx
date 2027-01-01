import type { IconName } from '@honome/design'
import { Pressable } from 'react-native'
import { useTheme } from '../theme/theme'
import { Glass } from './Glass'
import { Icon } from './Icon'

/** Size of a round glass button, and of the place that takes a press (HIG: 44pt). */
export const roundButtonSize = 44

/**
 * A round glass button with a symbol: the buttons that float at the top of a page (back, close,
 * 設定), or stand in the side band on the iPhone Duo (patterns.md "上の段"). The OS draws them
 * on iOS.
 */
export function RoundButton({
  icon,
  onPress,
  on,
  filled = false,
  keepFocus = false,
  disabled = false,
  testID,
}: {
  readonly icon: IconName
  /** Filled with ink, as the main button of a page is (patterns.md "ボタン"). */
  readonly filled?: boolean
  /** A press does not take the focus from the field being written in. */
  readonly keepFocus?: boolean
  /** It cannot be pressed now, and is faint. */
  readonly disabled?: boolean
  /** For a switch (the camera's flash): whether it is on, its symbol then in gold. */
  readonly on?: boolean
  readonly onPress?: () => void
  readonly testID?: string
}) {
  const { colors } = useTheme()
  return (
    <Glass
      style={{
        width: roundButtonSize,
        height: roundButtonSize,
        borderRadius: roundButtonSize / 2,
        // The glass's own light edge stays: it parts the ink from a dark photo.
        ...(filled ? { backgroundColor: colors.ink } : {}),
      }}
    >
      <Pressable
        {...(keepFocus
          ? { onMouseDown: (event: MouseEvent) => event.preventDefault() }
          : {})}
        role={on === undefined ? 'button' : undefined}
        testID={testID}
        onPress={onPress}
        disabled={disabled}
        style={{
          opacity: disabled ? 0.3 : 1,
          flex: 1,
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        <Icon
          name={icon}
          size={20}
          color={filled ? 'paper' : on ? 'gold' : 'ink'}
        />
      </Pressable>
    </Glass>
  )
}
