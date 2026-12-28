import { space } from '@honome/design'
import { type StyleProp, View, type ViewStyle } from 'react-native'
import { useTheme } from '../theme/theme'
import { SymbolMark } from './Logo'
import { Text } from './Text'

/** The symbol against the shorter side, as in the empty places for a photo (direction.md). */
const markShare = 0.4

/** On a side shorter than this the symbol cannot be read, and only the face is drawn. */
const markSmallest = 48

/**
 * Where a photo still on its way will be: its face, with the symbol 皿と箸 as a watermark.
 * @param short - The shorter side of the photo.
 * @param words - What it waits for, under the symbol.
 */
export function WaitingPhoto({
  short,
  words,
  style,
}: {
  readonly short: number
  readonly words?: string
  readonly style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  const mark = Math.round(short * markShare)
  return (
    <View
      style={[
        {
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: colors.surface,
        },
        style,
      ]}
    >
      {short < markSmallest ? null : <SymbolMark size={mark} color="rule" />}
      {words ? (
        <Text
          variant="footnote"
          color="inkSecondary"
          style={{
            position: 'absolute',
            top: '50%',
            marginTop: mark / 2 + space.space4,
          }}
        >
          {words}
        </Text>
      ) : null}
    </View>
  )
}
