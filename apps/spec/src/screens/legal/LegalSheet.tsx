import { copy } from '@honome/copy'
import { radius } from '@honome/design'
import { View } from 'react-native'
import type { LegalDoc } from '../../components/Consent'
import { SectionHeading } from '../../components/Rule'
import { CardSheet } from '../../components/Sheet'
import { Text } from '../../components/Text'
import { useSpace, useTheme } from '../../theme/theme'

/** The small framed word 仮の版 beside a draft's title. */
function DraftMark() {
  const { colors } = useTheme()
  return (
    <View
      style={{
        alignSelf: 'flex-start',
        borderWidth: 1,
        borderColor: colors.rule,
        borderRadius: radius.radiusPhoto,
        paddingHorizontal: 6,
        paddingVertical: 1,
      }}
    >
      <Text variant="caption" color="inkSecondary">
        {copy.legal.draft}
      </Text>
    </View>
  )
}

/**
 * 利用規約 or プライバシーポリシー, opened from the consent on ようこそ as a card over it. Until
 * the first edition, each is a short draft (仮の版): what it is and that consent will be asked
 * again when the first edition comes, then one heading (a step stronger than the paragraph) and
 * one paragraph for each thing it covers, in parts under the ink rule where it has them.
 */
export function LegalSheet({
  doc,
  onClose,
}: {
  readonly doc: LegalDoc
  readonly onClose?: () => void
}) {
  const s = useSpace()
  const words = copy.legal[doc]
  const sections = Object.values(words.sections)
  return (
    <CardSheet label={words.title} closeLabel={words.close} onClose={onClose}>
      <View style={{ gap: s('space6') }}>
        <View style={{ gap: s('space3') }}>
          <DraftMark />
          <Text variant="title" accessibilityRole="header">
            {words.title}
          </Text>
          <Text variant="subhead" color="inkSecondary">
            {words.lead}
          </Text>
        </View>
        {sections.map((section) =>
          'part' in section ? (
            <View key={section.part} style={{ marginTop: s('space2') }}>
              <SectionHeading title={section.part} />
            </View>
          ) : (
            <View key={section.heading} style={{ gap: s('space2') }}>
              <Text
                variant="heading"
                accessibilityRole="header"
                style={{ fontWeight: '600' }}
              >
                {section.heading}
              </Text>
              <Text variant="body">{section.body}</Text>
            </View>
          ),
        )}
      </View>
    </CardSheet>
  )
}
