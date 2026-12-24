import type { IconName } from '@honome/design'
import { Pressable } from 'react-native'
import { Glass } from './Glass'
import { Icon } from './Icon'

/** Size of a round glass button, and of the place that takes a press (HIG: 44pt). */
export const roundButtonSize = 44

/**
 * A round glass button with a symbol: the buttons that float at the top of a page (back, close,
 * 設定), or stand in the side band on the iPhone Duo (patterns.md "上の段"). The OS draws them
 * on iOS; the label is what is read out.
 */
export function RoundButton({
  icon,
  label,
  onPress,
  on,
}: {
  readonly icon: IconName
  readonly label: string
  /** For a switch (the camera's flash): whether it is on, its symbol then in gold. */
  readonly on?: boolean
  readonly onPress?: () => void
}) {
  return (
    <Glass
      style={{
        width: roundButtonSize,
        height: roundButtonSize,
        borderRadius: roundButtonSize / 2,
      }}
    >
      <Pressable
        onPress={onPress}
        accessibilityRole={on === undefined ? 'button' : 'switch'}
        accessibilityLabel={label}
        accessibilityState={on === undefined ? undefined : { checked: on }}
        style={{ flex: 1, alignItems: 'center', justifyContent: 'center' }}
      >
        <Icon name={icon} size={20} color={on ? 'gold' : 'ink'} />
      </Pressable>
    </Glass>
  )
}
