import { copy, type TabKey } from '@honome/copy'
import { type IconName, palettes } from '@honome/design'
import { useEffect, useRef, useState } from 'react'
import { Animated, Easing, Pressable, Text, View } from 'react-native'
import { Glass } from '../components/Glass'
import { Icon } from '../components/Icon'
import { useTheme } from '../theme/theme'
import { sideTabBarWidth, sideTabHeight, tabBarHeight } from './barLayout'

/** The four tabs in the order of the bar, with their symbols (packages/design icons). */
export const tabOrder: ReadonlyArray<{
  readonly key: TabKey
  readonly icon: IconName
}> = [
  { key: 'days', icon: 'days' },
  { key: 'library', icon: 'library' },
  { key: 'friends', icon: 'friends' },
  { key: 'search', icon: 'search' },
]

/** Size of a tab's symbol. */
const tabIconSize = 24

/**
 * Size of a tab's name, drawn under the symbol at the accessibility text sizes only. The OS's
 * tab bar keeps its names at this size whatever the text size (its long press shows them large).
 */
const tabNameSize = 10

/** Inset of the tabs inside the capsule across the bottom. */
const barPadding = 4

/** Inset of the tabs inside the upright capsule. */
const sidePadding = 3

/** How long the chosen tab's mark slides to its place (quietMotion.slideMs). */
const slideMs = 240

/**
 * The tab bar's colors. The bar is the OS's (the control layer has no tokens: tokens.md), so
 * these stand in for what iOS draws: the other tabs in the OS's label color, the chosen tab in
 * the app's tint (the paper's gold token), on a pill behind it. The pill tells the chosen tab
 * apart by shape as well as by hue, so the gold stays the token's gold on both papers.
 */
const tabColors = {
  light: {
    other: '#000000',
    chosen: palettes.light.standard.gold,
    pill: 'rgba(22, 19, 15, 0.12)',
  },
  dark: {
    other: '#FFFFFF',
    chosen: palettes.dark.standard.gold,
    pill: 'rgba(255, 255, 255, 0.14)',
  },
} as const

/** Props of TabBar. */
export interface TabBarProps {
  readonly active: TabKey
  readonly onSelect: (key: TabKey) => void
  /** Stand upright in the side band (iPhone Duo). */
  readonly upright?: boolean
}

/**
 * The mark behind the chosen tab: slides to it when the tab changes, unless motion is reduced.
 * @param index - Position of the chosen tab.
 * @returns The animated position.
 */
function useSlide(index: number): Animated.Value {
  const { reduceMotion } = useTheme()
  const value = useRef(new Animated.Value(index)).current
  useEffect(() => {
    if (reduceMotion) {
      value.setValue(index)
      return
    }
    Animated.timing(value, {
      toValue: index,
      duration: slideMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [index, reduceMotion, value])
  return value
}

/**
 * A stand-in for the iOS 26 tab bar: one glass capsule with the four tabs as symbols only, and
 * their names under the symbols at the accessibility text sizes, where a long press on a symbol
 * alone shows no name (navigation.md "タブ"). Across the bottom,
 * or standing upright in the side band where the OS moves it on the iPhone Duo. On iOS the OS
 * draws the real bar.
 */
export function TabBar({ active, onSelect, upright = false }: TabBarProps) {
  const { appearance, textSize } = useTheme()
  const named = textSize.startsWith('ax')
  const tint = tabColors[appearance]
  const [length, setLength] = useState(0)
  const index = Math.max(
    0,
    tabOrder.findIndex((t) => t.key === active),
  )
  const position = useSlide(index)
  const pad = upright ? sidePadding : barPadding
  const step = upright
    ? sideTabHeight
    : Math.max(0, (length - pad * 2) / tabOrder.length)
  const thickness = upright ? sideTabBarWidth : tabBarHeight
  const offset = Animated.add(Animated.multiply(position, step), pad)
  return (
    <Glass
      onLayout={(e) => setLength(e.nativeEvent.layout.width)}
      style={{
        flex: 1,
        borderRadius: thickness / 2,
        flexDirection: upright ? 'column' : 'row',
        padding: pad,
      }}
    >
      {step > 0 ? (
        <Animated.View
          pointerEvents="none"
          style={[
            {
              position: 'absolute',
              borderRadius: (thickness - pad * 2) / 2,
              backgroundColor: tint.pill,
            },
            upright
              ? { left: pad, right: pad, top: offset, height: step }
              : { top: pad, bottom: pad, left: offset, width: step },
          ]}
        />
      ) : null}
      {tabOrder.map((t) => {
        const on = t.key === active
        return (
          <Pressable
            key={t.key}
            onPress={() => onSelect(t.key)}
            style={{
              flex: upright ? undefined : 1,
              height: upright ? sideTabHeight : undefined,
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <View style={{ alignItems: 'center' }}>
              <Icon
                name={t.icon}
                size={tabIconSize}
                tint={on ? tint.chosen : tint.other}
              />
              {named ? (
                <Text
                  allowFontScaling={false}
                  style={{
                    marginTop: 1,
                    fontSize: tabNameSize,
                    lineHeight: tabNameSize + 2,
                    fontWeight: '600',
                    color: on ? tint.chosen : tint.other,
                  }}
                >
                  {copy.tabs[t.key]}
                </Text>
              ) : null}
            </View>
          </Pressable>
        )
      })}
    </Glass>
  )
}
