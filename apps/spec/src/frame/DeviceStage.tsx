import { type ReactNode, useEffect, useState } from 'react'
import { Platform, useWindowDimensions, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { PaperGrain } from '../components/PaperGrain'
import { useTheme } from '../theme/theme'
import { DeskToolbar } from './DeskToolbar'
import { type DeviceModel, devices } from './devices'
import {
  BandStatusStandIn,
  CameraHole,
  HomeIndicator,
  StatusBarStandIn,
} from './StandIns'
import { ScreenContext, type ScreenLayout } from './screen'
import { useMockSettings, useSettingsInUrl } from './settings'
import {
  StatusBarStyleProvider,
  statusInk,
  useHomeIndicatorStyleValue,
  useStatusBarStyleValue,
} from './statusBar'

/**
 * How the mock is put on the page.
 * - fit: the window is the device's size (the shooter, a gallery tile): the screen fills it.
 * - contain: the window is the device's size turned on its side (the shooter has no landscape
 *   size for the Duo opened like a book): the screen is scaled down to fit, in the middle.
 * - phone: a phone's own browser: the browser's size and safe areas, no frame.
 * - desk: a computer's browser: the device's frame, with the switches beside it.
 */
type StageMode = 'fit' | 'contain' | 'phone' | 'desk'

/** Two sizes this close are the same (rounding of the browser's size). */
const sizeTolerance = 1

/** Least room at the top of a phone's browser tab, which has no status bar under its own bar. */
const browserTopMin = 12

/** A phone's browser at least this wide and lying on its side gets the side band (Duo, open). */
const bookMinWidth = 900

/** Width of the side band where the OS puts the bars. */
const sideBandWidth = 84

/** Room around the frame in the desk view. */
const deskMargin = 24

/** A window at least this wide puts the switches in a column at its left. */
const sideToolbarMinWidth = 760

/**
 * Whether the primary pointer is a finger (a phone or a tablet).
 * @returns True on a touch screen.
 */
function useCoarsePointer(): boolean {
  const [coarse, setCoarse] = useState(false)
  useEffect(() => {
    if (Platform.OS !== 'web') {
      setCoarse(true)
      return
    }
    const query = window.matchMedia('(pointer: coarse)')
    setCoarse(query.matches)
    const onChange = (e: MediaQueryListEvent) => setCoarse(e.matches)
    query.addEventListener('change', onChange)
    return () => query.removeEventListener('change', onChange)
  }, [])
  return coarse
}

/**
 * Chooses how to put the mock on the page (see StageMode).
 * @param win - The window's size.
 * @param insetsZero - The browser reports no safe areas (not a phone's home-screen app).
 * @param model - The device asked for.
 * @param coarse - The primary pointer is a finger.
 * @returns The mode.
 */
function stageModeOf(
  win: { readonly width: number; readonly height: number },
  insetsZero: boolean,
  model: DeviceModel,
  coarse: boolean,
): StageMode {
  const near = (a: number, b: number) => Math.abs(a - b) <= sizeTolerance
  if (
    insetsZero &&
    near(win.width, model.width) &&
    near(win.height, model.height)
  )
    return 'fit'
  if (
    insetsZero &&
    near(win.width, model.height) &&
    near(win.height, model.width)
  )
    return 'contain'
  return coarse ? 'phone' : 'desk'
}

/**
 * The device's screen as a layout.
 * @param model - The device.
 * @returns The screen.
 */
function layoutOf(model: DeviceModel): ScreenLayout {
  return {
    width: model.width,
    height: model.height,
    top: model.top,
    bottom: model.bottom,
    band: model.band,
    fold: model.fold,
  }
}

/**
 * One screen of the app: the paper and its grain, the app, and (standing in for a device) the
 * status bar and the home indicator the OS would draw over it.
 * @returns The screen.
 */
function DeviceScreen({
  layout,
  model,
  radius = 0,
  children,
}: {
  readonly layout: ScreenLayout
  /** The device stood in for; leave out in a phone's browser, which draws its own bars. */
  readonly model?: DeviceModel
  readonly radius?: number
  readonly children: ReactNode
}) {
  const { colors } = useTheme()
  const style = useStatusBarStyleValue()
  const ink = statusInk(style, colors.ink)
  const homeInk = statusInk(useHomeIndicatorStyleValue(), colors.ink)
  return (
    <ScreenContext.Provider value={layout}>
      <View
        style={{
          width: layout.width,
          height: layout.height,
          borderRadius: radius,
          overflow: 'hidden',
          backgroundColor: colors.paper,
          isolation: 'isolate',
        }}
      >
        <PaperGrain />
        {children}
        {model && style !== 'hidden' ? (
          model.band ? (
            <BandStatusStandIn
              band={model.band}
              width={model.width}
              ink={ink}
            />
          ) : (
            <StatusBarStandIn model={model} ink={ink} />
          )
        ) : null}
        {model?.band && !model.fold && style === 'hidden' ? (
          <CameraHole />
        ) : null}
        {model && !model.homeButton ? <HomeIndicator ink={homeInk} /> : null}
      </View>
    </ScreenContext.Provider>
  )
}

/**
 * A device's screen scaled down to fit a box, in its middle, with the frame's shadow.
 * @returns The scaled screen.
 */
function ScaledScreen({
  model,
  box,
  children,
}: {
  readonly model: DeviceModel
  readonly box: { readonly width: number; readonly height: number }
  readonly children: ReactNode
}) {
  const { appearance } = useTheme()
  const scale = Math.min(1, box.width / model.width, box.height / model.height)
  return (
    <View
      style={{
        width: model.width * scale,
        height: model.height * scale,
        borderRadius: model.radius * scale,
        boxShadow:
          appearance === 'light'
            ? '0 0 0 1px rgba(22,19,15,0.10), 0 24px 56px rgba(22,19,15,0.18), 0 4px 10px rgba(22,19,15,0.06)'
            : '0 0 0 1px rgba(255,255,255,0.10), 0 24px 56px rgba(0,0,0,0.5)',
      }}
    >
      <View
        style={{
          width: model.width,
          height: model.height,
          transform: [{ scale }],
          transformOrigin: 'top left',
        }}
      >
        <DeviceScreen
          layout={layoutOf(model)}
          model={model}
          radius={model.radius}
        >
          {children}
        </DeviceScreen>
      </View>
    </View>
  )
}

/** The ground around the frame: a shade darker than the paper. */
function useBackdrop(): string {
  const { appearance } = useTheme()
  return appearance === 'light' ? '#E4DED3' : '#0B0A08'
}

/**
 * Puts the app on the page as a device's screen (see StageMode), and keeps the settings in the
 * URL. Everything inside reads the screen it is on from useScreen(), and may ask for the color
 * of the OS's marks over it (useStatusBarStyle).
 */
export function DeviceStage({ children }: { readonly children: ReactNode }) {
  return (
    <StatusBarStyleProvider>
      <Stage>{children}</Stage>
    </StatusBarStyleProvider>
  )
}

/** The stage itself (see DeviceStage). */
function Stage({ children }: { readonly children: ReactNode }) {
  useSettingsInUrl()
  const { settings } = useMockSettings()
  const win = useWindowDimensions()
  const insets = useSafeAreaInsets()
  const coarse = useCoarsePointer()
  const backdrop = useBackdrop()
  const model: DeviceModel = devices[settings.device]
  const insetsZero = insets.top === 0 && insets.bottom === 0
  const mode = stageModeOf(win, insetsZero, model, coarse)

  if (mode === 'fit')
    return (
      <DeviceScreen layout={layoutOf(model)} model={model}>
        {children}
      </DeviceScreen>
    )

  if (mode === 'phone') {
    const book = win.width >= bookMinWidth && win.width > win.height
    const layout: ScreenLayout = {
      width: win.width,
      height: win.height,
      top: Math.max(insets.top, browserTopMin),
      bottom: insets.bottom,
      band: book ? sideBandWidth : undefined,
    }
    return <DeviceScreen layout={layout}>{children}</DeviceScreen>
  }

  if (mode === 'contain')
    return (
      <View
        style={{
          flex: 1,
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: backdrop,
        }}
      >
        <ScaledScreen model={model} box={win}>
          {children}
        </ScaledScreen>
      </View>
    )

  const side = win.width >= sideToolbarMinWidth
  return (
    <DeskView side={side} backdrop={backdrop} model={model}>
      {children}
    </DeskView>
  )
}

/**
 * The desk view: the switches, and the device's frame scaled to the room that is left.
 * @returns The desk view.
 */
function DeskView({
  side,
  backdrop,
  model,
  children,
}: {
  readonly side: boolean
  readonly backdrop: string
  readonly model: DeviceModel
  readonly children: ReactNode
}) {
  const [room, setRoom] = useState({ width: 0, height: 0 })
  return (
    <View
      style={{
        flex: 1,
        flexDirection: side ? 'row' : 'column',
        backgroundColor: backdrop,
      }}
    >
      <DeskToolbar side={side} />
      <View
        style={{ flex: 1, alignItems: 'center', justifyContent: 'center' }}
        onLayout={(e) => {
          const { width, height } = e.nativeEvent.layout
          setRoom({
            width: Math.max(0, width - deskMargin * 2),
            height: Math.max(0, height - deskMargin * 2),
          })
        }}
      >
        {room.width > 0 ? (
          <ScaledScreen model={model} box={room}>
            {children}
          </ScaledScreen>
        ) : null}
      </View>
    </View>
  )
}
