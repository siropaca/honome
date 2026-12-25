import {
  type DynamicTypeStyle,
  dynamicTypeSizes,
  type TextStyleToken,
} from '@honome/design'

/**
 * The iOS text sizes (Dynamic Type categories), from the smallest to the largest accessibility
 * size. `l` is the default.
 */
export const textSizes = [
  'xs',
  's',
  'm',
  'l',
  'xl',
  'xxl',
  'xxxl',
  'ax1',
  'ax2',
  'ax3',
  'ax4',
  'ax5',
] as const

/** One iOS text size. */
export type TextSize = (typeof textSizes)[number]

/** The text size iOS starts with. */
export const defaultTextSize: TextSize = 'l'

/**
 * Whether a string names a text size.
 * @param value - A text size name, e.g. from the URL.
 * @returns True when it is one of textSizes.
 */
export function isTextSize(value: string): value is TextSize {
  return (textSizes as readonly string[]).includes(value)
}

/**
 * How much a Dynamic Type style grows at a text size, against the default size.
 * @param style - The style a token follows.
 * @param size - The text size.
 * @returns Multiplier, 1 at the default size.
 */
export function dynamicTypeRatio(
  style: DynamicTypeStyle,
  size: TextSize,
): number {
  const sizes = dynamicTypeSizes[style]
  const at = sizes[textSizes.indexOf(size)] ?? 0
  const base = sizes[textSizes.indexOf(defaultTextSize)] ?? 1
  return at / base
}

/**
 * How much a text token is scaled at a text size: its style's ratio, held under the token's
 * own cap and the cap of the place it is drawn in (the strip, whose height the OS fixes).
 * @param token - The text token.
 * @param size - The text size.
 * @param placeCap - Upper bound of the place, if any.
 * @returns Multiplier.
 */
export function tokenScale(
  token: TextStyleToken,
  size: TextSize,
  placeCap?: number,
): number {
  return Math.min(
    dynamicTypeRatio(token.dynamicType, size),
    token.maxScale ?? Number.POSITIVE_INFINITY,
    placeCap ?? Number.POSITIVE_INFINITY,
  )
}

/**
 * The text size closest to a body size, as iOS reports it to Safari (-apple-system-body).
 * @param bodySize - Body text size in points.
 * @returns The text size.
 */
export function textSizeFromBody(bodySize: number): TextSize {
  const body = dynamicTypeSizes.body
  let best = 0
  body.forEach((s, i) => {
    if (Math.abs(s - bodySize) < Math.abs((body[best] ?? 0) - bodySize))
      best = i
  })
  return textSizes[best] ?? defaultTextSize
}
