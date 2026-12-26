import { useState } from 'react'
import { type ScrollViewProps, View } from 'react-native'
import { useTheme } from '../theme/theme'

/** Height the words fade over, about a line. */
const fadeHeight = 28

/** How much may be left under the end before it counts as more to see. */
const slack = 6

/**
 * Whether a scroll view has more under its lower end, to say so (MoreBelow).
 * @returns Whether it has, and what the scroll view is given to tell.
 */
export function useMoreBelow(): {
  readonly more: boolean
  readonly watch: Required<
    Pick<ScrollViewProps, 'onScroll' | 'onLayout' | 'onContentSizeChange'>
  >
} {
  const [at, setAt] = useState({ offset: 0, height: 0, content: 0 })
  return {
    more: at.height > 0 && at.content - at.offset - at.height > slack,
    watch: {
      onScroll: (event) => {
        const offset = event.nativeEvent.contentOffset.y
        setAt((now) => ({ ...now, offset }))
      },
      onLayout: (event) => {
        const { height } = event.nativeEvent.layout
        setAt((now) => ({ ...now, height }))
      },
      onContentSizeChange: (_, content) =>
        setAt((now) => ({ ...now, content })),
    },
  }
}

/** The last line faded into the paper, over the lower end of what scrolls. */
export function MoreBelow() {
  const { colors } = useTheme()
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={[
        {
          position: 'absolute',
          left: 0,
          right: 0,
          bottom: 0,
          height: fadeHeight,
        },
        {
          backgroundImage: `linear-gradient(to bottom, ${colors.paper}00, ${colors.paper})`,
        } as object,
      ]}
    />
  )
}
