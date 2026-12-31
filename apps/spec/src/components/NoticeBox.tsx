import {
  type IconName,
  line,
  radius,
  textStyles,
  withAlpha,
} from '@honome/design'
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
 * The one shape of every box on the paper that tells something (patterns.md "注意の囲み" and
 * "日々の頭の知らせの囲み"): the icon, the title in bold, and the words under the title, in line
 * with it. An arrow stands at the middle of the whole box when it opens something. Shu is in the
 * icon, the ground and the frame of a caution only, never in its words.
 */
export function NoticeBox({
  icon,
  title,
  note,
  caution = false,
  opens = false,
}: {
  readonly icon: IconName
  readonly title: string
  readonly note: string
  readonly caution?: boolean
  readonly opens?: boolean
}) {
  const { colors, textSize } = useTheme()
  const s = useSpace()
  const firstLine =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize)
  return (
    <View
      style={{
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space2'),
        padding: s('space3'),
        borderRadius: radius.radiusField,
        borderWidth: line.hairline,
        borderColor: caution ? withAlpha(colors.shu, frameShu) : colors.rule,
        backgroundColor: caution ? withAlpha(colors.shu, groundShu) : undefined,
      }}
    >
      <View
        style={{ flex: 1, minWidth: 0, flexDirection: 'row', gap: s('space1') }}
      >
        <View style={{ height: firstLine, justifyContent: 'center' }}>
          <Icon name={icon} size={iconSize} color={caution ? 'shu' : 'ink'} />
        </View>
        <View style={{ flex: 1, minWidth: 0, gap: s('space1') }}>
          <Text variant="subhead" style={{ fontWeight: '600' }}>
            {title}
          </Text>
          <Text variant="footnote">{note}</Text>
        </View>
      </View>
      {opens ? <Icon name="forward" size={16} color="inkSecondary" /> : null}
    </View>
  )
}
