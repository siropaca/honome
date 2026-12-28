/**
 * Stamp geometry: the ink date stamp, the red achievement stamps and the feeling stamp.
 * These values are the source of truth; docs/design/tokens.md ("印") mirrors them, and
 * docs/design/direction.md ("アルバムの作法") gives the reasons.
 * Coordinates are in a 100 x 100 box centered on the origin (-50..50), so any renderer
 * (react-native-svg, DOM SVG) can scale them to the stamp size.
 */

import type { FontRole } from './type.ts'

/** Stamp sizes in points. */
export const stampSize = {
  stampStrip: 34,
  stampCard: 68,
  stampKindPage: 72,
  stampAchievement: 92,
} as const

/** Names of the stamp sizes. */
export type StampSizeName = keyof typeof stampSize

/** Outline shapes. Circle = kinds, square = shops, oval = places and scenes. */
export type StampShape = 'circle' | 'square' | 'oval'

/** Geometry of one outline, in the -50..50 box. */
export type OutlineSpec =
  | { readonly type: 'circle'; readonly r: number }
  | { readonly type: 'rect'; readonly half: number; readonly rx: number }
  | { readonly type: 'ellipse'; readonly rx: number; readonly ry: number }

/**
 * Full geometry of a data stamp: outer and inner frame, the middle band, text baselines. The ink
 * date stamp sets the date in the band (dateY); an achievement stamp sets what was counted there,
 * centered and as large as the band allows (fitStampSubject), and the date in the top field.
 */
export interface StampGeometry {
  readonly outer: OutlineSpec
  readonly inner: OutlineSpec
  /** The two band lines sit at y = -band and y = +band. */
  readonly band: number
  /** Half length of the band lines. */
  readonly bandHalf: number
  readonly topY: number
  readonly dateY: number
  readonly bottomY: number
}

/** Geometry per shape. */
export const stampGeometry: Readonly<Record<StampShape, StampGeometry>> = {
  circle: {
    outer: { type: 'circle', r: 46 },
    inner: { type: 'circle', r: 41 },
    band: 11,
    bandHalf: 39.5,
    topY: -19,
    dateY: 5,
    bottomY: 29,
  },
  square: {
    outer: { type: 'rect', half: 44, rx: 9 },
    inner: { type: 'rect', half: 39.5, rx: 6 },
    band: 11,
    bandHalf: 39.5,
    topY: -20,
    dateY: 5,
    bottomY: 30,
  },
  oval: {
    outer: { type: 'ellipse', rx: 48, ry: 38 },
    inner: { type: 'ellipse', rx: 43.5, ry: 33.5 },
    band: 10,
    bandHalf: 41.5,
    topY: -16,
    dateY: 5,
    bottomY: 25,
  },
}

/** Stroke widths in the 100 box: outer 2.6%, inner 0.9% of the stamp size. */
export const stampStroke = { outer: 2.6, inner: 0.9 } as const

/** One line of text drawn inside a stamp. */
export interface StampTextSpec {
  readonly font: FontRole
  readonly size: number
  readonly weight: '400' | '500' | '600'
  readonly letterSpacing?: number
}

/**
 * Text of an achievement stamp: the date in the top field, what was counted in the band (its size
 * is the largest that fits, stampSubjectSize.max at most), the count in the bottom field.
 */
export const achievementStampText = {
  date: { font: 'latinBold', size: 13, weight: '600', letterSpacing: 0.5 },
  subject: { font: 'minchoBold', size: 15, weight: '600' },
  bottom: { font: 'sans', size: 9.5, weight: '500' },
  /** "1/2" under a stamp that is not unlocked yet. */
  progress: { font: 'latinBold', size: 13, weight: '600' },
} as const satisfies Record<string, StampTextSpec>

/**
 * Sizes of what was counted, in the band: as large as the band allows between these. A longer
 * word is set smaller first, then squeezed sideways.
 */
export const stampSubjectSize = { max: 15, min: 10 } as const

/** Room kept between a line of stamp text and the inner frame, in the 100 box. */
export const stampTextInset = 4

/**
 * The narrowest a line is squeezed sideways (長体), as a long name is on a real date stamp. A word
 * that would need more is too long for a stamp: its definition gives a shorter word instead.
 */
export const stampMinSqueeze = 0.7

/** Share of the font size above the baseline (Hiragino's kana and kanji reach about this high). */
const ascent = 0.88
/** Share of the font size below the baseline. */
const descent = 0.12

/**
 * Half the width of an outline at a height.
 * @param spec - The outline.
 * @param y - Height in the 100 box.
 * @returns Half its width there (0 outside it).
 */
function halfWidthAt(spec: OutlineSpec, y: number): number {
  const a = Math.abs(y)
  if (spec.type === 'circle')
    return Math.sqrt(Math.max(0, spec.r ** 2 - a ** 2))
  if (spec.type === 'ellipse')
    return spec.rx * Math.sqrt(Math.max(0, 1 - (a / spec.ry) ** 2))
  const straight = spec.half - spec.rx
  if (a <= straight) return spec.half
  const d = a - straight
  return straight + Math.sqrt(Math.max(0, spec.rx ** 2 - d ** 2))
}

/**
 * Estimated advance of a line in ems: kana, kanji and full-width signs take 1, Latin letters and
 * digits 0.6, a space 0.3 (the stamp's Japanese faces set kana and kanji on a square body).
 * @param text - The line.
 * @returns Its width in ems.
 */
export function textEms(text: string): number {
  let ems = 0
  for (const ch of text) {
    const code = ch.codePointAt(0) ?? 0
    ems += ch === ' ' ? 0.3 : code >= 0x2e80 ? 1 : 0.6
  }
  return ems
}

/** How a line of text sits in a stamp. */
export interface StampLineFit {
  /** Width the line may take at its height, inside the inner frame. */
  readonly room: number
  /** 1 when it fits as set; under 1, how far it is squeezed sideways (長体). */
  readonly squeeze: number
  /** False when it would need squeezing past stampMinSqueeze: the word is too long. */
  readonly fits: boolean
}

/**
 * Fits a line of stamp text into the inner frame at its height. The frame narrows toward the
 * top and the bottom (most on the circle), so a line is measured where its letters come closest
 * to the frame.
 * @param text - The line.
 * @param shape - The stamp's shape.
 * @param y - The line's baseline in the 100 box.
 * @param size - Its font size in the 100 box.
 * @returns Its room, squeeze and whether it fits.
 */
export function fitStampLine(
  text: string,
  shape: StampShape,
  y: number,
  size: number,
): StampLineFit {
  const top = y - size * ascent
  const bottom = y + size * descent
  const far = Math.abs(top) > Math.abs(bottom) ? top : bottom
  const room = Math.max(
    0,
    halfWidthAt(stampGeometry[shape].inner, far) * 2 - stampTextInset * 2,
  )
  const width = textEms(text) * size
  const squeeze = width > room ? room / width : 1
  return { room, squeeze, fits: squeeze >= stampMinSqueeze }
}

/** How what was counted sits in the band of an achievement stamp. */
export interface StampSubjectFit extends StampLineFit {
  /** Font size in the 100 box. */
  readonly size: number
  /** Baseline that centers the letters in the band. */
  readonly y: number
}

/**
 * Fits what was counted into the band, the widest part of a stamp: centered, as large as fits
 * (between stampSubjectSize.min and max, in half steps), and squeezed sideways past the smallest.
 * The band lines end short of the frame, so the room is the shorter of the two.
 * @param subject - What was counted (パン, 同じ店, 京都府).
 * @param shape - The stamp's shape.
 * @returns Its size, baseline, room, squeeze and whether it fits.
 */
export function fitStampSubject(
  subject: string,
  shape: StampShape,
): StampSubjectFit {
  const g = stampGeometry[shape]
  const roomAt = (size: number) =>
    Math.max(
      0,
      Math.min(halfWidthAt(g.inner, size / 2), g.bandHalf) * 2 -
        stampTextInset * 2,
    )
  const ems = Math.max(textEms(subject), 1)
  const { max, min } = stampSubjectSize
  const size = Math.max(
    min,
    Math.min(max, Math.floor((roomAt(max) / ems) * 2) / 2),
  )
  const room = roomAt(size)
  const width = ems * size
  const squeeze = width > room ? room / width : 1
  return {
    size,
    y: size * (ascent - 0.5),
    room,
    squeeze,
    fits: squeeze >= stampMinSqueeze,
  }
}

/**
 * Text of the ink date stamp pressed when a record is kept, set as an achievement stamp is: the
 * date in the top field, HONOME in the band, ほのめ (its reading) in the bottom field.
 */
export const dateStampText = {
  date: achievementStampText.date,
  name: { font: 'latinBold', size: 15, weight: '600', letterSpacing: 1.6 },
  bottom: { font: 'sans', size: 9, weight: '500', letterSpacing: 1 },
} as const satisfies Record<string, StampTextSpec>

/** Baseline of HONOME in the band: its capitals (about 0.63 of the size) centered on the middle. */
export const dateStampNameY =
  Math.round(dateStampText.name.size * 0.63 * 5) / 10

/** Placeholder drawn in the date band of a stamp that is not unlocked yet. */
export const lockedDatePlaceholder = '– . – . –'

/** Tilt range of pressed stamps, in degrees. Feeling stamps are never tilted. */
export const stampTiltRange = { min: -10, max: 6 } as const

/**
 * Gives a stable tilt for a stamp, so the same stamp always looks pressed the same way.
 * @param seed - Any stable id of the stamp (achievement id, record id).
 * @returns Angle in degrees within stampTiltRange.
 */
export function stampTilt(seed: string): number {
  let h = 2166136261
  for (let i = 0; i < seed.length; i++) {
    h ^= seed.charCodeAt(i)
    h = Math.imul(h, 16777619)
  }
  const unit = (h >>> 0) / 0xffffffff
  const { min, max } = stampTiltRange
  return Math.round((min + unit * (max - min)) * 10) / 10
}

/**
 * Formats a date as it is printed in stamps: 26.11.29.
 * @param date - The date to print.
 * @returns Two-digit year, month and day joined by dots.
 */
export function stampDate(date: Date): string {
  const yy = String(date.getFullYear() % 100).padStart(2, '0')
  const mm = String(date.getMonth() + 1).padStart(2, '0')
  const dd = String(date.getDate()).padStart(2, '0')
  return `${yy}.${mm}.${dd}`
}

/** The feeling stamp: a horizontal square seal with the word in mincho. */
export const feelingStamp = {
  fontSize: 13,
  headHeight: 44,
  rowGap: 8,
  heightBase: 28,
  heightScale: 16,
  outerInk: 0.62,
  innerInk: 0.45,
  innerRadiusInset: 1.5,
  largeWordScale: 1.2,
  tightGap: 4,
  outerStroke: 1.25,
  innerStroke: 0.5,
  innerInset: 3,
  radius: 3,
  paddingVertical: 10,
  paddingHorizontal: 13,
  gap: 8,
} as const
