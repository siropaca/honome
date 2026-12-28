import { copy } from '@honome/copy'
import { screenMargin, textStyles, withAlpha } from '@honome/design'
import { type RefObject, useEffect, useRef, useState } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import { useAnchor } from '../../components/anchor'
import { useFocusOnOpen } from '../../components/Behind'
import { controlMaxWidth } from '../../components/Buttons'
import {
  FeelingStamps,
  feelingHead,
  stampHeight,
} from '../../components/FeelingStamps'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { type Dish, updateRecords } from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'

/** The panel's own margin, and its corner. */
const inset = 12
const corner = 14

/** A second press this soon is of the finger that opened it, not of a word. */
const settleMs = 300

/** Marks the line of a dish's 好み, so that a press on another one while this is open finds it. */
const feelingLine = 'data-feeling-of'

/**
 * The dish whose 好み line is under a point of the page.
 * @param x - From the window's left edge.
 * @param y - From its top edge.
 * @returns The dish's id, or null.
 */
function lineAt(x: number, y: number): string | null {
  for (const element of document.elementsFromPoint(x, y)) {
    const line = element.closest(`[${feelingLine}]`)
    if (line) return line.getAttribute(feelingLine)
  }
  return null
}

/**
 * The four words opened over a dish's own 好み line, as wide as the two dishes of its row: under
 * the name, over the row below, or over the name where the screen ends. A press on another
 * dish's 好み moves it there at once; a press anywhere else closes it.
 */
export function FeelingPanel({
  dish,
  line,
  onChoose,
  onDecline,
}: {
  readonly dish: Dish
  readonly line: RefObject<ViewInstance | null>
  readonly onChoose: (feeling: Dish['feeling']) => void
  readonly onDecline: () => void
}) {
  const screen = useScreen()
  const { colors, textSize } = useTheme()
  const { layer, box } = useAnchor(line)
  const panel = useFocusOnOpen()
  const openedAt = useRef(Date.now())
  // Asked until it closes: the words over it do not change under the finger that answers.
  const [asked] = useState(dish.feeling === undefined)
  // Closed, it hands the focus back to the line it was opened from.
  useEffect(() => {
    const from = line.current
    return () => from?.focus()
  }, [line])
  const page = bookPages(screen)?.right ?? {
    left: 0,
    width: contentWidth(screen),
  }
  const width =
    Math.min(page.width - screenMargin * 2, controlMaxWidth) + inset * 2
  const height =
    feelingHead +
    stampHeight(tokenScale(textStyles.nameSmall, textSize)) +
    inset
  const floor = screen.height - Math.max(screen.bottom, inset) - height
  return (
    <View
      ref={layer}
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 45,
      }}
    >
      <Pressable
        onPress={(event) => {
          const { clientX, clientY } =
            event.nativeEvent as unknown as MouseEvent
          updateRecords({ feelingOpen: lineAt(clientX, clientY) })
        }}
        tabIndex={-1}
        style={{ position: 'absolute', top: 0, right: 0, bottom: 0, left: 0 }}
      />
      {box ? (
        <View
          ref={panel}
          tabIndex={-1}
          {...({
            onKeyDown: (event: KeyboardEvent) => {
              if (event.key === 'Escape') updateRecords({ feelingOpen: null })
            },
          } as object)}
          style={{
            outlineWidth: 0,
            position: 'absolute',
            left: page.left + (page.width - width) / 2,
            width,
            top: Math.min(box.top, floor),
            height,
            paddingHorizontal: inset,
            borderRadius: corner,
            backgroundColor: colors.paper,
            boxShadow: `0 0 0 0.75px ${withAlpha(colors.ink, 0.14)}, 0 8px 26px rgba(0, 0, 0, 0.22)`,
          }}
        >
          <FeelingStamps
            feeling={dish.feeling}
            question={
              asked
                ? {
                    about: dish.name ?? copy.dish.feelingAskThis,
                    ask: copy.dish.feelingAskAfter,
                  }
                : undefined
            }
            onChoose={(feeling) => {
              if (Date.now() - openedAt.current > settleMs) onChoose(feeling)
            }}
            declined={dish.declined}
            onDecline={() => {
              if (Date.now() - openedAt.current > settleMs) onDecline()
            }}
          />
        </View>
      ) : null}
    </View>
  )
}
