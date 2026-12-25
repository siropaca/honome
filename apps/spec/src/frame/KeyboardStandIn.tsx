import { Text as RNText, View } from 'react-native'
import { fontOf, useTheme } from '../theme/theme'
import { bookPages } from './pages'
import { contentWidth, useScreen } from './screen'

/** Height of iOS's kana keyboard with its row of candidates, about. */
export const keyboardHeight = 300

/** The kana keyboard's keys, row by row; the outer columns hold the OS's own marks. */
const rows = [
  ['→', 'あ', 'か', 'さ', '⌫'],
  ['↺', 'た', 'な', 'は', '空白'],
  ['ABC', 'ま', 'や', 'ら', '改行'],
  ['☺', '^^', 'わ', '、。?!', ''],
] as const

/** A stand-in for iOS's kana keyboard, to see what is left over it while a name is typed. */
export function KeyboardStandIn({
  across = false,
}: {
  /** As wide as the screen, over the side band and both pages of a book. */
  readonly across?: boolean
}) {
  const screen = useScreen()
  const { platform, appearance } = useTheme()
  const dark = appearance === 'dark'
  const page = across
    ? { left: 0, width: screen.width }
    : (bookPages(screen)?.right ?? { left: 0, width: contentWidth(screen) })
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        left: page.left,
        width: page.width,
        bottom: 0,
        height: keyboardHeight,
        zIndex: 46,
        padding: 6,
        paddingBottom: Math.max(screen.bottom, 6),
        gap: 6,
        backgroundColor: dark ? '#2B2B2D' : '#D3D5DB',
        borderTopLeftRadius: 26,
        borderTopRightRadius: 26,
      }}
    >
      {rows.map((row) => (
        <View key={row[0]} style={{ flex: 1, flexDirection: 'row', gap: 6 }}>
          {row.map((key, i) => (
            <View
              key={key}
              style={{
                flex: 1,
                borderRadius: 8,
                alignItems: 'center',
                justifyContent: 'center',
                backgroundColor:
                  i === 0 || i === 4
                    ? dark
                      ? '#454548'
                      : '#ABB0BA'
                    : dark
                      ? '#6A6A6D'
                      : '#FFFFFF',
              }}
            >
              <RNText
                allowFontScaling={false}
                style={{
                  ...fontOf('sans', platform),
                  fontSize: 17,
                  color: dark ? '#FFFFFF' : '#000000',
                }}
              >
                {key}
              </RNText>
            </View>
          ))}
        </View>
      ))}
    </View>
  )
}
