import { copy } from '@honome/copy'
import { line, space } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { useState } from 'react'
import { Pressable, View } from 'react-native'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { TimeWheel } from '../../frame/TimeWheel'
import type { TimeMove } from '../../mock/dishTime'
import { useTheme } from '../../theme/theme'
import { MealMove } from './MealMove'

/** Height of the row, and of the time in it as iOS draws a compact picker. */
const rowHeight = 52
const pillHeight = 36

/**
 * 時刻, the last field of a dish's card: pressed, iOS's wheels open under it. Beside a new time
 * stands the one it had, to go back to. Only when the time takes the dish to another meal, that is
 * shown under it before it is kept.
 */
export function TimeField({
  dishId,
  photo,
  before,
  time,
  latest,
  move,
  open,
  onOpen,
  onChange,
}: {
  readonly dishId: string
  readonly photo: SamplePhoto
  /** The time it has in the record. */
  readonly before: string
  readonly time: string
  /** The last time it can have, for a dish of today: now. */
  readonly latest?: string
  readonly move: TimeMove
  /** The wheels are open. */
  readonly open: boolean
  readonly onOpen: (open: boolean) => void
  readonly onChange: (time: string) => void
}) {
  const { colors } = useTheme()
  // Once another meal has been shown, its room stays until the wheels close, so that they do not
  // move under the finger as the time goes back and forth.
  const [room, setRoom] = useState(0)
  return (
    <View
      style={{ borderTopWidth: line.hairline, borderTopColor: colors.rule }}
    >
      <View
        style={{
          minHeight: rowHeight,
          flexDirection: 'row',
          alignItems: 'center',
          gap: space.space3,
        }}
      >
        <Text
          variant="footnote"
          color="inkSecondary"
          numberOfLines={1}
          style={{ flex: 1, minWidth: 0 }}
        >
          {copy.dish.time}
        </Text>
        {time === before ? null : (
          <TextButton
            label={`${before}${copy.dish.timeBack}`}
            onPress={() => onChange(before)}
          />
        )}
        <Pressable
          role="button"
          testID="dish-time"
          hitSlop={4}
          onPress={() => onOpen(!open)}
          style={({ pressed }) => ({
            minHeight: pillHeight,
            paddingHorizontal: 14,
            borderRadius: pillHeight / 2,
            justifyContent: 'center',
            backgroundColor: colors.surface,
            opacity: pressed ? 0.6 : 1,
          })}
        >
          <Text
            variant="body"
            color={open ? 'gold' : 'ink'}
            numberOfLines={1}
            style={{ fontVariant: ['tabular-nums'] }}
          >
            {time}
          </Text>
        </Pressable>
      </View>
      {open ? (
        <TimeWheel time={time} latest={latest} onChange={onChange} />
      ) : null}
      <View style={{ minHeight: open ? room : 0 }}>
        {move.kind === 'same' ? null : (
          <View
            onLayout={(event) => setRoom(event.nativeEvent.layout.height)}
            style={{ paddingTop: space.space3, paddingBottom: space.space2 }}
          >
            <MealMove move={move} dishId={dishId} photo={photo} />
          </View>
        )}
      </View>
    </View>
  )
}
