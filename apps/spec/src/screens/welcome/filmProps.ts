import type { FilmGeometry } from './filmLayout'

/**
 * How the moving sample starts:
 * - opening: from the launch screen (its paper and its logo), then the day, without end;
 * - again: from the first dish, with no opening (after ログアウト, and when signing in stopped);
 * - held: drawn at one time (seconds from the start), as it is while running, and not moving on
 *   until the pause control is pressed (`?t=<ms>`, for the patterns' shots);
 * - still: the still sample, the first moment with its record (motion reduced, VoiceOver). It
 *   has no pause control.
 */
export type SampleStart =
  | { readonly kind: 'opening' }
  | { readonly kind: 'again' }
  | { readonly kind: 'held'; readonly at: number }
  | { readonly kind: 'still' }

/**
 * Whether the launch screen's light paper is still behind each mark over it, each told as the
 * paper's soft edge passes it: the status bar, the home indicator and the consent are the
 * paper's ink until then; Sign in with Apple's black outline fades as the edge goes by it.
 */
export interface PaperOver {
  readonly status: boolean
  readonly home: boolean
  readonly consent: boolean
  /** How strongly the outline shows, 0 to 1 (in tenths). */
  readonly appleEdge: number
}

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
  /** The paper is the light one (the launch screen's paper, drawn away at the start). */
  readonly light: boolean
  /** Shows the films' stills in place of the films (`?nofilm=1`: when a film cannot be read). */
  readonly noFilm: boolean
  /** Told when the paper leaves (or is back under) one of the marks over it. */
  readonly onPaper: (paper: PaperOver) => void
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
