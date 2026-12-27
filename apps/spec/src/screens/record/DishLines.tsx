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

/**
 * The two lines under a photo after when it was taken: its name, and its 好み. The name is only
 * read here, 名前なし in the same letters while there is none, and written from 編集する of the 「…」;
 * the 好み opens the four words where it stands, so it carries the ⌄ chosen or not, and while none
 * is chosen says 好みを付ける in the letters of the controls, not to be taken for 好き (作り手の指摘、
 * 2026-12-27). A dish with neither is of the same height as one with both.
 */
export function DishLines({ dish }: { readonly dish: Dish }) {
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
      <Text variant="name" numberOfLines={2} style={{ fontWeight: '600' }}>
        {dish.name || copy.dish.unnamed}
      </Text>
      <Pressable
        role="button"
        ref={line}
        {...({ dataSet: { feelingOf: dish.id } } as object)}
        onPress={() => updateRecords({ feelingOpen: dish.id })}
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
