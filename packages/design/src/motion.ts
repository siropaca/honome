/**
 * Motion and haptics. Only three moments get a designed motion with a haptic. These values are
 * the source of truth; docs/design/tokens.md ("動きと振動") mirrors them, so change both in the
 * same commit.
 */

/** Haptic feedback kinds, named after expo-haptics calls. */
export type HapticKind = 'impactLight' | 'impactMedium' | 'selection'

/** A press-like motion: scale from `fromScale` to 1 on a spring. */
export interface PressMotion {
  readonly fromScale: number
  readonly durationMs: number
  /** Spring damping ratio. Close to 1 keeps the overshoot small. */
  readonly dampingRatio: number
  readonly haptic: HapticKind
}

/**
 * Keeping a record: the date stamp is pressed into the strip. The mock reads only `haptic`; the
 * stamp itself is pressed with `press` (weight ink), and the scale, duration and damping here are
 * not used.
 */
export const keepMotion: PressMotion = {
  fromScale: 1.15,
  durationMs: 260,
  dampingRatio: 0.82,
  haptic: 'impactLight',
}

/**
 * Unlocking an achievement: the red stamp is pressed the same way, one beat later. The mock reads
 * only `haptic`; the stamp is pressed with `press` (weight shu).
 */
export const achievementMotion: PressMotion = {
  fromScale: 1.15,
  durationMs: 260,
  dampingRatio: 0.82,
  haptic: 'impactMedium',
}

/**
 * A rank settles: from the pale tentative rank (or empty) to gold. The mock reads only `haptic`;
 * the rank is laid with `press` (weight gold).
 */
export const rankMotion = {
  durationMs: 350,
  dampingRatio: 0.9,
  haptic: 'selection',
} as const satisfies {
  durationMs: number
  dampingRatio: number
  haptic: HapticKind
}

/** Delay before the achievement stamp replaces the date stamp in the strip. */
export const achievementBeatMs = 900

/** With Reduce Motion on, presses become a fade of this length. */
export const reducedMotionFadeMs = 200

/**
 * Quiet motion: small movements outside the three moments above. They never vibrate, stay
 * short and ease out, and turn into a plain fade (or nothing) with Reduce Motion.
 */
export const quietMotion = {
  /** Scale while a card or a print is held down. */
  pressScale: 0.97,
  /** Things that appear (cards, rows, sheets): rise this far while fading in. */
  enterRise: 8,
  enterMs: 260,
  /** Delay between items that appear together (prints in a row, stamps on a page). */
  staggerMs: 45,
  /** Caps the stagger so long lists do not wait. */
  staggerMax: 8,
  /** A selection pill sliding to the chosen tab or view. */
  slideMs: 240,
  /** A feeling stamp being pressed: it sinks a little, then the ink fills it. */
  stampSink: 0.92,
  stampInkMs: 180,
  /** A card leaving after it was answered. */
  exitMs: 220,
} as const

/** How heavy a press is. The same gesture, three colors of the paper: ink, shu, gold. */
export type PressWeight = 'ink' | 'shu' | 'gold'

/**
 * One physics for every stamp: it descends (accelerating), touches (the haptic fires here),
 * then the ink spreads without overshoot. Only the weight changes.
 */
export const press = {
  descendMs: 110,
  spreadMs: 140,
  /** Scale just before touching, so the ink seems to sink into the paper. */
  touchScale: 0.985,
  /** Scale the stamp starts from, per weight. */
  fromScale: { ink: 1.12, shu: 1.22, gold: 1.06 },
  /** Gold type is laid from slightly above. */
  fromY: { ink: 0, shu: 0, gold: -4 },
  /** A press that is not kept (a stamp sent to a friend): the ink stays this long, then lifts. */
  holdMs: 600,
  liftMs: 280,
  /** A stamp pressed in a sheet: the sheet goes down this long after the ink has spread. */
  sheetHoldMs: 220,
} as const

/**
 * A stamp sent to a friend: many of the same emoji rise from the bottom of the screen to the
 * top, as reactions do in other social apps. The maker asked for it: the one motion that is not
 * of the paper (docs/design/direction.md "静かな動き").
 */
export const stampBurst = {
  /** How many rise. */
  count: 14,
  /** Each rises in a time between these. */
  riseMs: { min: 1700, max: 2500 },
  /** Their starts are spread over this. */
  spreadMs: 600,
  /** Size of each emoji. */
  size: { min: 26, max: 46 },
  /** How far each sways left and right while rising. */
  sway: { min: 6, max: 16 },
} as const

/** The quiet "place" motion: paper is laid down from just above, not slid up from below. */
export const place = {
  fromScale: 1.015,
  ms: 260,
} as const

/** Sheets travel from their edge and settle without overshoot. */
export const sheetMotion = { openMs: 380, closeMs: 280 } as const

/**
 * Touch guard and time to show the latest ink under the photo before closing. While the 好み of one
 * dish is open, the other dishes keep only `othersOpacity`.
 */
export const dishFeelingMotion = {
  othersOpacity: 0.12,
  pressGuardMs: 300,
  chosenMs: 260,
  repeatGuardMs: 500,
} as const

/**
 * The card a dish is edited in comes and goes faster than a sheet: it is opened to write in, not
 * to look at. Scrolled, its photo follows the moving paper by a fraction.
 */
export const dishCardMotion = {
  openMs: 240,
  closeMs: 200,
  photoTravel: 0.5,
  pullThreshold: 12,
} as const

/** An enlarged print travels between its grid cell and the photo viewer. */
export const photoMotion = { openMs: 240, closeMs: 200 } as const

/** The meal strip changes its words within its fixed height. */
export const stripMotion = { swapMs: 240, rise: 6 } as const

/** Successful notices are shown for this long while unobstructed. */
export const toastMs = 5000
