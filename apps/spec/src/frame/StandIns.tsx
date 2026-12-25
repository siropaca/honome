import { Text as RNText, View } from 'react-native'
import Svg, { Path, Rect } from 'react-native-svg'
import { useRecords } from '../mock/records'
import { fontOf, useTheme } from '../theme/theme'
import type { DeviceModel } from './devices'

/**
 * Stand-ins for what the OS draws over the app (the status bar, the Dynamic Island, the home
 * indicator), so a shot looks like the phone's screen. They are drawn only where the mock stands
 * in for a device (the desk view, the shots, the gallery); a phone's browser draws its own. They
 * keep their size whatever the text size, as the OS's do.
 */

/** A top safe area below this holds a slim status row, without the Dynamic Island's height. */
const slimStatusMax = 40

/** The time, in the system font at a fixed size. */
function Time({ ink, size }: { readonly ink: string; readonly size: number }) {
  const { platform } = useTheme()
  const { clock } = useRecords()
  return (
    <RNText
      allowFontScaling={false}
      style={{
        ...fontOf('sans', platform),
        fontSize: size,
        fontWeight: '600',
        color: ink,
        fontVariant: ['tabular-nums'],
      }}
    >
      {clock}
    </RNText>
  )
}

/** The battery, at x in its parent drawing. */
function Battery({ ink, x }: { readonly ink: string; readonly x: number }) {
  return (
    <>
      <Rect
        x={x + 0.5}
        y={0.5}
        width={23}
        height={12}
        rx={3.5}
        fill="none"
        stroke={ink}
        strokeOpacity={0.4}
      />
      <Rect x={x + 2} y={2} width={17} height={9} rx={2} fill={ink} />
      <Path
        d={`M${x + 25} 4.5v4c.8-.3 1.3-1.1 1.3-2s-.5-1.7-1.3-2z`}
        fill={ink}
        fillOpacity={0.45}
      />
    </>
  )
}

/** Signal bars and Wi-Fi, at x in their parent drawing (40pt wide). */
function SignalAndWifi({
  ink,
  x,
}: {
  readonly ink: string
  readonly x: number
}) {
  return (
    <>
      <Rect x={x} y={8} width={3} height={4} rx={1} fill={ink} />
      <Rect x={x + 5} y={5.5} width={3} height={6.5} rx={1} fill={ink} />
      <Rect x={x + 10} y={3} width={3} height={9} rx={1} fill={ink} />
      <Rect x={x + 15} y={0} width={3} height={12} rx={1} fill={ink} />
      <Path
        d={`M${x + 32} 11.5 ${x + 29.6} 9a3.4 3.4 0 0 1 4.8 0zM${x + 27.4} 6.8a6.6 6.6 0 0 1 9.2 0l-1.4 1.4a4.6 4.6 0 0 0-6.4 0zM${x + 25} 4.4a10 10 0 0 1 14 0l-1.4 1.4a8 8 0 0 0-11.2 0z`}
        fill={ink}
      />
    </>
  )
}

/** Signal bars, Wi-Fi and the battery. */
function StatusIcons({ ink }: { readonly ink: string }) {
  return (
    <Svg width={76} height={13} viewBox="0 0 76 13" aria-hidden>
      <SignalAndWifi ink={ink} x={0} />
      <Battery ink={ink} x={46} />
    </Svg>
  )
}

/** Size of the Dynamic Island on the 6.1" to 6.9" iPhones. */
const island = { width: 126, height: 37, top: 11 } as const

/**
 * The status bar across the top: the time and the icons beside the Dynamic Island, a slim row
 * (the Duo's inner screen held upright), or the 20pt bar of a phone with a home button (the
 * signal and Wi-Fi at the left, the time in the middle, the battery at the right).
 * @returns Status bar.
 */
export function StatusBarStandIn({
  model,
  ink,
}: {
  readonly model: DeviceModel
  /** Color of the marks (statusBar.ts). */
  readonly ink: string
}) {
  if (model.homeButton) {
    return (
      <View
        pointerEvents="none"
        aria-hidden
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          right: 0,
          height: model.top,
          paddingHorizontal: 6,
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        <View style={{ position: 'absolute', left: 6 }}>
          <Svg width={40} height={13} viewBox="0 0 40 13" aria-hidden>
            <SignalAndWifi ink={ink} x={0} />
          </Svg>
        </View>
        <Time ink={ink} size={12} />
        <View style={{ position: 'absolute', right: 6 }}>
          <Svg width={27} height={13} viewBox="0 0 27 13" aria-hidden>
            <Battery ink={ink} x={0} />
          </Svg>
        </View>
      </View>
    )
  }
  const slim = model.top < slimStatusMax
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        right: 0,
        height: slim ? model.top : island.top * 2 + island.height,
        paddingHorizontal: slim ? 24 : 0,
        flexDirection: 'row',
        alignItems: 'center',
        justifyContent: slim ? 'space-between' : 'space-around',
      }}
    >
      <View style={{ minWidth: 76, alignItems: 'center' }}>
        <Time ink={ink} size={slim ? 14 : 17} />
      </View>
      {model.island ? (
        <View
          style={{
            width: island.width,
            height: island.height,
            borderRadius: island.height / 2,
            backgroundColor: '#000000',
          }}
        />
      ) : null}
      <StatusIcons ink={ink} />
    </View>
  )
}

/**
 * The hole of the camera at the top right of the closed Duo while its camera is on, measured on
 * the 作り手's own (2026-12-25).
 */
const cameraHole = { left: 400, top: 26, width: 38, height: 77 } as const

/**
 * The camera's hole, drawn where a photo comes under it: on the paper it is lost in the band.
 * @returns The hole.
 */
export function CameraHole() {
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        ...cameraHole,
        borderRadius: cameraHole.width / 2,
        borderWidth: 1,
        borderColor: '#2A2A2A',
        backgroundColor: '#000000',
      }}
    />
  )
}

/** Where the status sits in the side band (iPhone Duo): under the band's top corner. */
const bandStatusTop = 88

/**
 * The status in the side band (iPhone Duo, closed, and open like a book): the time and the
 * battery stacked at the top of the band.
 * @returns Status column.
 */
export function BandStatusStandIn({
  band,
  width,
  ink,
}: {
  readonly band: number
  /** Width of the screen. */
  readonly width: number
  /** Color of the marks (statusBar.ts). */
  readonly ink: string
}) {
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        top: bandStatusTop,
        left: width - band,
        width: band,
        alignItems: 'center',
        gap: 8,
      }}
    >
      <Time ink={ink} size={15} />
      <Svg width={27} height={13} viewBox="0 0 27 13" aria-hidden>
        <Battery ink={ink} x={0} />
      </Svg>
    </View>
  )
}

/**
 * The home indicator at the bottom of the screen.
 * @returns Bar.
 */
export function HomeIndicator({ ink }: { readonly ink: string }) {
  return (
    <View
      pointerEvents="none"
      aria-hidden
      style={{
        position: 'absolute',
        bottom: 8,
        left: 0,
        right: 0,
        alignItems: 'center',
        // The OS draws it over the app's sheets and alerts.
        zIndex: 90,
      }}
    >
      <View
        style={{
          width: 140,
          height: 5,
          borderRadius: 3,
          backgroundColor: ink,
          opacity: 0.9,
        }}
      />
    </View>
  )
}
