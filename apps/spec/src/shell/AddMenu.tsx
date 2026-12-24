import { copy } from '@honome/copy'
import { Menu, type MenuItem } from '../components/Menu'
import { useScreen } from '../frame/screen'
import type { AddWay } from '../mock/records'
import { stripFrame } from './barLayout'

/** Between the strip and the menu over it. */
const menuGap = 8

/**
 * The menu of the gold ＋, opening upward from it, 写真を撮る nearest (recording.md). Until
 * 写真なしで記録 (stage 7) and 写真を選択 (stage 8) are made, it either shows them pale as things to
 * come, or holds 写真を撮る alone.
 */
export function AddMenu({
  way,
  onShoot,
  onClose,
}: {
  readonly way: Exclude<AddWay, 'direct'>
  readonly onShoot: () => void
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const strip = stripFrame(screen)
  const later: readonly MenuItem[] = [
    {
      label: copy.record.noPhoto,
      icon: 'edit',
      note: copy.record.later,
      disabled: true,
    },
    {
      label: copy.record.pick,
      icon: 'photos',
      note: copy.record.later,
      disabled: true,
    },
  ]
  const shoot: MenuItem = {
    label: copy.record.shoot,
    icon: 'camera',
    onPress: onShoot,
  }
  return (
    <Menu
      items={way === 'all' ? [...later, shoot] : [shoot]}
      at={{
        bottom: strip.bottom + strip.height + menuGap,
        right: screen.width - strip.left - strip.width,
      }}
      closeLabel={copy.nav.close}
      onClose={onClose}
    />
  )
}
