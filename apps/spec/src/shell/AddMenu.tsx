import { copy } from '@honome/copy'
import { Menu } from '../components/Menu'
import { useScreen } from '../frame/screen'
import { stripFrame } from './barLayout'

/** Between the strip and the menu over it. */
const menuGap = 8

/**
 * The menu of the gold ＋, opening upward from it, 写真を撮る nearest (recording.md). 写真を選択
 * (stage 8) joins it over 写真を撮る as it is made; the way in does not change meanwhile
 * (作り手の判断、2026-12-24).
 */
export function AddMenu({
  onShoot,
  onWrite,
  onClose,
}: {
  readonly onShoot: () => void
  readonly onWrite: () => void
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const strip = stripFrame(screen)
  return (
    <Menu
      items={[
        {
          label: copy.record.noPhoto,
          icon: 'edit',
          testID: 'menu-no-photo',
          onPress: onWrite,
        },
        {
          label: copy.record.shoot,
          icon: 'camera',
          testID: 'menu-shoot',
          onPress: onShoot,
        },
      ]}
      at={{
        bottom: strip.bottom + strip.height + menuGap,
        right: screen.width - strip.left - strip.width,
      }}
      onClose={onClose}
    />
  )
}
