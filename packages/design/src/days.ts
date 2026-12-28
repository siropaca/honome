import { space } from './layout.ts'
import { textStyles } from './type.ts'

/** Steps specific to 日々 and the page of a meal, measured from the stage 4 sketches. */
export const daysText = {
  date: { ...textStyles.footnote, font: 'mincho', size: 14, lineHeight: 22 },
  month: { ...textStyles.name, font: 'minchoBold', size: 17 },
  place: { ...textStyles.heading, font: 'minchoBold', lineHeight: 26 },
  memoPreview: { ...textStyles.footnote, font: 'mincho', lineHeight: 20 },
  /** The note written by hand over the ＋ before the first record. */
  handNote: { ...textStyles.name, size: 16, lineHeight: 25 },
  mealTitle: { ...textStyles.title, size: 26, lineHeight: 36 },
  mealMemo: { ...textStyles.name, lineHeight: 28 },
  memoField: { ...textStyles.name, size: 17, lineHeight: 30 },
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
  mealNav: 58,
  memoPhotos: 168,
  memoPhotoGap: 2,
} as const

/** Shape of the month thumb in the days sketch. */
export const monthThumb = {
  height: 48,
  handle: 52,
  inset: space.space5,
  gap: 6,
  icon: 16,
  iconGap: 2,
} as const
