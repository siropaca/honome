import { space } from '@honome/design'
import { View } from 'react-native'
import { Glass } from './Glass'
import { Icon } from './Icon'

/** Size of the mark, and of its lens. */
const markSize = 28
const lensSize = 16

/**
 * The mark of a photo that opens large when pressed, at its bottom right (patterns.md "記号"). It
 * is no button of its own: the whole photo takes the press.
 */
export function ZoomMark() {
  return (
    <View
      pointerEvents="none"
      style={{
        position: 'absolute',
        right: space.space2,
        bottom: space.space2,
      }}
    >
      <Glass
        style={{
          width: markSize,
          height: markSize,
          borderRadius: markSize / 2,
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        <Icon name="zoom" size={lensSize} />
      </Glass>
    </View>
  )
}
