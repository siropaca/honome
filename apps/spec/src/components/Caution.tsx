import { line, radius, textStyles, withAlpha } from '@honome/design'
import { View } from 'react-native'
import { tokenScale } from '../theme/textSize'
import { useSpace, useTheme } from '../theme/theme'
import { Icon } from './Icon'
import { Text } from './Text'

/** Size of the icon, and how far shu is thinned in the ground and in the frame. */
const iconSize = 20
const groundShu = 0.08
const frameShu = 0.45

/**
 * A caution on the paper (patterns.md "注意の囲み"): what is lost, or cannot be undone, if it is
 * passed over. What to do or not to do stands first, in bold, and why under it. Shu is in the icon
 * and the frame only: words in shu are for destructive buttons.
 */
export function Caution({
  title,
  note,
}: {
  readonly title: string
  readonly note: string
}) {
  const { colors, textSize } = useTheme()
  const s = useSpace()
  const firstLine =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  return (
    <View
      style={{
        flexDirection: 'row',
        gap: s('space2'),
        paddingHorizontal: s('space3'),
        paddingVertical: s('space3'),
        borderRadius: radius.radiusField,
        borderWidth: line.hairline,
        borderColor: withAlpha(colors.shu, frameShu),
        backgroundColor: withAlpha(colors.shu, groundShu),
      }}
    >
      <View style={{ height: firstLine, justifyContent: 'center' }}>
        <Icon name="caution" size={iconSize} color="shu" />
      </View>
      <View style={{ flex: 1, minWidth: 0, gap: s('space1') }}>
        <Text variant="subhead" style={{ fontWeight: '600' }}>
          {title}
        </Text>
        <Text variant="footnote">{note}</Text>
      </View>
    </View>
  )
}
