import {
  createContext,
  Fragment,
  type ReactNode,
  useContext,
  useId,
  useLayoutEffect,
  useSyncExternalStore,
} from 'react'

/*
 * A layer over the whole screen, above the tab bar and the strip, for what the OS draws over
 * everything (an alert). A screen inside a tab cannot draw over the bars, which are drawn after
 * the tabs' pages, so it hands what it draws to the host, drawn last on the screen.
 */

/** What is drawn on the layer, by who drew it. */
let layers: readonly (readonly [string, ReactNode])[] = []
const listeners = new Set<() => void>()

/**
 * Puts or takes away what one part draws on the layer.
 * @param id - The part.
 * @param node - What it draws, or null to take it away.
 */
function setLayer(id: string, node: ReactNode | null): void {
  // A part drawn anew keeps its place: what was opened over it stays over it.
  if (node === null) layers = layers.filter(([key]) => key !== id)
  else if (layers.some(([key]) => key === id))
    layers = layers.map((layer) => (layer[0] === id ? [id, node] : layer))
  else layers = [...layers, [id, node]]
  for (const listener of listeners) listener()
}

/**
 * Listens for changes of the layer.
 * @param listener - Called on every change.
 * @returns Stops listening.
 */
function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

/**
 * Reads what is on the layer.
 * @returns The layer's parts.
 */
function readLayers(): readonly (readonly [string, ReactNode])[] {
  return layers
}

/** Draws the layer: put it last on the device's screen. */
export function OverlayHost() {
  const drawn = useSyncExternalStore(subscribe, readLayers, readLayers)
  return (
    <>
      {drawn.map(([id, node]) => (
        <Fragment key={id}>{node}</Fragment>
      ))}
    </>
  )
}

/**
 * Whether another screen covers the one the parts belong to. What they draw over everything would
 * otherwise stay over that screen (the buttons of a meal in the side band, over the camera).
 */
export const OverlayCovered = createContext(false)

/** Draws its children on the layer over the whole screen, for as long as it is shown. */
export function Overlay({ children }: { readonly children: ReactNode }) {
  const id = useId()
  const covered = useContext(OverlayCovered)
  useLayoutEffect(() => {
    setLayer(id, covered ? null : children)
  }, [id, children, covered])
  useLayoutEffect(() => () => setLayer(id, null), [id])
  return null
}
