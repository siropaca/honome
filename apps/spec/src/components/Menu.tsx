import type { IconName } from '@honome/design'
import { Pressable, View, type ViewStyle } from 'react-native'
import { useScreen } from '../frame/screen'
import { useSpace } from '../theme/theme'
import { useFocusOnOpen } from './Behind'
import { Glass } from './Glass'
import { Icon } from './Icon'
import { Text } from './Text'

/** One item of a menu. */
export interface MenuItem {
  readonly label: string
  readonly icon: IconName
  /** A line under the label (UIMenu's subtitle). */
  readonly note?: string
  /** Shown but not to be chosen: drawn pale, as UIMenu draws a disabled item. */
  readonly disabled?: boolean
  readonly onPress?: () => void
}

/** Size of an item's symbol. */
const iconSize = 20

/** Least width of the menu, about what iOS gives a short one. */
const menuMinWidth = 224

/**
 * A stand-in for the OS's menu (UIMenu) of the ＋ and of 「…」: glass rising from its button,
 * each item's symbol before its name, over the page as it is. A press anywhere else closes it.
 * It covers the whole screen: draw it on the layer over everything.
 */
export function Menu({
  items,
  at,
  closeLabel,
  onClose,
}: {
  readonly items: readonly MenuItem[]
  /** Where its corner by the button stands. */
  readonly at: Pick<ViewStyle, 'top' | 'bottom' | 'left' | 'right'>
  readonly closeLabel: string
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const menu = useFocusOnOpen()
  const s = useSpace()
  return (
    <View
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 45,
      }}
    >
      <Pressable
        onPress={onClose}
        accessibilityRole="button"
        accessibilityLabel={closeLabel}
        style={{ position: 'absolute', top: 0, right: 0, bottom: 0, left: 0 }}
      />
      <Glass
        ref={menu}
        accessibilityRole="menu"
        tabIndex={-1}
        style={{
          position: 'absolute',
          ...at,
          minWidth: menuMinWidth,
          maxWidth: screen.width - 40,
          borderRadius: 26,
          paddingVertical: s('space2'),
          outlineWidth: 0,
        }}
      >
        {items.map((item) => (
          <Pressable
            key={item.label}
            onPress={item.onPress}
            disabled={item.disabled}
            accessibilityRole="menuitem"
            accessibilityHint={item.note}
            accessibilityState={{ disabled: item.disabled }}
            style={({ pressed }) => ({
              minHeight: 46,
              paddingHorizontal: s('space5'),
              paddingVertical: s('space2'),
              flexDirection: 'row',
              alignItems: 'center',
              gap: s('space3'),
              opacity: pressed ? 0.6 : 1,
            })}
          >
            <Icon
              name={item.icon}
              size={iconSize}
              color={item.disabled ? 'inkPlaceholder' : 'ink'}
            />
            <View style={{ flexShrink: 1 }}>
              <Text
                variant="body"
                color={item.disabled ? 'inkPlaceholder' : 'ink'}
              >
                {item.label}
              </Text>
              {item.note ? (
                <Text variant="caption" color="inkSecondary">
                  {item.note}
                </Text>
              ) : null}
            </View>
          </Pressable>
        ))}
      </Glass>
    </View>
  )
}
