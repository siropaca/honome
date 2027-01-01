import { type IconName, screenMargin, space } from '@honome/design'
import { type RefObject, useState } from 'react'
import {
  Pressable,
  View,
  type ViewInstance,
  type ViewStyle,
} from 'react-native'
import { type Span, useScreen } from '../frame/screen'
import { useSpace, useTheme } from '../theme/theme'
import { useAnchor } from './anchor'
import { Glass } from './Glass'
import { Icon } from './Icon'
import { Rule } from './Rule'
import { Text } from './Text'

/** One item of a menu. */
export interface MenuItem {
  readonly label: string
  readonly icon: IconName
  readonly testID?: string
  /** What it does takes something away (iOS's destructive role): in red. */
  readonly destructive?: boolean
  readonly onPress?: () => void
  /** It opens a menu of its own in place, as iOS nests one: pressing it again closes that one. */
  readonly items?: readonly MenuItem[]
  /** That menu is open. */
  readonly opened?: boolean
}

/** Size of an item's symbol. */
const iconSize = 20

/** Least width of the menu, about what iOS gives a short one. */
const menuMinWidth = 224

const menuRadius = 26

/** Between the button and its menu. */
const menuGap = space.space1

/** The chevron of an item that opens a menu of its own. */
const nestedMark = 12

/** The menu under an open one steps back: how faint it is. */
const behindOpacity = 0.35

/** Where the corner of a menu by its button stands. */
type MenuCorner = Pick<ViewStyle, 'top' | 'bottom' | 'left' | 'right'>

/**
 * Where a menu opens from a button in the page: under it, or over it in the lower half of the
 * screen, along the button's side of the screen.
 * @param button - The button pressed.
 * @returns The layer to measure against, and the corner, null until both are measured.
 */
function useCornerBy(
  button: RefObject<ViewInstance | null> | undefined,
  span?: Span,
) {
  const screen = useScreen()
  const { layer, box } = useAnchor(button)
  const left = (span?.left ?? 0) + screenMargin
  const right = (span?.left ?? 0) + (span?.width ?? screen.width) - screenMargin
  const maxWidth = right - left
  if (!box) return { layer, corner: null, maxWidth }
  const edge = Math.min(right, box.right)
  const room = edge - left
  const corner: MenuCorner = {
    ...(room >= menuMinWidth ? { right: screen.width - edge } : { left }),
    ...(box.bottom > screen.height / 2
      ? { bottom: screen.height - box.top + menuGap }
      : { top: box.bottom + menuGap }),
  }
  return { layer, corner, maxWidth: room >= menuMinWidth ? room : maxWidth }
}

/** One item: its symbol before its name, and a chevron when it opens a menu of its own. */
function MenuRow({ item }: { readonly item: MenuItem }) {
  const s = useSpace()
  const color = item.destructive ? 'shu' : 'ink'
  return (
    <Pressable
      role="button"
      testID={item.testID}
      onPress={item.onPress}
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
      <Icon name={item.icon} size={iconSize} color={color} />
      <Text
        variant="body"
        color={color}
        style={item.items ? { flex: 1 } : { flexShrink: 1 }}
      >
        {item.label}
      </Text>
      {item.items ? (
        <Icon
          name={item.opened ? 'down' : 'forward'}
          size={nestedMark}
          color="inkSecondary"
        />
      ) : null}
    </Pressable>
  )
}

/**
 * The menu of an item, over the one it is in: the item itself at its head, where it was pressed,
 * and what it holds under it.
 */
function NestedMenu({
  item,
  top,
}: {
  readonly item: MenuItem
  readonly top: number
}) {
  const s = useSpace()
  const { colors } = useTheme()
  return (
    <Glass
      style={{
        position: 'absolute',
        top: top - s('space2'),
        left: 0,
        right: 0,
        borderRadius: menuRadius,
        paddingVertical: s('space2'),
        outlineWidth: 0,
        // Glass over glass: the words of the one under it must not show through.
        backgroundColor: colors.paper,
      }}
    >
      <MenuRow item={item} />
      <Rule
        style={{
          marginHorizontal: s('space5'),
          marginVertical: s('space1'),
        }}
      />
      {item.items?.map((inner) => (
        <MenuRow key={inner.label} item={inner} />
      ))}
    </Glass>
  )
}

/**
 * A stand-in for the OS's menu (UIMenu) of the ＋ and of 「…」: glass rising from its button,
 * each item's symbol before its name, over the page as it is. A press anywhere else closes it.
 * An item with a menu of its own opens it in place, over this one. It covers the whole screen:
 * draw it on the layer over everything.
 */
export function Menu({
  items,
  at,
  from,
  heading,
  span,
  onClose,
}: {
  readonly items: readonly MenuItem[]
  /** Where its corner by the button stands. */
  readonly at?: MenuCorner
  /** Instead of `at`: the button in the page it opens from. */
  readonly from?: RefObject<ViewInstance | null>
  /** The record the actions apply to. */
  readonly heading?: string
  /** The page the menu stays within when its button is in the side band. */
  readonly span?: Span
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const { layer, corner, maxWidth } = useCornerBy(from, span)
  const s = useSpace()
  const nested = items.find((item) => item.items && item.opened)
  const [nestedTop, setNestedTop] = useState<number>()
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
        role="button"
        onPress={onClose}
        style={{ position: 'absolute', top: 0, right: 0, bottom: 0, left: 0 }}
      />
      <View
        style={{
          position: 'absolute',
          ...(at ?? corner ?? { opacity: 0 }),
          minWidth: Math.min(menuMinWidth, maxWidth),
          maxWidth,
        }}
      >
        <Glass
          style={{
            borderRadius: menuRadius,
            paddingVertical: s('space2'),
            outlineWidth: 0,
          }}
        >
          <View
            style={{
              opacity: nested ? behindOpacity : 1,
              // Only the open menu takes a press; one beside it closes the whole.
              pointerEvents: nested ? 'none' : 'auto',
            }}
          >
            {heading ? (
              <Text
                variant="footnote"
                color="inkSecondary"
                numberOfLines={1}
                style={{
                  paddingHorizontal: s('space5'),
                  paddingTop: s('space1'),
                }}
              >
                {heading}
              </Text>
            ) : null}
            {items.map((item) => (
              <View
                key={item.label}
                onLayout={
                  item.items
                    ? (event) =>
                        setNestedTop(event.nativeEvent.layout.y + s('space2'))
                    : undefined
                }
              >
                <MenuRow item={item} />
              </View>
            ))}
          </View>
        </Glass>
        {nested && nestedTop !== undefined ? (
          <NestedMenu item={nested} top={nestedTop} />
        ) : null}
      </View>
    </View>
  )
}
