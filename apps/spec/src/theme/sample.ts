import type { Appearance } from '@honome/design'
import type { ViewStyle } from 'react-native'

/**
 * How faintly a sample is printed before the first record (direction.md "情報が少ないとき").
 * @param appearance - Light or dark paper.
 * @returns Style for the View around the sample.
 */
export function sampleInk(appearance: Appearance): ViewStyle {
  return {
    opacity: appearance === 'dark' ? 0.5 : 0.4,
    filter: 'saturate(0.5)',
  } as ViewStyle
}
