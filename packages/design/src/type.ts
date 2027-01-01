/**
 * Typography tokens. These values are the source of truth; docs/design/tokens.md ("書体",
 * "文字の段") mirrors them, so change both in the same commit.
 * Sizes are in points at the default Dynamic Type size.
 */

/** Which typeface family a text style uses. */
export type FontRole = 'mincho' | 'minchoBold' | 'latin' | 'latinBold' | 'sans'

/** Platforms that resolve font family names differently. */
export type FontPlatform = 'ios' | 'android' | 'web'

/**
 * Font family names per platform, as the Expo apps (the spec mock and the prototype) name them.
 * Hiragino is built into iOS and macOS and is not bundled. Cormorant Garamond is bundled
 * (expo-font registers it under these names). The native apps find a bundled font by its
 * PostScript name instead (`bundledFonts`).
 */
export const fontFamilies: Readonly<
  Record<FontPlatform, Readonly<Record<FontRole, string | undefined>>>
> = {
  ios: {
    mincho: 'HiraMinProN-W3',
    minchoBold: 'HiraMinProN-W6',
    latin: 'CormorantGaramond_500Medium',
    latinBold: 'CormorantGaramond_600SemiBold',
    sans: undefined,
  },
  android: {
    mincho: 'serif',
    minchoBold: 'serif',
    latin: 'CormorantGaramond_500Medium',
    latinBold: 'CormorantGaramond_600SemiBold',
    sans: undefined,
  },
  web: {
    mincho:
      '"Hiragino Mincho ProN", "HiraMinProN-W3", "Yu Mincho", "Noto Serif JP", serif',
    minchoBold:
      '"Hiragino Mincho ProN", "HiraMinProN-W6", "Yu Mincho", "Noto Serif JP", serif',
    latin: 'CormorantGaramond_500Medium, "Cormorant Garamond", serif',
    latinBold: 'CormorantGaramond_600SemiBold, "Cormorant Garamond", serif',
    sans: '-apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Noto Sans JP", sans-serif',
  },
}

/** A typeface the native apps carry in their bundle, and where its file comes from. */
export interface BundledFont {
  /** The npm package that holds the file, installed in the workspace. */
  readonly package: string
  /** The file, from the package's folder. */
  readonly file: string
  /** The font's license, from the package's folder: it goes into the app with the font. */
  readonly license: string
  /** The name the native apps find the font by (its PostScript name). */
  readonly postScriptName: string
  /** The SHA-256 of the file, so that a change of the package's file is noticed. */
  readonly sha256: string
}

/** The package of Cormorant Garamond, as the Expo apps load it. */
const cormorant = '@expo-google-fonts/cormorant-garamond'

/**
 * The typefaces the native apps bundle, by role (apps/ios/Scripts/gen-ios.ts copies them into
 * the app). The other roles use fonts built into the system.
 */
export const bundledFonts: Readonly<Partial<Record<FontRole, BundledFont>>> = {
  latin: {
    package: cormorant,
    file: '500Medium/CormorantGaramond_500Medium.ttf',
    license: 'LICENSE_FONT',
    postScriptName: 'CormorantGaramond-Medium',
    sha256: 'ba0bb9115906ba3e3f14c44a8508a69c2cc2c8dd20713e5586a6ccde97039507',
  },
  latinBold: {
    package: cormorant,
    file: '600SemiBold/CormorantGaramond_600SemiBold.ttf',
    license: 'LICENSE_FONT',
    postScriptName: 'CormorantGaramond-SemiBold',
    sha256: 'c26e0547fc712fa60d1b0842cbc20801bd54144a31e2ad28001c65479b662b7f',
  },
}

/** iOS Dynamic Type styles a token follows. */
export type DynamicTypeStyle =
  | 'largeTitle'
  | 'title1'
  | 'title2'
  | 'title3'
  | 'headline'
  | 'body'
  | 'callout'
  | 'subheadline'
  | 'footnote'
  | 'caption1'
  | 'caption2'

/**
 * Point sizes of each Dynamic Type style at each text size, in the order of textSizes (Apple
 * Human Interface Guidelines, Typography). The design tokens name the style they follow; a
 * token grows by the ratio of its style's size to the default, as UIFontMetrics scales it.
 */
export const dynamicTypeSizes: Readonly<
  Record<DynamicTypeStyle, readonly number[]>
> = {
  largeTitle: [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60],
  title1: [25, 26, 27, 28, 30, 32, 34, 38, 43, 48, 53, 58],
  title2: [19, 20, 21, 22, 24, 26, 28, 34, 39, 44, 50, 56],
  title3: [17, 18, 19, 20, 22, 24, 26, 31, 37, 43, 49, 55],
  headline: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
  body: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
  callout: [13, 14, 15, 16, 18, 20, 22, 26, 32, 38, 44, 51],
  subheadline: [12, 13, 14, 15, 17, 19, 21, 25, 30, 36, 42, 49],
  footnote: [12, 12, 12, 13, 15, 17, 19, 23, 27, 33, 38, 44],
  caption1: [11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43],
  caption2: [11, 11, 11, 11, 13, 15, 17, 20, 24, 29, 34, 41],
}

/** Names of the type scale steps. */
export type TextStyleName =
  | 'dateDisplay'
  | 'rank'
  | 'titleLarge'
  | 'title'
  | 'heading'
  | 'name'
  | 'nameSmall'
  | 'nameField'
  | 'body'
  | 'providerButtonLabel'
  | 'subhead'
  | 'footnote'
  | 'caption'
  | 'caption2'

/** One step of the type scale. */
export interface TextStyleToken {
  readonly font: FontRole
  readonly size: number
  readonly lineHeight: number
  readonly dynamicType: DynamicTypeStyle
  /**
   * Upper bound of the user's text size multiplier. Follows how far iOS lets each Dynamic
   * Type style grow at the largest accessibility size (AX5), so headings do not explode.
   */
  readonly maxScale?: number
  readonly weight?: '400' | '500' | '600' | '700'
  readonly letterSpacing?: number
  /** Use tabular figures so digits line up (times, counts). */
  readonly tabularNums?: boolean
}

/** The single type scale every screen is built from. Parents are never smaller than children. */
export const textStyles: Readonly<Record<TextStyleName, TextStyleToken>> = {
  dateDisplay: {
    font: 'latin',
    size: 46,
    lineHeight: 48,
    dynamicType: 'largeTitle',
    maxScale: 1.2,
  },
  rank: {
    font: 'latin',
    size: 36,
    lineHeight: 38,
    dynamicType: 'title1',
    maxScale: 1.2,
  },
  titleLarge: {
    font: 'mincho',
    size: 28,
    lineHeight: 38,
    maxScale: 1.76,
    dynamicType: 'largeTitle',
  },
  title: {
    font: 'mincho',
    size: 22,
    lineHeight: 30,
    maxScale: 2.55,
    dynamicType: 'title2',
  },
  heading: {
    font: 'mincho',
    size: 18,
    lineHeight: 27,
    maxScale: 2.75,
    dynamicType: 'title3',
  },
  name: {
    font: 'mincho',
    size: 16,
    lineHeight: 24,
    maxScale: 3.19,
    dynamicType: 'callout',
  },
  nameSmall: {
    font: 'minchoBold',
    size: 13,
    lineHeight: 19,
    maxScale: 3.38,
    dynamicType: 'footnote',
  },
  /** The name where it is written. The words of a form are all in the OS's own face. */
  nameField: {
    font: 'sans',
    size: 20,
    lineHeight: 30,
    maxScale: 2.55,
    dynamicType: 'title2',
  },
  body: {
    font: 'sans',
    size: 17,
    lineHeight: 27,
    maxScale: 3.12,
    dynamicType: 'body',
  },
  /** The label beside the provider mark matches Apple's native button at the baseline height. */
  providerButtonLabel: {
    font: 'sans',
    size: 19,
    lineHeight: 27,
    maxScale: 1.35,
    dynamicType: 'body',
    weight: '500',
  },
  subhead: {
    font: 'sans',
    size: 15,
    lineHeight: 23,
    maxScale: 3.27,
    dynamicType: 'subheadline',
  },
  footnote: {
    font: 'sans',
    size: 13,
    lineHeight: 21,
    maxScale: 3.38,
    dynamicType: 'footnote',
  },
  caption: {
    font: 'sans',
    size: 12,
    lineHeight: 18,
    maxScale: 3.58,
    dynamicType: 'caption1',
    tabularNums: true,
  },
  caption2: {
    font: 'sans',
    size: 11,
    lineHeight: 15,
    maxScale: 3.64,
    dynamicType: 'caption2',
    tabularNums: true,
  },
}

/** The compact film record title fits beside the image on a short display. */
export const welcomeCompactRecordTitle: TextStyleToken = {
  font: 'mincho',
  size: 19,
  lineHeight: 26,
  dynamicType: 'title2',
  maxScale: 1,
}

/**
 * The OS fixes the height of いまの食事の帯 (the strip above the tab bar), so its words grow only
 * this far with the text size, on top of their token's own cap (navigation.md "いまの食事の帯":
 * 帯の中の文字の拡大には上限をかけ). Without it, the words broke onto a second line at the larger
 * text sizes and were cut with "…" at AX5 (stage 0 tech).
 */
export const stripTextCap = 1.25

/** Keeps labels legible within the camera's fixed positions and the sheet over its photo. */
export const compactControlTextCap = 1.35

/** Line height ratios for the words that share the OS's fixed strip height. */
export const stripLeading = { lines: 1.22, empty: 1.3 } as const

/** Emphasis on the same type steps, without changing the line height. */
export const textEmphasis = {
  bodyStrong: { ...textStyles.body, weight: '600' },
  bodyMedium: { ...textStyles.body, weight: '500' },
  subheadStrong: { ...textStyles.subhead, weight: '600' },
  subheadMedium: { ...textStyles.subhead, weight: '500' },
  footnoteStrong: { ...textStyles.footnote, weight: '600' },
  footnoteMedium: { ...textStyles.footnote, weight: '500' },
  footnoteBold: { ...textStyles.footnote, weight: '700' },
} as const satisfies Readonly<Record<string, TextStyleToken>>

/**
 * Size of the small 位 next to a rank numeral (about 30% of the numeral).
 * @param numeralSize - Font size of the numeral.
 * @returns Font size of 位.
 */
export function rankUnitSize(numeralSize: number): number {
  return Math.round(numeralSize * 0.3)
}

/**
 * Space between a Cormorant numeral and the small mincho unit after it (1位, 11月): 12% of the
 * numeral, so the unit reads as its own character without drifting away. Every
 * numeral-and-unit pair uses this one value.
 * @param numeralSize - Font size of the numeral.
 * @returns The gap in points.
 */
export function unitGap(numeralSize: number): number {
  return Math.round(numeralSize * 0.12)
}
