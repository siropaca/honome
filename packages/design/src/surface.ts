/** Sizes of the controls HONOME places on paper or photos. */
export const touch = {
  /** Keeps round controls and the height of text actions easy to tap. */
  touchLeast: 44,
  /** Gives wide actions and settings rows the same baseline height. */
  buttonHeight: 52,
  /** Leaves room for the search prompt and the clear action inside the field. */
  searchFieldHeight: 50,
} as const

/** Symbol sizes by placement. Symbols beside a label instead follow iconLabelRatio. */
export const symbol = {
  /** Centers the symbol with room around it in a round control. */
  button: 20,
  /** Leaves the words of a settings or action row visually dominant. */
  row: 18,
  /** A compact notice, its opening arrow, or the mark on a photo. */
  notice: 16,
  /** Opens a row without drawing attention away from its name. */
  chevron: 13,
  /** Fits the arrow inside a compact field or menu trigger. */
  chevronDown: 12,
  /** A notice lead spans nearly the height of the first line, like the spec mock. */
  noticeLead: 20,
  /** Fits the film playback mark within its small overlay. */
  playback: 10,
} as const

/** Opacity of controls and overlays, independent of the OS glass material. */
export const opacity = {
  /** A disabled control remains legible without looking ready. */
  disabled: 0.3,
  /** Dims words and the filled background together under a press. */
  pressedFill: 0.85,
  /** Gives feedback without adding a surface behind a text action. */
  pressedWords: 0.6,
  /** Keeps the page visible but distinct behind a sheet. */
  behindSheet: 0.28,
  /** Makes the grabber apparent without competing with the sheet heading. */
  grabber: 0.6,
  /** Gives controls on the camera and photo preview a legible tint. */
  glassOnPhoto: 0.62,
  /** Gives notices enough ground for several lines over a photo. */
  noticeOnPhoto: 0.82,
  /** Keeps a thumbnail visible through its count badge. */
  countOnPhoto: 0.52,
  /** The first sample record is equally faint in the list and the strip. */
  exampleRecord: 0.3,
  /** Later sample records fade into the page while remaining visible. */
  exampleRecordStep: 0.11,
  exampleRecordMinimum: 0.08,
  /** Keeps the welcome scene recognizable behind the legal card. */
  legalSheetBackdrop: 0.22,
} as const

/** A thin handle with room above the first row of a sheet. */
export const grabber = { width: 36, height: 5, levelHeight: 28 } as const

/** A small round backdrop for the zoom symbol, shared by all three photo surfaces. */
export const photoOverlay = { zoomMarkDiameter: 28 } as const

/** Placement of floating navigation controls relative to the display and its safe area. */
export const floatingControl = {
  /** Lines up a control without the Duo rail with the outer navigation margin. */
  navBarInset: 16,
  /** Clears the top of the safe area without lowering the rest of the page. */
  topInset: 4,
  /** From the right edge to the line through the OS clock and tabs on the Duo rail. */
  railCenter: 48,
  /** Matches the upper control on the existing meal sheet before reserved regions are applied. */
  railTop: 148,
  /** Keeps a little air between the control and a reserved display region. */
  occlusionGap: 2,
} as const

/** Shadows for controls and panels that sit at different depths. */
export const surfaceShadow = {
  /** The low dock casts a soft shadow upwards onto the arrange page. */
  arrangeDock: { opacity: 0.12, radius: 14, y: -2 },
  /** The feeling chooser sits above the photo and casts down across it. */
  feelingPanel: { opacity: 0.22, radius: 13, y: 8 },
  /** The addition control casts ink onto the OS accessory. */
  stripAdd: { opacity: 0.22, radius: 8, y: 6 },
} as const

/** The gold addition control scales with the accessory height assigned by the OS. */
export const stripAdd = {
  heightInset: 12,
  symbolRatio: 0.52,
  artworkSpan: (14 + 1.8) / 24,
  systemSpan: 0.78,
  edgeWidth: 0.75,
  edgeOpacity: 0.3,
} as const

/** Visual levels used over the welcome film. */
export const welcomeFilmVisual = {
  playbackDiameter: 30,
  playbackGround: 0.35,
  playbackEdge: 0.5,
  recordInk: 0.87,
  recordTracking: 0.9,
  bottomFade: 0.55,
} as const
