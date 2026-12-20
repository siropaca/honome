import { View } from 'react-native'
import { filmGround } from './filmLayout'
import type { FilmStillProps } from './filmProps'

/**
 * The still sample's film, off the web: only its dark ground (FilmStill.web.tsx draws the film).
 */
export function FilmStill({ width, height }: FilmStillProps) {
  return <View style={{ width, height, backgroundColor: filmGround }} />
}
