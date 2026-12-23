import type { FilmGeometry } from './filmLayout'

/**
 * How the moving sample starts:
 * - playing: from the first dish, already on screen, then the day, without end;
 * - held: drawn at one time (seconds from the start), as it is while running, and not moving on
 *   until the pause control is pressed (`?t=<ms>`, for the patterns' shots);
 * - still: the still sample, the first moment with its record (motion reduced, VoiceOver). It
 *   has no pause control.
 */
export type SampleStart =
  | { readonly kind: 'playing' }
  | { readonly kind: 'held'; readonly at: number }
  | { readonly kind: 'still' }

/** Props of WelcomeFilm. */
export interface WelcomeFilmProps {
  readonly start: SampleStart
  /** Signing in is under way: the sample comes to rest where it is, and goes on when it ends. */
  readonly locked: boolean
  /**
   * A toast stands at the top of the page, where the title is: the title gives way to it, as the
   * films cannot move down to make room (作り手の指摘、2026-12-21).
   */
  readonly toast: boolean
  readonly geometry: FilmGeometry
  /** Shows the films' stills in place of the films (`?nofilm=1`: when a film cannot be read). */
  readonly noFilm: boolean
}

/** Props of FilmStill. */
export interface FilmStillProps {
  /** Which moment of the sample day (sampleDay). */
  readonly moment: number
  readonly width: number
  readonly height: number
  /** Lets its foot go into the ink, as it does over the larger text under it. */
  readonly fade?: boolean
  readonly noFilm: boolean
}
