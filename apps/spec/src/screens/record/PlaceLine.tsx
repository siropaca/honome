import { copy } from '@honome/copy'
import { View } from 'react-native'
import { Spinner } from '../../components/Spinner'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import type { Place, Position } from '../../mock/records'
import { useSpace } from '../../theme/theme'
import { placeName } from './placeWords'

/**
 * What stands under a place that is not known: why, or nothing.
 * @param position - What is known of the position.
 * @returns The words.
 */
function whyNone(position: Position): string | undefined {
  if (position === 'unnamed') return copy.place.unnamed
  if (position === 'denied' || position === 'missing')
    return copy.place.noPosition
  return undefined
}

/**
 * The line for the place under the photo (place.md "場所の行"): its name, written as the photo's
 * caption with no box, and 「場所を変更」 at the right, which alone takes a press. While the
 * position is being found it says so, and 保存 works meanwhile.
 */
export function PlaceLine({
  place,
  position,
  stacked,
  note,
  noteAction,
  onChange,
}: {
  readonly place: Place
  readonly position: Position
  /** Large text: the button goes under the name. */
  readonly stacked: boolean
  /** What the place does to the dishes kept before (3品すべての場所になります。). */
  readonly note?: string
  /** Changes that, at the right of it. */
  readonly noteAction?: {
    readonly label: string
    readonly onPress: () => void
  }
  readonly onChange?: () => void
}) {
  const s = useSpace()
  const locating = place.type === 'none' && position === 'locating'
  const why = place.type === 'none' ? whyNone(position) : undefined
  const row = {
    flexDirection: stacked ? 'column' : 'row',
    alignItems: stacked ? 'flex-start' : 'center',
    gap: stacked ? 0 : s('space4'),
  } as const
  const under = note ? (
    <Text variant="caption" color="inkSecondary" style={{ flexShrink: 1 }}>
      {note}
    </Text>
  ) : null
  const line = (
    <View style={row}>
      <View
        style={stacked ? undefined : { flex: 1, minWidth: 0 }}
        accessibilityLiveRegion="polite"
      >
        {locating ? (
          <View
            style={{
              flexDirection: 'row',
              alignItems: 'center',
              gap: s('space2'),
            }}
          >
            <Spinner size={16} />
            <Text variant="subhead" color="inkSecondary">
              {copy.place.locating}
            </Text>
          </View>
        ) : (
          <Text
            variant="heading"
            color={place.type === 'none' ? 'inkPlaceholder' : 'ink'}
            numberOfLines={1}
          >
            {placeName(place)}
          </Text>
        )}
        {why ? (
          <Text variant="caption" color="inkSecondary" numberOfLines={2}>
            {why}
          </Text>
        ) : null}
        {noteAction ? null : under}
      </View>
      <TextButton label={copy.place.change} onPress={onChange} />
    </View>
  )
  if (!noteAction) return line
  return (
    <View>
      {line}
      <View style={[row, { justifyContent: 'space-between' }]}>
        {under}
        <TextButton {...noteAction} />
      </View>
    </View>
  )
}
