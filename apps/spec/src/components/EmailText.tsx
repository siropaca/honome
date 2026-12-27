import { breakableEmail } from './email'
import { Text, type TextProps } from './Text'

/**
 * An address, written out in full: it breaks first before its @, and in the middle of a part
 * only when that part alone does not fit the line.
 */
export function EmailText({
  email,
  ...props
}: Omit<TextProps, 'children'> & { readonly email: string }) {
  return (
    <Text
      {...props}
      style={[{ overflowWrap: 'anywhere' } as object, props.style]}
    >
      {breakableEmail(email)}
    </Text>
  )
}
