import { copy } from '@honome/copy'
import { Pressable, View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { useTheme } from '../theme/theme'
import { buttonMinHeight, controlMaxWidth } from './Buttons'
import { Text } from './Text'

/**
 * Google's "G", in its standard colors. They are Google's brand mark, not HONOME's paper colors:
 * the branding guidelines require the standard-color G on a white ground on every sign-in
 * button, and forbid one-color versions. The mock draws the four-color G; the iOS app takes the
 * file from Google's own download bundle (Sign in with Google branding guidelines,
 * https://developers.google.com/identity/branding-guidelines).
 */
export function GoogleMark({ size = 20 }: { readonly size?: number }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 48 48" aria-hidden>
      <Path
        fill="#EA4335"
        d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"
      />
      <Path
        fill="#4285F4"
        d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"
      />
      <Path
        fill="#FBBC05"
        d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"
      />
      <Path
        fill="#34A853"
        d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"
      />
    </Svg>
  )
}

/**
 * The G on a white disc, as the guidelines ask (the G only on white): beside an account to say
 * it signs in with Google. On both papers the disc stays white, with the paper's hairline round
 * it so it does not melt into the light paper.
 */
export function GoogleBadge({ size = 44 }: { readonly size?: number }) {
  const { colors } = useTheme()
  return (
    <View
      style={{
        width: size,
        height: size,
        borderRadius: size / 2,
        borderWidth: 1,
        borderColor: colors.rule,
        backgroundColor: '#FFFFFF',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <GoogleMark size={Math.round(size * 0.45)} />
    </View>
  )
}

/**
 * The fills of Google's sign-in button, from the branding guidelines (light and dark themes).
 * They follow Google's guidelines, not HONOME's tokens.
 */
const googleTheme = {
  light: { fill: '#FFFFFF', stroke: '#747775', text: '#1F1F1F' },
  dark: { fill: '#131314', stroke: '#8E918F', text: '#E3E3E3' },
} as const

/**
 * How far the button's words grow with the text size: up to twice, where 「Google で続ける」 still
 * keeps to one line on the SE, so the button stays one recognizable button (and the words
 * under it keep their room) at the largest sizes. The Sign in with Apple button beside it grows
 * as far, so the two stay the same size.
 */
export const googleLabelMaxScale = 2

/** The guidelines' padding on iOS: before the G, between the G and the words, after them. */
const googlePadding = { lead: 16, gap: 12, trail: 16 } as const

/**
 * Google's sign-in button, drawn as Google's sign-in button: the dark theme on the light paper
 * and the light theme on the dark one (1px stroke inside, Google's text colors), so it weighs the
 * same as the Sign in with Apple button set with it on ようこそ (black on light, white on dark;
 * Google asks for similar size and visual weight). The standard-color G sits on a white disc in
 * the dark theme, as the G must sit on white, and the words are the localized "Continue with
 * Google" or "Sign in with Google". A pill, like HONOME's other full-width buttons; the G and
 * the words stay together in the middle. The words grow with the text size, as the guidelines
 * allow the button to be scaled. Over a film (ようこそ) it is the light theme on either paper, as
 * Apple's button beside it is white.
 */
export function GoogleButton({
  label = copy.welcome.google,
  onPress,
  theme: asked,
}: {
  /** The words, as the guidelines allow them: 「Google で続ける」 or 「Google でログイン」. */
  readonly label?: string
  readonly onPress?: () => void
  /** Google's theme, when the button stands on something other than the paper. */
  readonly theme?: 'light' | 'dark'
}) {
  const { appearance } = useTheme()
  // The dark theme on the light paper and the light one on the dark paper, so it weighs the
  // same as the Sign in with Apple button beside it (black on light, white on dark).
  const theme = asked ?? (appearance === 'light' ? 'dark' : 'light')
  const g = googleTheme[theme]
  const dark = theme === 'dark'
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={label}
      style={({ pressed }) => ({
        minHeight: buttonMinHeight,
        maxWidth: controlMaxWidth,
        borderRadius: buttonMinHeight / 2,
        borderWidth: 1,
        borderColor: g.stroke,
        backgroundColor: g.fill,
        alignItems: 'center',
        justifyContent: 'center',
        paddingVertical: 10,
        paddingLeft: googlePadding.lead,
        paddingRight: googlePadding.trail,
        opacity: pressed ? 0.8 : 1,
      })}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          gap: googlePadding.gap,
        }}
      >
        {dark ? (
          <View
            style={{
              width: 26,
              height: 26,
              borderRadius: 13,
              backgroundColor: '#FFFFFF',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <GoogleMark size={18} />
          </View>
        ) : (
          <GoogleMark size={20} />
        )}
        <Text
          variant="body"
          maxScale={googleLabelMaxScale}
          style={
            {
              color: g.text,
              fontWeight: '500',
              flexShrink: 1,
              // Breaks between 「Google で」 and what follows, not inside a word.
              wordBreak: 'keep-all',
              overflowWrap: 'anywhere',
            } as object
          }
        >
          {label}
        </Text>
      </View>
    </Pressable>
  )
}
