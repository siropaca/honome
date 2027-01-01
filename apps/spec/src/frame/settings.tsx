import { usePathname } from 'expo-router'
import {
  createContext,
  type ReactNode,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react'
import { Platform } from 'react-native'
import { isTextSize, type TextSize } from '../theme/textSize'
import { type DeviceKey, defaultDevice, isDeviceKey } from './devices'

/** Light or dark paper, or the OS setting. */
export type ThemeChoice = 'auto' | 'light' | 'dark'

/** An iOS text size, or the OS setting. */
export type TextChoice = 'auto' | TextSize

/**
 * Where the name of a dish without a photo is written: once, on its slip alone, or both there and
 * right under it, as under a photo. The second is kept only to compare the two in stage 7.
 */
export type SlipChoice = 'once' | 'both'

/**
 * How the mock is shown: on which screen, on which paper, at which text size, with the paper's
 * grain or without, and what is still to be decided. Each is a URL parameter, so a pattern opens from one URL
 * (`/library?device=se&theme=dark&text=xxxl&grain=0`).
 */
export interface MockSettings {
  readonly device: DeviceKey
  readonly theme: ThemeChoice
  readonly text: TextChoice
  readonly grain: boolean
  readonly slip: SlipChoice
}

/** What the mock shows with no parameters. */
export const defaultSettings: MockSettings = {
  device: defaultDevice,
  theme: 'auto',
  text: 'auto',
  grain: true,
  slip: 'once',
}

/** The URL parameters, in the order they are written. */
const paramNames = ['device', 'theme', 'text', 'grain', 'slip'] as const

/**
 * Reads the settings from a query string. Unknown values fall back to the defaults.
 * @param search - The query string (with or without the leading ?).
 * @returns The settings.
 */
export function settingsFromQuery(search: string): MockSettings {
  const q = new URLSearchParams(search)
  const device = q.get('device') ?? ''
  const theme = q.get('theme') ?? ''
  const text = q.get('text') ?? ''
  return {
    device: isDeviceKey(device) ? device : defaultSettings.device,
    theme: theme === 'light' || theme === 'dark' ? theme : 'auto',
    text: isTextSize(text) ? text : 'auto',
    grain: q.get('grain') !== '0',
    slip: q.get('slip') === 'both' ? 'both' : 'once',
  }
}

/**
 * Writes the settings into a query string, keeping other parameters. Defaults are left out, so
 * the plain URL stays plain.
 * @param settings - The settings.
 * @param search - The current query string, whose other parameters are kept.
 * @returns The query string, with its ? (empty when nothing is set).
 */
export function queryOfSettings(settings: MockSettings, search = ''): string {
  const q = new URLSearchParams(search)
  for (const name of paramNames) q.delete(name)
  if (settings.device !== defaultSettings.device)
    q.set('device', settings.device)
  if (settings.theme !== 'auto') q.set('theme', settings.theme)
  if (settings.text !== 'auto') q.set('text', settings.text)
  if (!settings.grain) q.set('grain', '0')
  if (settings.slip !== defaultSettings.slip) q.set('slip', settings.slip)
  const out = q.toString()
  return out ? `?${out}` : ''
}

/** The settings and a way to change them. */
interface SettingsValue {
  readonly settings: MockSettings
  readonly update: (patch: Partial<MockSettings>) => void
}

const SettingsContext = createContext<SettingsValue | null>(null)

/**
 * The settings the page was opened with: the URL's parameters on web, the defaults elsewhere.
 * @returns The settings.
 */
function initialSettings(): MockSettings {
  if (Platform.OS !== 'web' || typeof window === 'undefined')
    return defaultSettings
  return settingsFromQuery(window.location.search)
}

/**
 * Holds the settings for the whole mock. They are read from the URL once, when the page opens,
 * and then live here: moving between tabs does not lose them, and changing them does not move
 * away from the tab.
 */
export function MockSettingsProvider({
  children,
}: {
  readonly children: ReactNode
}) {
  const [settings, setSettings] = useState(initialSettings)
  const update = useCallback(
    (patch: Partial<MockSettings>) =>
      setSettings((prev) => ({ ...prev, ...patch })),
    [],
  )
  const value = useMemo(() => ({ settings, update }), [settings, update])
  return (
    <SettingsContext.Provider value={value}>
      {children}
    </SettingsContext.Provider>
  )
}

/**
 * Reads the settings.
 * @returns The settings and update.
 */
export function useMockSettings(): SettingsValue {
  const value = useContext(SettingsContext)
  if (!value) throw new Error('useMockSettings needs a MockSettingsProvider')
  return value
}

/**
 * Keeps the settings in the address bar on web, so the URL always opens what is on the screen.
 * The router writes its own URL when the tab changes; the parameters are put back after it.
 * The history entry's own state is kept, so the router's back and forward still work.
 */
export function useSettingsInUrl(): void {
  const { settings } = useMockSettings()
  const pathname = usePathname()
  // biome-ignore lint/correctness/useExhaustiveDependencies: the pathname is what the router rewrote
  useEffect(() => {
    if (Platform.OS !== 'web' || typeof window === 'undefined') return
    // After the router's own update of the URL, which runs in its effects.
    const timer = setTimeout(() => {
      const { location, history } = window
      const search = queryOfSettings(settings, location.search)
      if (search === location.search) return
      history.replaceState(
        history.state,
        '',
        `${location.pathname}${search}${location.hash}`,
      )
    }, 0)
    return () => clearTimeout(timer)
  }, [settings, pathname])
}
