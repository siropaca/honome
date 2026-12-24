import { type ReactNode, type RefCallback, useCallback, useRef } from 'react'
import {
  StyleSheet,
  View,
  type ViewInstance,
  type ViewProps,
} from 'react-native'

/**
 * The web's `inert`, which react-native-web passes on to the element but React Native's types do
 * not list: what is under it is neither read out nor reached by the keyboard.
 * @param inert - Whether it is inert.
 * @returns Props to spread on a View.
 */
export function inertProps(inert: boolean): ViewProps {
  return (inert ? { inert: true } : {}) as ViewProps
}

/**
 * The page under a card, an alert or the browser's sheet over it, the whole screen: while
 * something is over it, it is not read out and cannot be reached, as iOS keeps a modal's
 * background out of VoiceOver's reach. Nothing in it moves.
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
    <View
      style={StyleSheet.absoluteFill}
      aria-hidden={covered || undefined}
      accessibilityElementsHidden={covered}
      importantForAccessibility={covered ? 'no-hide-descendants' : 'auto'}
      {...inertProps(covered)}
    >
      {children}
    </View>
  )
}

/**
 * Moves focus into a card, an alert or a sheet as it opens, so the next swipe reads it and not
 * what was focused under it: focus goes to it as it is put on screen (an alert on the layer over
 * everything comes a moment after it is asked for).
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
