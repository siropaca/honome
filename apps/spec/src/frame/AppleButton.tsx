import { textStyles } from '@honome/design'
import { Pressable, View } from 'react-native'
import { buttonMinHeight, controlMaxWidth } from '../components/Buttons'
import { googleLabelMaxScale } from '../components/Google'
import { Text } from '../components/Text'
import { tokenScale } from '../theme/textSize'
import { useTheme } from '../theme/theme'
import { osWords } from './osWords'

/**
 * The styles of the Sign in with Apple button (Human Interface Guidelines, "Sign in with Apple"):
 * black on a light background, white on a dark one, and white with a black outline. The logo and
 * the words take the other color.
 */
const appleLooks = {
  black: { fill: '#000000', ink: '#FFFFFF', outline: undefined },
  white: { fill: '#FFFFFF', ink: '#000000', outline: undefined },
  whiteOutline: { fill: '#FFFFFF', ink: '#000000', outline: '#000000' },
} as const

/** The styles of the Sign in with Apple button (white with an outline is for a light ground). */
export type AppleButtonLook = keyof typeof appleLooks

/**
 * A #RRGGBB color with an alpha.
 * @param hex - The color.
 * @param alpha - 0 to 1.
 * @returns An rgba().
 */
function withAlpha(hex: string, alpha: number): string {
  const n = Number.parseInt(hex.slice(1), 16)
  return `rgba(${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}, ${alpha})`
}

/**
 * The Apple logo, as the system font draws it (U+F8FF in Apple's fonts), standing in for the
 * logo iOS's own button draws. The mock is seen on Apple devices, where the fonts have it.
 */
const appleLogo = ''

/**
 * iOS's Sign in with Apple button with the title "continue" (SignInWithAppleButton(.continue)),
 * drawn by the mock in place of the OS's: the Apple logo and 「Appleで続ける」 in the middle of a
 * pill, black on the light paper and white on the dark one. It is as large as Google's button
 * beside it and grows with the text size as Google's does, so neither stands out over the other
 * (Apple: no smaller than other sign-in buttons; Google: similar size and visual weight). Over a
 * film (ようこそ) it is white on either paper, with the outline only while the light paper is
 * still under it. Until Sign in with Apple works (stage 22), pressing it does nothing.
 */
export function AppleSignInButton({
  onPress,
  look,
  edge = 1,
}: {
  readonly onPress?: () => void
  /** One of the button's styles, when it stands on something other than the paper. */
  readonly look?: AppleButtonLook
  /** How strongly the outline shows, 0 to 1 (as the light paper under it goes). */
  readonly edge?: number
}) {
  const { appearance, textSize } = useTheme()
  const a = appleLooks[look ?? (appearance === 'light' ? 'black' : 'white')]
  // The logo a little larger than the words, as iOS sets it, growing with them.
  const logo = Math.round(
    textStyles.body.size *
      tokenScale(textStyles.body, textSize, googleLabelMaxScale) *
      1.2,
  )
  const words = osWords.appleButton.continue
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={words}
      style={({ pressed }) => ({
        minHeight: buttonMinHeight,
        maxWidth: controlMaxWidth,
        borderRadius: buttonMinHeight / 2,
        backgroundColor: a.fill,
        borderWidth: 1,
        borderColor: a.outline ? withAlpha(a.outline, edge) : a.fill,
        alignItems: 'center',
        justifyContent: 'center',
        paddingVertical: 10,
        paddingHorizontal: 16,
        opacity: pressed ? 0.8 : 1,
      })}
    >
      <View
        aria-hidden
        style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}
      >
        <Text
          variant="body"
          maxScale={googleLabelMaxScale}
          style={
            {
              color: a.ink,
              fontFamily: '-apple-system, system-ui',
              fontSize: logo,
              lineHeight: logo,
              // The glyph sits low in its line; lift it to the words' middle.
              marginTop: -Math.round(logo * 0.12),
            } as object
          }
        >
          {appleLogo}
        </Text>
        <Text
          variant="body"
          maxScale={googleLabelMaxScale}
          style={
            {
              color: a.ink,
              fontWeight: '500',
              flexShrink: 1,
              wordBreak: 'keep-all',
              overflowWrap: 'anywhere',
            } as object
          }
        >
          {words}
        </Text>
      </View>
    </Pressable>
  )
}
