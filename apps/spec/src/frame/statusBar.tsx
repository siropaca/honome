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
 * a dark ground (a photo, the home screen's wallpaper). 'hidden' takes the clock away, where a
 * photo comes under it.
 */
export type StatusBarStyle = 'auto' | 'darkContent' | 'lightContent' | 'hidden'

/** The style asked for, and the way to ask for one. */
interface StatusBarStyleState {
  readonly style: StatusBarStyle
  readonly setStyle: (style: StatusBarStyle) => void
}

const StatusBarStyleContext = createContext<StatusBarStyleState>({
  style: 'auto',
  setStyle: () => {},
})

/** Holds the style the screen on top asks for, for the stand-ins of the OS's marks. */
export function StatusBarStyleProvider({
  children,
}: {
  readonly children: ReactNode
}) {
  const [style, setStyle] = useState<StatusBarStyle>('auto')
  const value = useMemo(() => ({ style, setStyle }), [style])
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
 * The color to draw the OS's marks in.
 * @param style - The style asked for.
 * @param ink - The paper's ink, for 'auto'.
 * @returns The color.
 */
export function statusInk(style: StatusBarStyle, ink: string): string {
  if (style === 'darkContent') return '#000000'
  if (style === 'lightContent' || style === 'hidden') return '#FFFFFF'
  return ink
}
