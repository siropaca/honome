import { StyleSheet, View } from 'react-native'
import { filmGround } from './filmLayout'
import type { WelcomeFilmProps } from './filmProps'

/**
 * ようこそ's moving sample, off the web. The spec mock is drawn on the web, where the films play
 * (WelcomeFilm.web.tsx); elsewhere it keeps only the films' dark ground, so the page still opens.
 */
export function WelcomeFilm(_props: WelcomeFilmProps) {
  return (
    <View
      pointerEvents="none"
      style={[StyleSheet.absoluteFill, { backgroundColor: filmGround }]}
    />
  )
}
