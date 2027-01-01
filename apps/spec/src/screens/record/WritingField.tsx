import {
  type TextStyleName,
  type TextStyleToken,
  textStyles,
} from '@honome/design'
import type { Ref } from 'react'
import {
  TextInput,
  type TextInputInstance,
  type TextInputProps,
  type TextStyle,
  View,
} from 'react-native'
import { Text } from '../../components/Text'
import { tokenScale } from '../../theme/textSize'
import { fontOf, useTheme } from '../../theme/theme'

/** A line of its own at the end of what is measured, as a field keeps one for the caret. */
const caretRoom = '\u200b'

/** The web's textarea made to break and look as the words under it. */
const webField = {
  outlineStyle: 'none',
  resize: 'none',
  overflow: 'hidden',
  overflowWrap: 'anywhere',
  lineBreak: 'strict',
  // A picture taken of it always has the caret.
  caretAnimation: 'manual',
} as unknown as TextStyle

/**
 * A field without a box that is as tall as what is written in it, in a step of the type scale:
 * the words lie under it unseen, and give it its height. Empty, it is as tall as what it asks, which
 * is never cut (layouts.md "小さな画面").
 */
export function WritingField({
  ref,
  value,
  placeholder,
  variant,
  minHeight,
  onHeight,
  placeholderColor = 'inkSecondary',
  fill = false,
  align,
  ...rest
}: Pick<
  TextInputProps,
  'onChangeText' | 'onFocus' | 'onBlur' | 'onKeyPress'
> & {
  readonly ref?: Ref<TextInputInstance>
  readonly value: string
  readonly placeholder: string
  readonly variant: TextStyleName | TextStyleToken
  readonly minHeight?: number
  readonly placeholderColor?: 'ink' | 'inkSecondary' | 'inkPlaceholder'
  readonly fill?: boolean
  readonly align?: TextStyle['textAlign']
  /** Told how tall it is with what is written in it. */
  readonly onHeight?: (height: number) => void
}) {
  const { colors, textSize, platform } = useTheme()
  const token = typeof variant === 'string' ? textStyles[variant] : variant
  const scale = tokenScale(token, textSize)
  return (
    <View
      style={{ minHeight, flexGrow: fill ? 1 : undefined }}
      onLayout={(event) => onHeight?.(event.nativeEvent.layout.height)}
    >
      <Text
        variant={variant}
        align={align}
        style={[
          { opacity: 0 },
          {
            whiteSpace: 'pre-wrap',
            overflowWrap: 'anywhere',
            textWrapStyle: 'auto',
          } as unknown as TextStyle,
        ]}
      >
        {`${value || placeholder}${caretRoom}`}
      </Text>
      <TextInput
        ref={ref}
        multiline
        value={value}
        placeholder={placeholder}
        placeholderTextColor={colors[placeholderColor]}
        {...rest}
        style={[
          {
            ...fontOf(token.font, platform),
            position: 'absolute',
            top: 0,
            left: 0,
            width: '100%',
            height: '100%',
            padding: 0,
            fontSize: token.size * scale,
            lineHeight: token.lineHeight * scale,
            letterSpacing: token.letterSpacing,
            color: colors.ink,
            textAlign: align,
            caretColor: colors.gold,
          } as TextStyle,
          webField,
        ]}
      />
    </View>
  )
}
