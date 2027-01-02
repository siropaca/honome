/**
 * Tokens.swift: the spacing, radius, type and motion tokens of packages/design (layout.ts,
 * surface.ts, type.ts, motion.ts, grain.ts) as constants, under the names they have there. The way text
 * grows with the text size, held under each token's cap, is hand-written Swift beside it
 * (TextScaling.swift), as it is code to test and not a value.
 */

import { join } from 'node:path'
import {
  achievementBeatMs,
  achievementMotion,
  bottomEdgeMin,
  bundledFonts,
  buttonStackGap,
  cameraShutter,
  capsuleInset,
  compactControlTextCap,
  controlMaxWidth,
  daysLayout,
  daysText,
  dishCardMotion,
  dishFeelingMotion,
  dynamicTypeSizes,
  emptyPhotoFrame,
  type FontRole,
  feelingStamp,
  floatingControl,
  fontFamilies,
  footNoteGap,
  grabber,
  iconLabelGap,
  iconLabelRatio,
  keepMotion,
  line,
  monthThumb,
  opacity,
  paperGrain,
  photo,
  photoMotion,
  photoOverlay,
  place,
  press,
  pressGap,
  printGap,
  quietMotion,
  radius,
  rankMotion,
  reducedMotionFadeMs,
  screenMargin,
  sectionHeadingGap,
  sheetMotion,
  space,
  spaceGrowth,
  stampBurst,
  stripAdd,
  stripLeading,
  stripMotion,
  stripTextCap,
  surfaceShadow,
  symbol,
  type TextStyleToken,
  textEmphasis,
  textStyles,
  toastMs,
  touch,
  welcomeCompactRecordTitle,
  welcomeFilmVisual,
  wordmarkHeight,
} from '@honome/design'
import { num, swiftHeader, writeOut } from './output.ts'

/** A nested record of token values. */
interface ValueTree {
  readonly [key: string]: number | string | ValueTree
}

/** Swift types of the string values, by their key. */
const stringTypes: Readonly<Record<string, string>> = { haptic: 'HapticKind' }

/**
 * Turns a token name into a Swift type name.
 * @param name - The name (keepMotion).
 * @returns UpperCamelCase (KeepMotion).
 */
function typeName(name: string): string {
  return name.charAt(0).toUpperCase() + name.slice(1)
}

/**
 * Indents lines of Swift.
 * @param lines - The lines.
 * @param depth - How many steps of two spaces.
 * @returns The lines, indented.
 */
function indent(lines: readonly string[], depth = 1): string[] {
  const pad = '  '.repeat(depth)
  return lines.map((l) => (l === '' ? l : `${pad}${l}`))
}

/**
 * Writes a record of values as a Swift enum of constants, its nested records as nested enums.
 * @param name - The enum's name.
 * @param doc - Its documentation.
 * @param tree - The values.
 * @param numberType - The Swift type of the numbers.
 * @returns The lines.
 */
function valueEnum(
  name: string,
  doc: string,
  tree: ValueTree,
  numberType: 'CGFloat' | 'Double',
): string[] {
  const body: string[] = []
  for (const [key, value] of Object.entries(tree)) {
    if (typeof value === 'number') {
      body.push(`public static let ${key}: ${numberType} = ${num(value)}`)
    } else if (typeof value === 'string') {
      const type = stringTypes[key]
      if (!type) throw new Error(`no Swift type for the string ${name}.${key}`)
      body.push(`public static let ${key}: ${type} = .${value}`)
    } else {
      body.push(...valueEnum(typeName(key), `\`${key}\``, value, numberType))
    }
  }
  return [`/// ${doc}`, `public enum ${name} {`, ...indent(body), '}']
}

/** The Dynamic Type styles, as type.ts names them. */
const dynamicTypeStyles = [
  'largeTitle',
  'title1',
  'title2',
  'title3',
  'headline',
  'body',
  'callout',
  'subheadline',
  'footnote',
  'caption1',
  'caption2',
] as const

/**
 * Writes a text style token as a Swift value.
 * @param token - The token.
 * @returns The Swift initializer.
 */
function textStyle(token: TextStyleToken): string {
  const optional = (n: number | undefined) => (n === undefined ? 'nil' : num(n))
  return [
    'TextStyleToken(',
    `  font: .${token.font}, size: ${num(token.size)}, lineHeight: ${num(token.lineHeight)},`,
    `  dynamicType: .${token.dynamicType}, maxScale: ${optional(token.maxScale)},`,
    `  weight: ${token.weight === undefined ? 'nil' : token.weight}, letterSpacing: ${optional(token.letterSpacing)},`,
    `  tabularNums: ${token.tabularNums === true}`,
    ')',
  ].join('\n')
}

/**
 * The Swift text of Tokens.swift.
 * @returns The file's text.
 */
export function tokensSwift(): string {
  const roles = Object.keys(fontFamilies.ios) as FontRole[]
  const fontNames = roles.map((role) => {
    // A bundled font is found by its PostScript name; the Expo name of fontFamilies is the
    // name expo-font registers it under, which iOS does not know.
    const name = bundledFonts[role]?.postScriptName ?? fontFamilies.ios[role]
    return `case .${role}: ${name === undefined ? 'nil' : JSON.stringify(name)}`
  })
  const styles = Object.entries({
    ...textStyles,
    ...textEmphasis,
    welcomeCompactRecordTitle,
  }).flatMap(([name, token]) => {
    const [first, ...rest] = textStyle(token).split('\n')
    return [`public static let ${name} = ${first}`, ...rest]
  })
  const dayStyles = Object.entries(daysText).flatMap(([name, token]) => {
    const [first, ...rest] = textStyle(token).split('\n')
    return [`public static let ${name} = ${first}`, ...rest]
  })
  const layout: ValueTree = {
    printGap: space[printGap],
    iconLabelGap,
    iconLabelRatio,
    sectionHeadingGap,
    buttonStackGap: space[buttonStackGap],
    pressGap: space[pressGap],
    footNoteGap: space[footNoteGap],
    screenMargin,
    bottomEdgeMin,
    capsuleInset,
    controlMaxWidth,
    wordmarkHeight,
  }
  const motion: ValueTree = {
    keepMotion: { ...keepMotion },
    achievementMotion: { ...achievementMotion },
    rankMotion,
    achievementBeatMs,
    reducedMotionFadeMs,
    sheetMotion,
    dishCardMotion,
    dishFeelingMotion,
    photoMotion,
    stripMotion,
    toastMs,
    quietMotion,
    press,
    stampBurst,
    place,
  }
  const grain: ValueTree = {
    tileSize: paperGrain.tileSize,
    opacityLight: paperGrain.opacity.light,
    opacityDark: paperGrain.opacity.dark,
  }
  const lines = [
    swiftHeader,
    'import CoreGraphics',
    '',
    '/// The tokens of packages/design for paper and HONOME controls. The OS supplies the glass',
    '/// material for native controls.',
    'public enum Tokens {',
    ...indent([
      ...valueEnum(
        'Space',
        'Spacing steps on a 4pt grid (layout.ts `space`).',
        space,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'SpaceGrowth',
        'How the spacing steps grow with the text size (layout.ts `spaceGrowth`); the rule is SpaceScaling.swift.',
        spaceGrowth,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'Radius',
        'Corner radii of paper and HONOME controls (layout.ts `radius`).',
        radius,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'Touch',
        'Control dimensions (surface.ts).',
        touch,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'Symbol',
        'Symbol sizes by placement (surface.ts).',
        symbol,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'Opacity',
        'Opacity of controls and overlays (surface.ts).',
        opacity,
        'Double',
      ),
      '',
      ...valueEnum(
        'Grabber',
        'Sheet grabber geometry (surface.ts).',
        grabber,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'PhotoOverlay',
        'Photo overlay geometry (surface.ts).',
        photoOverlay,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'EmptyPhotoFrame',
        'Empty photo frame geometry (surface.ts).',
        emptyPhotoFrame,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'CameraShutter',
        'Camera shutter geometry (surface.ts).',
        cameraShutter,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'FloatingControl',
        'Floating navigation geometry (surface.ts).',
        floatingControl,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'SurfaceShadow',
        'Shadow geometry and opacity (surface.ts).',
        surfaceShadow,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'StripAdd',
        'The geometry of the gold plus in the accessory.',
        stripAdd,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'WelcomeFilmVisual',
        'The playback control and record words over the welcome film.',
        welcomeFilmVisual,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'DaysLayout',
        'The geometry of the days and meal rows.',
        daysLayout,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'MonthThumb',
        'The geometry of the month thumb and scale.',
        monthThumb,
        'CGFloat',
      ),
      '',
      'public enum DaysText {',
      ...indent(dayStyles),
      '}',
      '',
      ...valueEnum('Line', 'Line widths (layout.ts `line`).', line, 'CGFloat'),
      '',
      ...valueEnum(
        'Photo',
        'Photo aspect ratios, width / height (layout.ts `photo`).',
        photo,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'Layout',
        'Gaps and insets of layout.ts, the steps resolved to points.',
        layout,
        'CGFloat',
      ),
      '',
      '/// The type scale (type.ts `textStyles`); sizes in points at the default text size.',
      'public enum Typography {',
      ...indent([
        "/// How far the words of いまの食事の帯 grow with the text size, on top of their token's cap",
        "/// (type.ts `stripTextCap`): the OS fixes the strip's height.",
        `public static let stripTextCap: CGFloat = ${num(stripTextCap)}`,
        `public static let compactControlTextCap: CGFloat = ${num(compactControlTextCap)}`,
        ...valueEnum(
          'StripLeading',
          'Line height ratios for the strip.',
          stripLeading,
          'CGFloat',
        ),
        '',
        ...styles,
      ]),
      '}',
      '',
      ...valueEnum(
        'Motion',
        'Motion and haptics (motion.ts); durations in milliseconds.',
        motion,
        'Double',
      ),
      '',
      ...valueEnum(
        'FeelingStamp',
        'The seal used for one feeling (stamps.ts).',
        feelingStamp,
        'CGFloat',
      ),
      '',
      ...valueEnum(
        'PaperGrain',
        "The paper's grain (grain.ts `paperGrain`): the tile `paperGrain` of the asset catalog, laid with the overlay blend.",
        grain,
        'CGFloat',
      ),
    ]),
    '}',
    '',
    '/// Which typeface family a text style uses (type.ts `FontRole`).',
    'public enum FontRole: String, Sendable, CaseIterable {',
    ...indent(roles.map((r) => `case ${r}`)),
    '',
    ...indent([
      '/// The font name on iOS: the PostScript name of a bundled font (type.ts `bundledFonts`,',
      '/// registered by `BundledFonts`), or a font built into iOS (`fontFamilies.ios`); nil for the',
      '/// system font.',
      'public var fontName: String? {',
      '  switch self {',
      ...indent(fontNames, 1),
      '  }',
      '}',
    ]),
    '}',
    '',
    '/// The Dynamic Type style a text style follows (type.ts `DynamicTypeStyle`).',
    'public enum DynamicTypeStyle: String, Sendable, CaseIterable {',
    ...indent(dynamicTypeStyles.map((s) => `case ${s}`)),
    '',
    ...indent([
      '/// Point sizes from packages/design, ordered from extra small to accessibility 5.',
      'var pointSizes: [CGFloat] {',
      '  switch self {',
      ...indent(
        dynamicTypeStyles.map(
          (style) => `case .${style}: [${dynamicTypeSizes[style].join(', ')}]`,
        ),
        1,
      ),
      '  }',
      '}',
    ]),
    '}',
    '',
    '/// Haptic feedback kinds (motion.ts `HapticKind`).',
    'public enum HapticKind: String, Sendable, CaseIterable {',
    ...indent(['case impactLight', 'case impactMedium', 'case selection']),
    '}',
    '',
    '/// One step of the type scale (type.ts `TextStyleToken`).',
    'public struct TextStyleToken: Sendable, Equatable {',
    ...indent([
      'public let font: FontRole',
      'public let size: CGFloat',
      'public let lineHeight: CGFloat',
      'public let dynamicType: DynamicTypeStyle',
      '/// Upper bound of the text size multiplier; nil grows as the Dynamic Type style does.',
      'public let maxScale: CGFloat?',
      "/// The weight as a CSS number (400, 500, 600); nil for the family's own.",
      'public let weight: Int?',
      'public let letterSpacing: CGFloat?',
      '/// Use tabular figures so digits line up.',
      'public let tabularNums: Bool',
    ]),
    '}',
    '',
  ]
  return lines.join('\n')
}

/**
 * Writes Tokens.swift.
 * @param folder - The generated folder of the Swift package's module.
 */
export function writeTokens(folder: string): void {
  writeOut(join(folder, 'Tokens.swift'), tokensSwift())
}
