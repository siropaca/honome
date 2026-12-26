import { type IconName, screenMargin } from '@honome/design'
import type { RefObject } from 'react'
import {
  Pressable,
  View,
  type ViewInstance,
  type ViewStyle,
} from 'react-native'
import { useScreen } from '../frame/screen'
import { useSpace } from '../theme/theme'
import { useAnchor } from './anchor'
import { useFocusOnOpen } from './Behind'
import { Glass } from './Glass'
import { Icon } from './Icon'
import { Text } from './Text'

/** One item of a menu. */
export interface MenuItem {
  readonly label: string
  readonly icon: IconName
  /** What it does takes something away (iOS's destructive role): in red. */
  readonly destructive?: boolean
  readonly onPress?: () => void
}

/** Size of an item's symbol. */
const iconSize = 20

/** Least width of the menu, about what iOS gives a short one. */
const menuMinWidth = 224

/** Between the button and its menu. */
const menuGap = 4

/** Where the corner of a menu by its button stands. */
type MenuCorner = Pick<ViewStyle, 'top' | 'bottom' | 'left' | 'right'>

/**
 * Where a menu opens from a button in the page: under it, or over it in the lower half of the
 * screen, along the button's side of the screen.
 * @param button - The button pressed.
 * @returns The layer to measure against, and the corner, null until both are measured.
 */
function useCornerBy(button: RefObject<ViewInstance | null> | undefined) {
  const screen = useScreen()
  const { layer, box } = useAnchor(button)
  if (!box) return { layer, corner: null }
  const right = screen.width - box.right
  const room = screen.width - right - screenMargin
  const corner: MenuCorner = {
    ...(room >= menuMinWidth
      ? { right: Math.max(right, screenMargin) }
      : { left: Math.min(box.left, screenMargin) }),
    ...(box.bottom > screen.height / 2
      ? { bottom: screen.height - box.top + menuGap }
      : { top: box.bottom + menuGap }),
  }
  return { layer, corner }
}

/**
 * A stand-in for the OS's menu (UIMenu) of the ＋ and of 「…」: glass rising from its button,
 * each item's symbol before its name, over the page as it is. A press anywhere else closes it.
 * It covers the whole screen: draw it on the layer over everything.
 */
export function Menu({
  items,
  at,
  from,
  closeLabel,
  onClose,
}: {
  readonly items: readonly MenuItem[]
  /** Where its corner by the button stands. */
  readonly at?: MenuCorner
  /** Instead of `at`: the button in the page it opens from. */
  readonly from?: RefObject<ViewInstance | null>
  readonly closeLabel: string
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const menu = useFocusOnOpen()
  const { layer, corner } = useCornerBy(from)
  const s = useSpace()
  return (
    <View
      ref={layer}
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
          ...(at ?? corner ?? { opacity: 0 }),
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
            accessibilityRole="menuitem"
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
              color={item.destructive ? 'shu' : 'ink'}
            />
            <Text
              variant="body"
              color={item.destructive ? 'shu' : 'ink'}
              style={{ flexShrink: 1 }}
            >
              {item.label}
            </Text>
          </Pressable>
        ))}
      </Glass>
    </View>
  )
}
