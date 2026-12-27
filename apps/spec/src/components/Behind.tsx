import { type ReactNode, type RefCallback, useCallback, useRef } from 'react'
import {
  StyleSheet,
  View,
  type ViewInstance,
  type ViewProps,
} from 'react-native'

/**
 * The web's `inert`, which react-native-web passes on to the element but React Native's types do
 * not list: what is under it cannot be reached by the keyboard.
 * @param inert - Whether it is inert.
 * @returns Props to spread on a View.
 */
export function inertProps(inert: boolean): ViewProps {
  return (inert ? { inert: true } : {}) as ViewProps
}

/**
 * The page under a card, an alert or the browser's sheet over it, the whole screen: while
 * something is over it, the keyboard cannot reach it. Nothing in it moves.
 */
export function Behind({
  covered,
  children,
}: {
  /** Something is over the page. */
  readonly covered: boolean
  readonly children: ReactNode
}) {
  return (
    <View style={StyleSheet.absoluteFill} {...inertProps(covered)}>
      {children}
    </View>
  )
}

/**
 * Moves keyboard focus into the panel so it can receive Escape when it opens.
 * @returns The ref to give the modal's own element (focusable: tabIndex -1).
 */
export function useFocusOnOpen(): RefCallback<ViewInstance> {
  // An animated element hands its ref over again as it is drawn again: only the first counts, or
  // the focus would be taken from a field in the modal.
  const opened = useRef<ViewInstance | null>(null)
  return useCallback((node: ViewInstance | null) => {
    if (!node || node === opened.current) return
    opened.current = node
    node.focus()
  }, [])
}
