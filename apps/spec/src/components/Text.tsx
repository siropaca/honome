import {
  type ColorName,
  type TextStyleName,
  type TextStyleToken,
  textStyles,
} from '@honome/design'
import {
  Text as RNText,
  type TextProps as RNTextProps,
  type TextStyle,
} from 'react-native'
import { tokenScale } from '../theme/textSize'
import { fontOf, useTheme } from '../theme/theme'

/** Props of Text. */
export interface TextProps extends RNTextProps {
  /** Step of the type scale. */
  readonly variant: TextStyleName | TextStyleToken
  /** A color token. */
  readonly color?: ColorName
  readonly align?: TextStyle['textAlign']
  /**
   * Upper bound of the text size multiplier for this place, on top of the token's own cap: for
   * places whose height the OS fixes (the strip).
   */
  readonly maxScale?: number
  /**
   * Line height as a ratio of the size, in place of the token's: for words set tight in a
   * capsule whose height the OS fixes (the strip), where the token's running-text leading
   * would not let two lines fit.
   */
  readonly leading?: number
}

/**
 * The web's stand-in for the OS line breaking (direction.md "組版"): strict kinsoku and no lone
 * letter on the last line. Lines are filled to their end and break between any two letters; no
 * phrase breaks are looked for.
 */
const webLineRules = {
  lineBreak: 'strict',
  // The longhand: the text-wrap shorthand also sets the wrap mode and would undo a nowrap.
  textWrapStyle: 'pretty',
} as unknown as TextStyle

/**
 * Text drawn from the type scale. The size follows the text size of the mock (the OS's, or the
 * one chosen in the URL) as Dynamic Type scales the token's style, held under the token's cap.
 */
export function Text({
  variant,
  color = 'ink',
  align,
  maxScale,
  leading,
  style,
  ...rest
}: TextProps) {
  const theme = useTheme()
  const token = typeof variant === 'string' ? textStyles[variant] : variant
  const scale = tokenScale(token, theme.textSize, maxScale)
  const size = token.size * scale
  return (
    <RNText
      // The mock scales the text itself, from the chosen text size.
      allowFontScaling={false}
      lineBreakStrategyIOS="push-out"
      {...rest}
      style={[
        {
          ...fontOf(token.font, theme.platform),
          fontSize: size,
          lineHeight: leading
            ? Math.round(size * leading)
            : token.lineHeight * scale,
          color: theme.colors[color],
          textAlign: align,
          letterSpacing: token.letterSpacing,
          fontVariant: token.tabularNums ? ['tabular-nums'] : undefined,
        },
        theme.platform === 'web' ? webLineRules : null,
        style,
      ]}
    />
  )
}
