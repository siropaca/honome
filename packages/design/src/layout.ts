/**
 * Spacing, radius, line and photo tokens. These values are the source of truth;
 * docs/design/tokens.md mirrors them, so change both in the same commit.
 */

/** Spacing steps on a 4pt grid. Closer things sit tighter: 8 < 12 < 20 < 24 < 40. */
export const space = {
  space1: 4,
  space2: 8,
  space3: 12,
  space4: 16,
  space5: 20,
  space6: 24,
  space8: 32,
  space10: 40,
} as const

/** Names of the spacing steps. */
export type SpaceName = keyof typeof space

/**
 * How the spacing steps grow when the text is made larger, so that large text keeps its air
 * (docs/design/tokens.md "余白"). For each step body text grows past its default size, the
 * spaces grow by `rate` of it (half as fast, so the page is not pushed apart), and they stop
 * growing `limit` steps past the default (from three times body's default size, where they are
 * twice their default). Smaller text than the default leaves them as they are.
 */
export const spaceGrowth = { limit: 2, rate: 0.5 } as const

/**
 * The multiplier of a spacing step at a text size (the rule of `spaceGrowth`).
 * @param bodyRatio - How much body text grows against the default text size (1 at the default).
 * @returns The multiplier, 1 at the default size and below.
 */
export function spaceGrowthFactor(bodyRatio: number): number {
  return (
    1 +
    Math.min(Math.max(bodyRatio - 1, 0), spaceGrowth.limit) * spaceGrowth.rate
  )
}

/**
 * A spacing step grown with the text size and rounded to a whole point, as the spec mock lays
 * it out (`useSpace`) and the iOS app does (`Tokens.Space.scaled`). Shared cases:
 * packages/design/cases/scaledSpace.json.
 * @param space - The step at the default text size, in points.
 * @param bodyRatio - How much body text grows against the default text size (1 at the default).
 * @returns The step in points.
 */
export function scaledSpace(space: number, bodyRatio: number): number {
  return Math.round(space * spaceGrowthFactor(bodyRatio))
}

/** Corner radii of paper surfaces and the controls laid out by HONOME. */
export const radius = {
  /** Photos keep near-square corners, like a printed photo. */
  radiusPhoto: 3,
  /** Surfaces on the paper (the feeling card and other slips). */
  radiusSlip: 6,
  /**
   * Fields on the paper (name, memo, contact) and the search field inside a sheet (place, kind).
   * The search tab's field is the OS glass.
   */
  radiusField: 12,
  /** Upper corners of a sheet rising from the bottom, clear of the grabber. */
  radiusSheet: 34,
  /** Glass notices and toasts read as a capsule on one line. */
  radiusPanel: 22,
  /** Half the standard button height, so the ends are round on one line. */
  radiusButton: 26,
  /** Compact feeling choices keep softer corners than a photo print. */
  radiusCard: 14,
  /** The arrange dock follows the bottom display corners where a safe area exists. */
  radiusDock: 40,
  /** The arrange dock on a flat bottom edge can use a tighter corner. */
  radiusDockFlush: 26,
} as const

/** Line widths. */
export const line = {
  hairline: 1,
  ruleStrong: 1,
  noteRule: 1.5,
} as const

/** Photo aspect ratios (width / height). */
export const photo = {
  /** Thumbnails everywhere photos are lined up. */
  photoSquare: 1,
  /** HONOME's camera captures 3:4 (portrait). */
  photoCapture: 3 / 4,
} as const

/**
 * Between prints lined up in a list (the day's prints, a friend's meal, search results): one
 * step everywhere, so a page of prints reads as one album (作り手の判断).
 */
export const printGap: SpaceName = 'space2'

/**
 * Between a mark and its words in a button or a link (撮る, 編集する, 前にも), in points: one
 * value everywhere, so every mark sits as close to its words. 12pt read as two things side by
 * side (2026-12-10, the maker: ゴールドのテキストボタンはアイコンとテキストの間隔をもう少し狭めて。
 * 標準化して), and 6pt, between the steps of the grid, keeps the mark and the words one label
 * (the maker: 6ptでいいかも). It grows with the text, as the spacing steps do.
 */
export const iconLabelGap = 6

/** Between a section title and the ink rule beneath it. */
export const sectionHeadingGap = 6

/**
 * How tall a mark is beside its words, as a ratio of the words' size: 20pt beside 17pt body,
 * 18pt beside 15pt subhead, 16pt beside 13pt footnote.
 */
export const iconLabelRatio = 1.2

/** Between full-width buttons stacked one above the other (完了 / 続けて QR コードを表示). */
export const buttonStackGap: SpaceName = 'space3'

/**
 * Between a button of words and the full-width button under it, from edge to edge of what takes
 * a press. With less, a press meant for the words (場所を変更) lands on the button (保存).
 */
export const pressGap: SpaceName = 'space8'

/** Maximum width of a full-width action on an open page. */
export const controlMaxWidth = 480

/**
 * Between the buttons held at the foot of a page and the words read under them (the consent
 * under ようこそ's two sign-in buttons, the line under ログアウト): wider than between the
 * buttons themselves, so the words read as a note on all of them and not as part of the last
 * button (作り手の指摘、2026-12-21、「ボタンとリンクが近すぎる」).
 */
export const footNoteGap: SpaceName = 'space5'

/** Screen side margin (space5). */
export const screenMargin = space.space5

/**
 * The least room under what is fixed to the bottom of a screen (buttons, a field, a caption,
 * the bar of the album): it keeps max(safe area bottom, this). Phones with a home button (the
 * iPhone SE) have no safe area at the bottom, so without it the last line touches the edge or
 * falls off the screen. The same 12pt the tab bar keeps there. It does not grow with the text.
 */
export const bottomEdgeMin = space.space3

/**
 * Left inset inside a capsule (いまの食事の帯), the same whatever comes first: deep enough that
 * prints, slips and text clear the round end, and stamps keep the same line (作り手の判断).
 * `regular` is the strip above the tab bar, `inline` the strip folded into the tab bar (v0.1 only).
 */
export const capsuleInset = { regular: 18, inline: 12 } as const

/**
 * Height of the wordmark HONOME at the top left of each tab's first page, in points: the height
 * of the box of logo.ts `logoWordmark`. The lockup on the launch screen sets its wordmark at this
 * height too, so that the logo keeps its size as the launch screen gives way to the first page.
 * The same on every device, and it does not grow with the text.
 */
export const wordmarkHeight = 19
