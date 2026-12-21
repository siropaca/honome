import { copy } from '@honome/copy'
import {
  type ColorName,
  type LogoPlacement,
  logoLockupHorizontal,
  logoPlatePieces,
  logoSymbol,
  logoSymbolSimple,
  logoWordmark,
  wordmarkHeight,
} from '@honome/design'
import Svg, { G, Path } from 'react-native-svg'
import { useTheme } from '../theme/theme'
import { Text } from './Text'

/** Width and height of the wordmark's box, in its own units. */
const [, , wordmarkBoxWidth = 0, wordmarkBoxHeight = 1] = logoWordmark.viewBox
  .split(' ')
  .map(Number)

/** The wordmark's letters, moved into its box. */
const wordmarkTransform = `translate(${logoWordmark.translateX} ${logoWordmark.translateY}) scale(${logoWordmark.scale})`

/** The plate's rings with the gap cut where the sticks cross them, as shapes to fill. */
const platePieces = logoPlatePieces(logoSymbol)

/** The same for the simple symbol, drawn below 32pt (docs/design/logo). */
const simplePlatePieces = logoPlatePieces(logoSymbolSimple)

/**
 * The SVG transform that puts a part of a lockup in its place.
 * @param placement - Where the part sits.
 * @returns The transform.
 */
function placed(placement: LogoPlacement): string {
  return `translate(${placement.translateX} ${placement.translateY}) scale(${placement.scale})`
}

/** Props of Wordmark. */
export interface WordmarkProps {
  /** Height of the wordmark box (the letters fill it). */
  readonly height?: number
}

/**
 * The wordmark HONOME (docs/design/logo), outlined from Cormorant Garamond Medium so it needs no
 * font, in the gold of the paper it is on. At the top left of each tab's first page it is
 * `wordmarkHeight` tall.
 */
export function Wordmark({ height = wordmarkHeight }: WordmarkProps) {
  const { colors } = useTheme()
  return (
    <Svg
      width={(wordmarkBoxWidth / wordmarkBoxHeight) * height}
      height={height}
      viewBox={logoWordmark.viewBox}
      accessibilityRole="image"
      accessibilityLabel={copy.logo}
    >
      <Path
        d={logoWordmark.d}
        fill={colors.gold}
        transform={wordmarkTransform}
      />
    </Svg>
  )
}

/** How much the horizontal lockup is scaled, so its wordmark is `wordmarkHeight` tall. */
const lockupScale =
  wordmarkHeight / (wordmarkBoxHeight * logoLockupHorizontal.wordmark.scale)

/** Height of the horizontal lockup (Lockup), in points. */
export const lockupHeight = logoLockupHorizontal.height * lockupScale

/**
 * The horizontal lockup (docs/design/logo "セット"): the symbol 皿と箸 at the left and the
 * wordmark at the right, the plate's centre on the middle of the letters, in the gold of the
 * paper. Its wordmark is `wordmarkHeight` tall, as at the top left of the tabs' first pages, so
 * the logo keeps its size from the launch screen to the first page. The plate is drawn from
 * shapes with the gap already cut (logoPlatePieces), as the iOS app draws it, not with the
 * mask of the logo's SVGs. Decoration: nothing is read out.
 */
export function Lockup() {
  const { colors } = useTheme()
  const lockup = logoLockupHorizontal
  const scale = lockupScale
  return (
    <Svg
      width={lockup.width * scale}
      height={lockup.height * scale}
      viewBox={`0 0 ${lockup.width} ${lockup.height}`}
      aria-hidden
    >
      <G transform={placed(lockup.symbol)}>
        {[...platePieces, ...logoSymbol.sticks].map((d) => (
          <Path key={d} d={d} fill={colors.gold} />
        ))}
      </G>
      <G transform={placed(lockup.wordmark)}>
        <Path
          d={logoWordmark.d}
          fill={colors.gold}
          transform={wordmarkTransform}
        />
      </G>
    </Svg>
  )
}

/** Below this size the simple symbol (one thick ring) is drawn, as the logo rules say. */
const simpleSymbolMax = 32

/**
 * The symbol 皿と箸 alone, still, in the gold of the paper or another color of it. Drawn from
 * shapes with the gap already cut, as the lockup is. Decoration: nothing is read out.
 */
export function SymbolMark({
  size,
  color = 'gold',
}: {
  readonly size: number
  readonly color?: ColorName
}) {
  const { colors } = useTheme()
  const simple = size < simpleSymbolMax
  const pieces = simple ? simplePlatePieces : platePieces
  const spec = simple ? logoSymbolSimple : logoSymbol
  const tint = colors[color]
  return (
    <Svg width={size} height={size} viewBox="0 0 100 100" aria-hidden>
      {pieces.map((d) => (
        <Path key={d} d={d} fill={tint} />
      ))}
      {spec.sticks.map((d) => (
        <Path
          key={d}
          d={d}
          fill={tint}
          stroke={spec.stickStroke > 0 ? tint : undefined}
          strokeWidth={spec.stickStroke}
          strokeLinejoin="round"
        />
      ))}
    </Svg>
  )
}

/**
 * The tagline 味の記録帳 under the logo on ようこそ (docs/design/logo "添える言葉"),
 * letter-spaced like a subtitle. The spacing also follows the last letter, so the same space is
 * put before the first one to keep the line centred under the wordmark.
 */
export function Tagline({
  spacing = 3,
  maxScale,
}: {
  readonly spacing?: number
  /** How far it grows with the text size, at most. */
  readonly maxScale?: number
}) {
  return (
    <Text
      variant="caption"
      color="inkSecondary"
      maxScale={maxScale}
      style={{ letterSpacing: spacing, paddingLeft: spacing }}
    >
      {copy.tagline}
    </Text>
  )
}
