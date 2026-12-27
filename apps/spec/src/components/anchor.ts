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
      const from = part.current as unknown as Element | null
      const over = layer.current as unknown as Element | null
      if (!from) return
      if (!over) {
        // Handed to the layer over everything, it is drawn a moment later.
        frame = requestAnimationFrame(place)
        return
      }
      const b = from.getBoundingClientRect()
      const l = over.getBoundingClientRect()
      // The phone is drawn smaller than it is on a low window.
      const scale = l.width / screen.width || 1
      const next = {
        left: (b.left - l.left) / scale,
        right: (b.right - l.left) / scale,
        top: (b.top - l.top) / scale,
        bottom: (b.bottom - l.top) / scale,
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
