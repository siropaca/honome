import type { copy } from '@honome/copy'

/**
 * One moment of the sample day on ようこそ (onboarding.md "ようこそ"): a short film that fills the
 * screen, and the record set over it as it comes to rest. The films are Pexels' (free to use),
 * read from Pexels as they are; the iOS app will carry its own, shot for it.
 */
export interface SampleMoment {
  /** Its words in @honome/copy (welcome.sample). */
  readonly words: keyof typeof copy.welcome.sample
  /** The film, 720 × 1280. */
  readonly video: string
  /** The film's still on Pexels, shown until the film can play, or when it cannot be read. */
  readonly poster: string
  /** The day of the record (a fixed day, the same whenever the page is opened), and its time. */
  readonly month: number
  readonly day: number
  readonly hour: number
  readonly minute: number
  /**
   * Where in the film the moment is, in seconds (the honey meets the butter, the tea spreads
   * through the ice, the bowl is set down): the film is there, at its slowest, as its record
   * comes.
   */
  readonly moment: number
  /** How long the moment is on screen before it begins to give way, in seconds. */
  readonly length: number
  /**
   * How far above the foot of the title the film's top edge is, on a tall screen and on a short
   * one (the iPhone SE). The footage has no room above its dish (the honey's glass, the
   * croutons), so the film is set lower, under the title, and the title stands on ink.
   */
  readonly lift: { readonly tall: number; readonly short: number }
  /**
   * The moment, as a point of the film (0 to 1 across and down): where the honey meets the
   * butter, where the tea spreads, where the bowl comes down. A film cut to a box (a still, a
   * book's page) keeps it in the middle; on the iPhone Duo held upright it is kept off the fold
   * and over the record.
   */
  readonly focus: { readonly u: number; readonly v: number }
  /**
   * How far down the film (0 to 1) the dish and the hand holding it reach at the moment, under
   * where the record is set: the film is set so that the record's line stays under it, never on
   * the dish's edge. None for the glass, which fills the frame and is read through.
   */
  readonly reach?: number
  /** A little more grading for a film lit brighter than the others, so they read as one shoot. */
  readonly grade?: string
}

/**
 * The sample records, over two days: honey on toast at home and an iced lemon tea at a café one
 * day, a mushroom potage at a bistro the next evening. Home, a café and a bistro, a dish and a
 * drink on its own; the days are fixed, so the sample reads as a sample whenever it is opened
 * (作り手の判断、2026-12-21).
 */
export const sampleDay: readonly SampleMoment[] = [
  {
    words: 'morning',
    video:
      'https://videos.pexels.com/video-files/5463646/5463646-hd_720_1280_25fps.mp4',
    poster:
      'https://images.pexels.com/videos/5463646/4k-video-glass-products-marmelade-oriental-food-5463646.jpeg?auto=compress&cs=tinysrgb&w=720',
    month: 12,
    day: 21,
    hour: 8,
    minute: 20,
    moment: 7.0,
    length: 3.1,
    lift: { tall: 25, short: 33 },
    focus: { u: 0.52, v: 0.4 },
    reach: 0.552,
  },
  {
    words: 'noon',
    video:
      'https://videos.pexels.com/video-files/14461052/14461052-hd_720_1280_25fps.mp4',
    poster:
      'https://images.pexels.com/videos/14461052/4k-video-black-tea-glass-gourmet-14461052.jpeg?auto=compress&cs=tinysrgb&w=720',
    month: 12,
    day: 21,
    hour: 13,
    minute: 10,
    moment: 2.93,
    length: 2.5,
    lift: { tall: 25, short: 19 },
    focus: { u: 0.55, v: 0.37 },
    grade: 'brightness(.86) contrast(1.06)',
  },
  {
    words: 'night',
    video:
      'https://videos.pexels.com/video-files/5950767/5950767-hd_720_1280_30fps.mp4',
    poster:
      'https://images.pexels.com/videos/5950767/pexels-photo-5950767.jpeg?auto=compress&cs=tinysrgb&w=1080',
    month: 12,
    day: 22,
    hour: 19,
    minute: 30,
    moment: 2.0,
    length: 3.1,
    lift: { tall: 45, short: 49 },
    focus: { u: 0.62, v: 0.4 },
    reach: 0.607,
    grade: 'brightness(.9) contrast(1.05)',
  },
]

/**
 * The same table before the last dish was set on it, where the invitation is set: a frame
 * from the start of the last film, held still (the camera does not move, so only the bowl goes).
 */
export const quietTable = {
  /** The frame of the last film, in seconds. */
  at: 0.3,
  /** How long it stays, in seconds. */
  length: 3.6,
  /**
   * When the film cannot be read: the last film's still shows the empty cloth on its left, set
   * so wide that only this part of it shows and the bowl coming in from the right stays out.
   */
  stillPart: 0.58,
} as const

/** Width over height of every film. */
export const filmAspect = 720 / 1280

/**
 * A day in a narrow note (12/21), as direction.md "組版" writes it there.
 * @param month - Month, 1 to 12.
 * @param day - Day of the month.
 * @returns The day.
 */
export function noteDay(month: number, day: number): string {
  return `${month}/${day}`
}

/**
 * A clock time as the OS writes it in Japanese (8:20, 19:30).
 * @param hour - Hour, 0 to 23.
 * @param minute - Minute.
 * @returns The time.
 */
export function clockTime(hour: number, minute: number): string {
  return `${hour}:${String(minute).padStart(2, '0')}`
}
