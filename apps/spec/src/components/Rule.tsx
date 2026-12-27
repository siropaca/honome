import { line } from '@honome/design'
import { type StyleProp, View, type ViewStyle } from 'react-native'
import { useSpace, useTheme } from '../theme/theme'
import { Text } from './Text'

/**
 * A ruled line across the page: the hairline in the rule's color, or the strong one in ink
 * that frames a section's heading.
 */
export function Rule({
  strong = false,
  style,
}: {
  readonly strong?: boolean
  readonly style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  return (
    <View
      style={[
        {
          height: strong ? line.ruleStrong : line.hairline,
          backgroundColor: strong ? colors.ink : colors.rule,
        },
        style,
      ]}
    />
  )
}

/** A section's heading: its name over the ink rule (節の見出し). */
export function SectionHeading({ title }: { readonly title: string }) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <View
      style={{
        borderBottomWidth: line.ruleStrong,
        borderBottomColor: colors.ink,
        paddingBottom: s(6),
      }}
    >
      <Text variant="name">{title}</Text>
    </View>
  )
}
