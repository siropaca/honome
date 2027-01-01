import { sheetMotion } from '@honome/design'
import { type RefObject, useLayoutEffect, useRef, useState } from 'react'
import type { ViewInstance } from 'react-native'
import { useScreen } from '../frame/screen'

/** Where a part of the page stands, in points from the screen's top left. */
export interface AnchorBox {
  readonly left: number
  readonly right: number
  readonly top: number
  readonly bottom: number
}

/**
 * Where a part stands on a layer that covers the screen.
 * @param part - The part.
 * @param layer - The layer.
 * @param width - Width of the screen in points: the phone is drawn smaller than it is on a low
 * window.
 * @returns Its box in points from the screen's top left, or null when either is not drawn.
 */
export function boxWithin(
  part: ViewInstance | null,
  layer: ViewInstance | null,
  width: number,
): (AnchorBox & { readonly width: number; readonly height: number }) | null {
  const of = (part as unknown as Element | null)?.getBoundingClientRect()
  const over = (layer as unknown as Element | null)?.getBoundingClientRect()
  if (!of || !over) return null
  const scale = over.width / width || 1
  return {
    left: (of.left - over.left) / scale,
    right: (of.right - over.left) / scale,
    top: (of.top - over.top) / scale,
    bottom: (of.bottom - over.top) / scale,
    width: of.width / scale,
    height: of.height / scale,
  }
}

/**
 * Where the part of the page a layer opens from stands on the screen.
 * @param part - The part pressed.
 * @returns The ref of the layer to measure against, which covers the screen, and the part's box,
 * null until both are measured.
 */
export function useAnchor(part: RefObject<ViewInstance | null> | undefined) {
  const screen = useScreen()
  const layer = useRef<ViewInstance>(null)
  const [box, setBox] = useState<AnchorBox | null>(null)
  useLayoutEffect(() => {
    if (!part) return
    let frame = 0
    const place = () => {
      if (!part.current) return
      const next = boxWithin(part.current, layer.current, screen.width)
      if (!next) {
        // Handed to the layer over everything, it is drawn a moment later.
        frame = requestAnimationFrame(place)
        return
      }
      setBox((last) =>
        last && last.top === next.top && last.left === next.left ? last : next,
      )
    }
    place()
    // Opened together with its sheet (a scene): once more when the sheet has risen.
    const risen = setTimeout(place, sheetMotion.openMs + 60)
    return () => {
      clearTimeout(risen)
      cancelAnimationFrame(frame)
    }
  }, [part, screen])
  return { layer, box }
}
