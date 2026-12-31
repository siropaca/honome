import { space } from '@honome/design'
import { View } from 'react-native'
import { Glass } from './Glass'
import { Icon } from './Icon'

/** Size of the mark, and of its lens. */
const markSize = 28
const lensSize = 16

/** The same on a print too small for it. */
const smallMark = { size: 18, lens: 11 } as const

/**
 * The mark of a photo that opens large when pressed, at its bottom right (patterns.md "記号"). It
 * is no button of its own: the whole photo takes the press.
 */
export function ZoomMark({ small = false }: { readonly small?: boolean }) {
  const size = small ? smallMark.size : markSize
  const inset = small ? 3 : space.space2
  return (
    <View
      pointerEvents="none"
      style={{
        position: 'absolute',
        right: inset,
        bottom: inset,
      }}
    >
      <Glass
        style={{
          width: size,
          height: size,
          borderRadius: size / 2,
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        <Icon name="zoom" size={small ? smallMark.lens : lensSize} />
      </Glass>
    </View>
  )
}
