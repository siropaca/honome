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
 * The two lines under a photo after when it was taken: its name, and its 好み. In the place of
 * what is not there yet stands what pressing it does (名前を追加, 好みを付ける), in the letters of
 * the controls and not of what was recorded, so that neither is taken for a name or for 好き
 * (作り手の指摘、2026-12-27); a dish with neither is of the same height as one with both. Pressing
 * the name opens the card to write it; pressing the 好み opens the four words there.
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
        accessibilityLabel={`${label}、${dish.name ?? copy.dish.nameAdd}`}
        accessibilityHint={copy.dish.nameHint}
        // It takes a press on the line of the time over it too (HIG: 44pt).
        style={({ pressed }) => ({
          marginTop: -nameReach,
          paddingTop: nameReach,
          opacity: pressed ? 0.6 : 1,
        })}
      >
        {dish.name ? (
          <Text variant="name" numberOfLines={2} style={{ fontWeight: '600' }}>
            {dish.name}
          </Text>
        ) : (
          <View
            style={{
              height:
                textStyles.name.lineHeight *
                tokenScale(textStyles.name, textSize),
              justifyContent: 'center',
            }}
          >
            <Text variant="footnote" color="inkSecondary">
              {copy.dish.nameAdd}
            </Text>
          </View>
        )}
      </Pressable>
      <Pressable
        ref={line}
        {...({ dataSet: { feelingOf: dish.id } } as object)}
        onPress={() => updateRecords({ feelingOpen: dish.id })}
        accessibilityRole="button"
        accessibilityLabel={[
          label,
          ...(word ? [copy.dish.feeling, word] : [copy.dish.feelingAdd]),
        ].join('、')}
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
            {word ?? copy.dish.feelingAdd}
          </Text>
          {word ? <Icon name="down" size={12} color="inkSecondary" /> : null}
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
