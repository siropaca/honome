import { textStyles } from './type.ts'

/** Steps specific to 日々 and the page of a meal, measured from the stage 4 sketches. */
export const daysText = {
  date: { ...textStyles.footnote, font: 'mincho', size: 14, lineHeight: 22 },
  /** The month's number while the thumb is held. */
  monthHeld: { ...textStyles.rank, size: 28, lineHeight: 28, maxScale: 1 },
  place: { ...textStyles.heading, font: 'minchoBold', lineHeight: 26 },
  memoPreview: { ...textStyles.footnote, lineHeight: 20 },
  /** The note written by hand over the ＋ before the first record. */
  handNote: { ...textStyles.name, size: 16, lineHeight: 25 },
  mealTitle: { ...textStyles.title, size: 26, lineHeight: 36 },
  dishTitle: {
    ...textStyles.name,
    font: 'minchoBold',
    size: 19,
    lineHeight: 28,
  },
} as const

/** Geometry of the rows and the memo card in the approved sketches. */
export const daysLayout = {
  header: 64,
  dateGap: 10,
  dayGap: 36,
  lineGap: 6,
  printReserve: 52,
  mealNav: 68,
  memoPhotos: 168,
  memoPhotoGap: 2,
  /** The most paper, as a share of the page, added under the last dish to bring its photo to the top. */
  endRoom: 0.17,
} as const

/**
 * The month thumb: a hairline from the right edge, with the month over it and the year under it.
 * While it is held it rises above the finger, and a scale of the months comes out of the edge.
 */
export const monthThumb = {
  /** From the safe area to the first month of the scale, clear of the gear while held. */
  top: 97,
  /** The most a month takes on the scale. */
  step: 32,
  /** How far the month stands above the finger. */
  lift: 44,
  line: 56,
  lineWeight: 1,
  tick: 7,
  tickWeight: 0.75,
  /** Paper around a tick, which parts it from a photo. */
  tickEdge: 1,
  /** Between the hairline and the words over and under it. */
  textGap: 4,
  /** Paper around the words, just enough to read them over a photo. */
  slip: 4,
  slipRadius: 3,
  /** Where a finger takes hold of it. */
  hitWidth: 64,
  hitHeight: 48,
  maxScale: 1.2,
} as const
