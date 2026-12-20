import {
  createContext,
  type ReactNode,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react'

/**
 * The color of the OS's marks over the screen (the status bar, the home indicator), as iOS
 * lets a screen ask for: following the paper, dark marks for a light ground, or light marks for
 * a dark ground (a photo, the home screen's wallpaper).
 */
export type StatusBarStyle = 'auto' | 'darkContent' | 'lightContent'

/**
 * The style asked for, and the way to ask for one; and the home indicator's, when it is told
 * apart from the status bar's (null: the same).
 */
interface StatusBarStyleState {
  readonly style: StatusBarStyle
  readonly setStyle: (style: StatusBarStyle) => void
  readonly home: StatusBarStyle | null
  readonly setHome: (style: StatusBarStyle | null) => void
}

const StatusBarStyleContext = createContext<StatusBarStyleState>({
  style: 'auto',
  setStyle: () => {},
  home: null,
  setHome: () => {},
})

/** Holds the style the screen on top asks for, for the stand-ins of the OS's marks. */
export function StatusBarStyleProvider({
  children,
}: {
  readonly children: ReactNode
}) {
  const [style, setStyle] = useState<StatusBarStyle>('auto')
  const [home, setHome] = useState<StatusBarStyle | null>(null)
  const value = useMemo(
    () => ({ style, setStyle, home, setHome }),
    [style, home],
  )
  return (
    <StatusBarStyleContext.Provider value={value}>
      {children}
    </StatusBarStyleContext.Provider>
  )
}

/**
 * The style the screen on top asks for.
 * @returns The style.
 */
export function useStatusBarStyleValue(): StatusBarStyle {
  return useContext(StatusBarStyleContext).style
}

/**
 * Asks for a style while the calling screen is shown; leaving it goes back to following the
 * paper.
 * @param style - The style to ask for.
 */
export function useStatusBarStyle(style: StatusBarStyle): void {
  const { setStyle } = useContext(StatusBarStyleContext)
  useEffect(() => {
    setStyle(style)
    return () => setStyle('auto')
  }, [setStyle, style])
}

/**
 * The style the home indicator is drawn in: its own, when the screen on top tells it apart, or
 * the status bar's.
 * @returns The style.
 */
export function useHomeIndicatorStyleValue(): StatusBarStyle {
  const { style, home } = useContext(StatusBarStyleContext)
  return home ?? style
}

/**
 * Tells the home indicator apart from the status bar while the calling screen is shown: iOS
 * draws it to read on whatever is under it, so a screen whose foot is on another ground than
 * its top (ようこそ, as the launch screen's paper is drawn away) tells it what is there.
 * Leaving it, the home indicator follows the status bar again.
 * @param style - The style, or null for the status bar's.
 */
export function useHomeIndicatorStyle(style: StatusBarStyle | null): void {
  const { setHome } = useContext(StatusBarStyleContext)
  useEffect(() => {
    setHome(style)
    return () => setHome(null)
  }, [setHome, style])
}

/**
 * The color to draw the OS's marks in.
 * @param style - The style asked for.
 * @param ink - The paper's ink, for 'auto'.
 * @returns The color.
 */
export function statusInk(style: StatusBarStyle, ink: string): string {
  if (style === 'darkContent') return '#000000'
  if (style === 'lightContent') return '#FFFFFF'
  return ink
}
