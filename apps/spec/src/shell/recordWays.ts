import { copy } from '@honome/copy'
import type { MenuItem } from '../components/Menu'

/**
 * The ways to record a dish, in one order wherever one is chosen: the ＋ of the strip, and 品を足す
 * (recording.md "画面のつながり"). 写真を選択 (stage 8) joins them over 写真を撮る as it is made.
 * @param ways - What each does. 写真を撮る is left out of a meal that is over: the camera records now.
 * @returns The items of the menu, 写真を撮る last.
 */
export function recordWays({
  onWrite,
  onShoot,
}: {
  readonly onWrite: () => void
  readonly onShoot?: () => void
}): readonly MenuItem[] {
  return [
    {
      label: copy.record.noPhoto,
      icon: 'edit',
      testID: 'menu-no-photo',
      onPress: onWrite,
    },
    ...(onShoot
      ? [
          {
            label: copy.record.shoot,
            icon: 'camera' as const,
            testID: 'menu-shoot',
            onPress: onShoot,
          },
        ]
      : []),
  ]
}
