import {
  createContext,
  type ReactNode,
  useCallback,
  useContext,
  useEffect,
  useId,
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

/** What one part of the screen asks for. */
interface StatusBarAsk {
  readonly id: string
  readonly style: StatusBarStyle
  /** The home indicator's own style, where the ground under it is another than the clock's. */
  readonly home: StatusBarStyle
}

/** The styles asked for, and the way to ask for one. */
interface StatusBarStyleState {
  readonly style: StatusBarStyle
  readonly home: StatusBarStyle
  readonly ask: (id: string, ask: StatusBarAsk | null) => void
}

const StatusBarStyleContext = createContext<StatusBarStyleState>({
  style: 'auto',
  home: 'auto',
  ask: () => {},
})

/** Holds the style the screen on top asks for, for the stand-ins of the OS's marks. */
export function StatusBarStyleProvider({
  children,
}: {
  readonly children: ReactNode
}) {
  const [asks, setAsks] = useState<readonly StatusBarAsk[]>([])
  const ask = useCallback((id: string, next: StatusBarAsk | null) => {
    setAsks((now) => {
      if (!next) return now.filter((a) => a.id !== id)
      return now.some((a) => a.id === id)
        ? now.map((a) => (a.id === id ? next : a))
        : [...now, next]
    })
  }, [])
  // The part opened last is the one on top; closing it goes back to the one under it.
  const top = asks.at(-1)
  const style = top?.style ?? 'auto'
  const home = top?.home ?? 'auto'
  const value = useMemo(() => ({ style, home, ask }), [style, home, ask])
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
 * The home indicator's style the screen on top asks for.
 * @returns The style.
 */
export function useHomeIndicatorStyleValue(): StatusBarStyle {
  return useContext(StatusBarStyleContext).home
}

/**
 * Asks for a style while the calling screen is shown; leaving it goes back to what the screen
 * under it asks for, or to following the paper.
 * @param style - The style to ask for.
 * @param home - The home indicator's, when the ground under it is another than the clock's.
 */
export function useStatusBarStyle(
  style: StatusBarStyle,
  home: StatusBarStyle = style,
): void {
  const id = useId()
  const { ask } = useContext(StatusBarStyleContext)
  useEffect(() => {
    ask(id, { id, style, home })
  }, [ask, id, style, home])
  useEffect(() => () => ask(id, null), [ask, id])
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
