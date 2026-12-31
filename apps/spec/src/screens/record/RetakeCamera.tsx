import { copy } from '@honome/copy'
import { screenMargin } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { useRef, useState } from 'react'
import { Animated, View } from 'react-native'
import { navInset } from '../../components/NavButtons'
import { Overlay } from '../../components/Overlay'
import { PhotoFill } from '../../components/Print'
import { RoundButton } from '../../components/RoundButton'
import { useSheetMotion } from '../../components/sheetMotion'
import { useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import { photoInSight, updateRecords, useRecords } from '../../mock/records'
import { OnPaper, useTheme } from '../../theme/theme'
import { Blink } from './CaptureScreen'
import { captureLayout } from './captureLayout'
import { FinderMessage, OutsideShade, Shutter } from './captureParts'

/** The camera's view and its buttons, on the dark paper. */
function Finder({
  onShot,
  onClose,
}: {
  readonly onShot: (photo: SamplePhoto) => void
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const { colors } = useTheme()
  const state = useRecords()
  const { permissions, storageFull } = state
  const layout = captureLayout(screen)
  const [flash, setFlash] = useState(false)
  const [shot, setShot] = useState<SamplePhoto>()
  const { up, travel, leave } = useSheetMotion(onClose)
  const taken = useRef(false)
  const denied = permissions.camera === 'denied'
  const blocked = denied || storageFull
  const ready = permissions.camera === 'allowed' && !storageFull

  /** Takes the photo and goes back to the card, which shows it already. */
  function shoot(): void {
    if (taken.current) return
    taken.current = true
    const photo = photoInSight(state)
    setShot(photo)
    updateRecords({ taken: state.taken + 1 })
    onShot(photo)
    leave()
  }

  return (
    <Animated.View
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 48,
        overflow: 'hidden',
        backgroundColor: colors.paper,
        opacity: travel ? 1 : up,
        transform: travel ? [travel] : [],
      }}
    >
      <View
        style={{
          position: 'absolute',
          ...layout.finder,
          overflow: 'hidden',
          backgroundColor: colors.surface,
        }}
      >
        {ready || shot ? (
          <PhotoFill
            photo={shot ?? photoInSight(state)}
            style={{ width: '100%', height: '100%' }}
          />
        ) : null}
        {shot ? <Blink /> : null}
        {blocked ? null : <OutsideShade layout={layout} />}
      </View>
      {blocked ? (
        <FinderMessage
          layout={layout}
          title={denied ? copy.camera.denied : copy.camera.full}
          note={denied ? copy.camera.deniedNote : copy.camera.fullNote}
          action={denied ? copy.camera.openSettings : copy.camera.retry}
          onAction={() =>
            updateRecords(
              denied
                ? { permissions: { ...permissions, camera: 'allowed' } }
                : { storageFull: false },
            )
          }
        />
      ) : null}
      <View
        pointerEvents="box-none"
        style={{
          position: 'absolute',
          top: layout.bar.top,
          left: layout.bar.left,
          width: layout.bar.width,
          minHeight: 52,
          paddingLeft: navInset,
          paddingRight: navInset + layout.aside,
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-between',
        }}
      >
        <RoundButton icon="close" onPress={() => leave()} />
        <RoundButton
          icon={flash ? 'flash' : 'flashOff'}
          on={flash}
          onPress={() => setFlash((on) => !on)}
        />
      </View>
      <View
        pointerEvents="box-none"
        style={{
          position: 'absolute',
          left: layout.answers.left,
          width: layout.answers.width,
          bottom: layout.shutterFoot,
          paddingHorizontal: screenMargin,
          alignItems: 'center',
        }}
      >
        <Shutter size={layout.shutter} disabled={!ready} onPress={shoot} />
      </View>
    </Animated.View>
  )
}

/**
 * The camera to take a dish's photo again, over its card: the camera of the record without the
 * meal and the place, which stay as they are. The shot goes straight back to the card, where it
 * can still be left (×) or taken once more.
 */
export function RetakeCamera(props: {
  readonly onShot: (photo: SamplePhoto) => void
  readonly onClose: () => void
}) {
  const { clockHidden } = captureLayout(useScreen())
  useStatusBarStyle(clockHidden ? 'hidden' : 'lightContent')
  return (
    <Overlay>
      <OnPaper appearance="dark">
        <Finder {...props} />
      </OnPaper>
    </Overlay>
  )
}
