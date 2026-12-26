import { copy } from '@honome/copy'
import { textStyles } from '@honome/design'
import { feelingLabel } from '@honome/domain'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { Icon } from '../../components/Icon'
import { Overlay } from '../../components/Overlay'
import { Text } from '../../components/Text'
import {
  closeFeeling,
  type Dish,
  sendWritten,
  updateRecords,
  useRecords,
  writeDish,
} from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'
import { FeelingPanel } from './FeelingPanel'

/** How long a chosen word is seen filled before the panel closes by itself. */
const chosenMs = 260

/** The place the 好み takes a press in (HIG: 44pt), its word at the top of it. */
const feelingLineHeight = 44

/** How far over the name a press still opens it. */
const nameReach = 28

/**
 * The two lines under a photo after when it was taken: its name, and its 好み. What is not there
 * yet is said by its own word (名前, 好み) in the ink of the time, so a dish with neither is of
 * the same shape as one with both. Pressing the name opens the card to write it; pressing the
 * 好み opens the four words there.
 */
export function DishLines({
  dish,
  label,
}: {
  readonly dish: Dish
  /** Which dish it is, as read out. */
  readonly label: string
}) {
  const { feelingOpen } = useRecords()
  const s = useSpace()
  const { textSize } = useTheme()
  const line = useRef<ViewInstance>(null)
  const word = dish.feeling && feelingLabel[dish.feeling]
  const choose = (feeling: Dish['feeling']) => {
    writeDish(dish.id, { feeling })
    sendWritten(dish.id)
    setTimeout(() => closeFeeling(dish.id), chosenMs)
  }
  return (
    <>
      <Pressable
        onPress={() =>
          updateRecords({ editing: dish.id, cardStart: { writing: 'name' } })
        }
        accessibilityRole="button"
        accessibilityLabel={`${label}、${dish.name ?? copy.dish.name}`}
        accessibilityHint={copy.dish.nameHint}
        // It takes a press on the line of the time over it too (HIG: 44pt).
        style={({ pressed }) => ({
          marginTop: -nameReach,
          paddingTop: nameReach,
          opacity: pressed ? 0.6 : 1,
        })}
      >
        <Text
          variant="name"
          color={dish.name ? 'ink' : 'inkSecondary'}
          numberOfLines={2}
          style={dish.name ? { fontWeight: '600' } : undefined}
        >
          {dish.name ?? copy.dish.name}
        </Text>
      </Pressable>
      <Pressable
        ref={line}
        {...({ dataSet: { feelingOf: dish.id } } as object)}
        onPress={() => updateRecords({ feelingOpen: dish.id })}
        accessibilityRole="button"
        accessibilityLabel={[label, copy.dish.feeling, word]
          .filter(Boolean)
          .join('、')}
        accessibilityHint={copy.dish.feelingHint}
        style={({ pressed }) => ({
          minHeight: feelingLineHeight,
          paddingTop: s('space1'),
          flexDirection: 'row',
          alignItems: 'flex-start',
          opacity: pressed ? 0.6 : 1,
        })}
      >
        <View
          style={{
            // The same height for both words, so that they stand on one line side by side.
            height:
              textStyles.nameSmall.lineHeight *
              tokenScale(textStyles.nameSmall, textSize),
            flexDirection: 'row',
            alignItems: 'center',
            gap: 3,
          }}
        >
          <Text
            variant={word ? 'nameSmall' : 'footnote'}
            color={word ? 'ink' : 'inkSecondary'}
          >
            {word ?? copy.dish.feeling}
          </Text>
          <Icon name="down" size={12} color="inkSecondary" />
        </View>
      </Pressable>
      {feelingOpen === dish.id ? (
        <Overlay>
          <FeelingPanel dish={dish} line={line} onChoose={choose} />
        </Overlay>
      ) : null}
    </>
  )
}
