import { copy } from '@honome/copy'
import { screenMargin, space } from '@honome/design'
import { type StyleProp, View, type ViewStyle } from 'react-native'
import { type PhotoWait, photoDelayNote } from '../mock/sync'
import { useTheme } from '../theme/theme'
import { Icon } from './Icon'
import { SymbolMark } from './Logo'
import { Text } from './Text'

/** The symbol against the shorter side, as in the empty places for a photo (direction.md). */
const markShare = 0.4

/** On a side shorter than this the symbol cannot be read, and only the face is drawn. */
const markSmallest = 48

/**
 * The place of a photo that cannot be shown. The watermark is kept while the photo can
 * still arrive from the server. Prints name the obstacle; large frames can explain it.
 */
export function WaitingPhoto({
  short,
  words,
  reason = 'loading',
  name,
  large = false,
  style,
}: {
  readonly short: number
  readonly words?: string
  readonly reason?: PhotoWait
  readonly name?: string
  readonly large?: boolean
  readonly style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  const elsewhere = reason === 'elsewhere'
  const unavailable = elsewhere || reason === 'lost'
  const note =
    reason === 'offline' || reason === 'down'
      ? large
        ? photoDelayNote(reason)
        : undefined
      : words

  return (
    <View
      style={[
        {
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: colors.surface,
          overflow: 'hidden',
        },
        style,
      ]}
    >
      {unavailable ? (
        <View
          style={{
            alignItems: 'center',
            gap: space.space2,
            paddingHorizontal: large ? screenMargin : space.space1,
            paddingVertical: space.space2,
            width: '100%',
          }}
        >
          <Icon
            name={elsewhere ? 'iphone' : 'photoOff'}
            size={large ? 32 : 22}
            color="inkSecondary"
          />
          {large ? (
            <>
              <Text variant="body" align="center" style={{ fontWeight: '600' }}>
                {elsewhere
                  ? copy.sync.photoElsewhereTitle
                  : copy.sync.photoLostTitle}
              </Text>
              <Text variant="footnote" color="inkSecondary" align="center">
                {elsewhere
                  ? copy.sync.photoElsewhereNote
                  : copy.sync.photoLostNote}
              </Text>
            </>
          ) : elsewhere || name ? (
            <Text
              variant={elsewhere ? 'caption' : 'footnote'}
              color={elsewhere ? 'inkSecondary' : 'ink'}
              align="center"
              numberOfLines={2}
              style={{ fontWeight: elsewhere ? '400' : '600' }}
            >
              {elsewhere ? copy.sync.photoElsewhere : name}
            </Text>
          ) : null}
        </View>
      ) : (
        <>
          {short >= markSmallest ? (
            <View pointerEvents="none" style={{ position: 'absolute' }}>
              <SymbolMark size={Math.round(short * markShare)} color="rule" />
            </View>
          ) : null}
          {note ? (
            <Text
              variant="footnote"
              color="ink"
              align="center"
              style={{
                paddingHorizontal: screenMargin,
                paddingVertical: space.space2,
              }}
            >
              {note}
            </Text>
          ) : null}
        </>
      )}
    </View>
  )
}
