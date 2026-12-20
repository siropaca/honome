import {
  type Appearance,
  type FontPlatform,
  type FontRole,
  fontFamilies,
  type Palette,
  paletteFor,
  type SpaceName,
  scaledSpace,
  space,
} from '@honome/design'
import {
  createContext,
  type ReactNode,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react'
import {
  AccessibilityInfo,
  AppState,
  PixelRatio,
  Platform,
  useColorScheme,
} from 'react-native'
import {
  defaultTextSize,
  dynamicTypeRatio,
  type TextSize,
  textSizeFromBody,
} from './textSize'

/** Everything a part needs to draw itself on the paper layer. */
export interface Theme {
  readonly appearance: Appearance
  readonly colors: Palette
  readonly textSize: TextSize
  readonly reduceMotion: boolean
  /** Lay the paper's grain under the page (a look still to be decided on the device). */
  readonly grain: boolean
  readonly platform: FontPlatform
}

const ThemeContext = createContext<Theme | null>(null)

/** Props of ThemeProvider. Leave a prop out to follow the OS. */
export interface ThemeProviderProps {
  readonly appearance?: Appearance
  readonly textSize?: TextSize
  readonly grain?: boolean
  readonly children: ReactNode
}

/**
 * Reads the text size iOS gives Safari: the size of -apple-system-body follows the user's text
 * size. Elsewhere on web (desktop browsers, the shooter) it is the default size.
 * @returns The text size.
 */
function readWebTextSize(): TextSize {
  if (typeof document === 'undefined' || typeof navigator === 'undefined')
    return defaultTextSize
  const ios =
    /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.userAgent.includes('Macintosh') && navigator.maxTouchPoints > 1)
  if (!ios) return defaultTextSize
  const probe = document.createElement('span')
  probe.style.font = '-apple-system-body'
  probe.style.position = 'absolute'
  probe.style.visibility = 'hidden'
  probe.textContent = 'あ'
  document.body.appendChild(probe)
  const size = Number.parseFloat(getComputedStyle(probe).fontSize)
  probe.remove()
  return Number.isFinite(size) ? textSizeFromBody(size) : defaultTextSize
}

/**
 * Reads the OS text size: from the font scale on iOS and Android, from Safari on web.
 * @returns The text size.
 */
function readOsTextSize(): TextSize {
  if (Platform.OS === 'web') return readWebTextSize()
  return textSizeFromBody(17 * PixelRatio.getFontScale())
}

/**
 * Follows the OS text size, read again whenever the app comes back to the front (the user may
 * have changed it in Settings or the Control Center meanwhile).
 * @returns The text size.
 */
function useOsTextSize(): TextSize {
  const [size, setSize] = useState<TextSize>(defaultTextSize)
  useEffect(() => {
    setSize(readOsTextSize())
    const sub = AppState.addEventListener('change', (state) => {
      if (state === 'active') setSize(readOsTextSize())
    })
    return () => sub.remove()
  }, [])
  return size
}

/**
 * Follows the OS setting to reduce motion (prefers-reduced-motion on web).
 * @returns True when motion should be reduced.
 */
function useReduceMotion(): boolean {
  // Read at once on web, so a screen opened with motion reduced (the shooter) never starts one.
  const [reduce, setReduce] = useState(
    () =>
      Platform.OS === 'web' &&
      typeof window !== 'undefined' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches,
  )
  useEffect(() => {
    let alive = true
    AccessibilityInfo.isReduceMotionEnabled()
      .then((v) => {
        if (alive) setReduce(v)
      })
      .catch(() => undefined)
    const sub = AccessibilityInfo.addEventListener(
      'reduceMotionChanged',
      (v: boolean) => setReduce(v),
    )
    return () => {
      alive = false
      sub.remove()
    }
  }, [])
  return reduce
}

/** Provides the theme. Leave a prop out to follow the OS. */
export function ThemeProvider(props: ThemeProviderProps) {
  const scheme = useColorScheme()
  const osTextSize = useOsTextSize()
  const reduceMotion = useReduceMotion()
  const appearance: Appearance =
    props.appearance ?? (scheme === 'dark' ? 'dark' : 'light')
  const textSize = props.textSize ?? osTextSize
  const grain = props.grain ?? true
  const value = useMemo<Theme>(
    () => ({
      appearance,
      colors: paletteFor(appearance),
      textSize,
      reduceMotion,
      grain,
      platform:
        Platform.OS === 'ios' || Platform.OS === 'android'
          ? Platform.OS
          : 'web',
    }),
    [appearance, textSize, reduceMotion, grain],
  )
  return (
    <ThemeContext.Provider value={value}>
      {props.children}
    </ThemeContext.Provider>
  )
}

/**
 * Draws its children as on the given paper, whatever the page's: words and buttons set over a
 * film stand on its dark ground on either paper (ようこそ). The text size, the motion and the grain
 * stay the page's.
 */
export function OnPaper({
  appearance,
  children,
}: {
  readonly appearance: Appearance
  readonly children: ReactNode
}) {
  const theme = useTheme()
  const value = useMemo<Theme>(
    () =>
      appearance === theme.appearance
        ? theme
        : { ...theme, appearance, colors: paletteFor(appearance) },
    [theme, appearance],
  )
  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>
}

/**
 * Reads the current theme.
 * @returns The theme from the nearest ThemeProvider.
 */
export function useTheme(): Theme {
  const theme = useContext(ThemeContext)
  if (!theme) throw new Error('useTheme needs a ThemeProvider')
  return theme
}

/**
 * Spacing that grows with the text size, so large text keeps its breathing room. How fast and
 * how far it grows is `spaceGrowth` of packages/design, which the iOS app reads too.
 * @returns A function from a spacing name (or a raw number) to points.
 */
export function useSpace(): (s: SpaceName | number) => number {
  const { textSize } = useTheme()
  const bodyRatio = dynamicTypeRatio('body', textSize)
  return (s) => scaledSpace(typeof s === 'number' ? s : space[s], bodyRatio)
}

/**
 * Resolves a font role to the family and weight for the current platform.
 * @param role - Font role from the type scale.
 * @param platform - Current platform.
 * @returns Style fields for a Text.
 */
export function fontOf(
  role: FontRole,
  platform: FontPlatform,
): { fontFamily?: string; fontWeight?: '400' | '500' | '600' } {
  const fontFamily = fontFamilies[platform][role]
  if (platform !== 'web') return fontFamily ? { fontFamily } : {}
  if (role === 'minchoBold' || role === 'latinBold')
    return { fontFamily, fontWeight: '600' }
  return fontFamily ? { fontFamily, fontWeight: '400' } : {}
}
