import { Text as RNText, View } from 'react-native'
import { fontOf, useTheme } from '../theme/theme'
import { bookPages } from './pages'
import { contentWidth, type ScreenLayout, useScreen } from './screen'

/** Height of the row of candidates over the keys. */
const candidateRow = 44

/** Candidates while だし巻き is being converted. */
const candidates = ['だし巻き', 'だしまき', '出汁巻き', '出し巻き'] as const

/**
 * Height of iOS's kana keyboard with its row of candidates, about: lower on an iPhone with a home
 * button, which has nothing under the keys.
 * @param screen - The screen.
 * @returns Points.
 */
export function keyboardHeight(screen: ScreenLayout): number {
  return screen.bottom > 0 ? 336 : 260
}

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
  words = candidates,
  done = false,
}: {
  /** The return key ends the writing (完了), where a line of its own cannot be begun. */
  readonly done?: boolean
  /** What the row over the keys offers for what is typed. */
  readonly words?: readonly string[]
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
      style={{
        position: 'absolute',
        left: page.left,
        width: page.width,
        bottom: 0,
        height: keyboardHeight(screen),
        zIndex: 46,
        padding: 6,
        paddingBottom: Math.max(screen.bottom, 6),
        gap: 6,
        backgroundColor: dark ? '#2B2B2D' : '#D3D5DB',
        borderTopLeftRadius: 26,
        borderTopRightRadius: 26,
      }}
    >
      <View
        style={{
          height: candidateRow - 6,
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-around',
        }}
      >
        {words.map((word) => (
          <RNText
            key={word}
            allowFontScaling={false}
            style={{
              ...fontOf('sans', platform),
              fontSize: 17,
              color: dark ? '#FFFFFF' : '#000000',
            }}
          >
            {word}
          </RNText>
        ))}
      </View>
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
                {done && key === '改行' ? '完了' : key}
              </RNText>
            </View>
          ))}
        </View>
      ))}
    </View>
  )
}
