/** Sizes of the controls HONOME places on paper or photos. */
export const touch = {
  /** Keeps round controls and the height of text actions easy to tap. */
  touchLeast: 44,
  /** Gives wide actions and settings rows the same baseline height. */
  buttonHeight: 52,
  /** Leaves room for the search prompt and the clear action inside the field. */
  searchFieldHeight: 50,
} as const

/**
 * Symbol sizes by placement: the side of the square a symbol stands in, like the 24-unit square of
 * icons.ts. Symbols beside a label instead follow iconLabelRatio.
 */
export const symbol = {
  /** The point size of an SF Symbol that looks as large as our artwork in a square of 1. */
  systemRatio: 0.78,
  /** Centers the symbol with room around it in a round control. */
  button: 20,
  /** Leaves the words of a settings or action row visually dominant. */
  row: 18,
  /** A compact notice, its opening arrow, or the mark on a photo. */
  notice: 16,
  /** Opens a row without drawing attention away from its name. */
  chevron: 16,
  /** Fits the arrow inside a compact field or menu trigger. */
  chevronDown: 14,
  /** A notice lead spans nearly the height of the first line, like the spec mock. */
  noticeLead: 20,
  /** Fits the film playback mark within its small overlay. */
  playback: 13,
  /** Status artwork in the full-size photo placeholder. */
  photoStatus: 28,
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
  /** Sets a caution apart from other rows without drowning out the text. */
  cautionFill: 0.08,
  /** Gives the caution box a legible boundary on paper. */
  cautionRule: 0.45,
  /** Keeps a thumbnail visible through its count badge. */
  countOnPhoto: 0.52,
  /** Keeps the selection ring legible over both light and dark photos. */
  photoThumbRing: 0.65,
  photoThumbRingShadow: 0.55,
  /** Shows a choice over a photo before and after selection. */
  arrangePickIdle: 0.24,
  arrangePickSelected: 0.92,
  /** The first sample record is equally faint in the list and the strip. */
  exampleRecord: 0.3,
  /** Later sample records fade into the page while remaining visible. */
  exampleRecordStep: 0.11,
  exampleRecordMinimum: 0.08,
  /** The selected side inside a glass choice. */
  selectedOnGlass: 0.24,
  /** A lighter selection on glass over light paper. */
  selectedOnLightPaperGlass: 0.12,
  /** The OS's own secondary color is too faint for a small line on glass over a photo. */
  quietOnGlass: 0.75,
  /** Keeps the picture visible under the arrangement selection wash. */
  arrangeSelectedPhoto: 0.32,
  /** Outlines the floating feeling chooser against the page. */
  feelingPanelRule: 0.14,
  /** Keeps the camera's reflected edges darker than the captured area. */
  finderShade: 0.86,
} as const

/** The open frame and symbol shown before a print or a written name fills the space. */
export const emptyPhotoFrame = {
  side: 104,
  cornerInset: 1,
  cornerShare: 0.17,
  cornerWidth: 1.25,
  symbolShare: 0.4,
} as const

/** A thin handle with room above the first row of a sheet. */
export const grabber = { width: 36, height: 5, levelHeight: 28 } as const

/** Marks and edges drawn over photographs and written names. */
export const photoOverlay = {
  zoomMarkDiameter: 28,
  arrangePickInset: 7,
  stripPrintSeam: 1.5,
  watermarkShare: 0.4,
  watermarkMinimumSide: 48,
  /** Beneath this size the slip uses its symbol in place of the name. */
  slipSymbolSide: 60,
  slipSymbolShare: 0.52,
  slipSymbolOpacity: 0.82,
  /** The named square beside a dish in a spread’s left-page list. */
  slipSummarySide: 72,
  slipNameShare: 0.15,
  slipNameMinimum: 9,
  slipMinimumShare: 0.082,
  slipNameLeading: 1.42,
  slipHorizontalInsetShare: 0.1,
  slipVerticalInsetShare: 0.08,
  slipFourLinesSide: 100,
  slipBandMinimumHeight: 180,
} as const

/** Placement of floating navigation controls relative to the display and its safe area. */
export const floatingControl = {
  /** Lines up a control without the Duo rail with the outer navigation margin. */
  navBarInset: 16,
  /**
   * Under the clock, level with the OS's back button and the logo of 日々, so that the control stays
   * in place from one page to the next.
   */
  topInset: 10,
  /** From the right edge to the line through the OS clock and tabs on the Duo rail. */
  railCenter: 48,
  /** Matches the upper control on the existing meal sheet before reserved regions are applied. */
  railTop: 148,
  /** Keeps a little air between the control and a reserved display region. */
  occlusionGap: 2,
} as const

/** Shadows of custom floating surfaces, which sit at different depths. */
export const surfaceShadow = {
  /** The low dock casts a soft shadow upwards onto the arrange page. */
  arrangeDock: { opacity: 0.12, radius: 14, y: -2 },
  /** The feeling chooser sits above the photo and casts down across it. */
  feelingPanel: { opacity: 0.22, radius: 13, y: 8 },
  /** Makes the shutter stand out over the finder. */
  cameraShutter: { opacity: 0.35, radius: 10, y: 1 },
  /** The addition control casts ink onto the OS accessory. */
  stripAdd: { opacity: 0.22, radius: 8, y: 6 },
} as const

/** The gold addition control scales with the accessory height assigned by the OS. */
export const stripAdd = {
  heightInset: 12,
  symbolRatio: 0.52,
  artworkSpan: (14 + 1.8) / 24,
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

/** Geometry and press response of the camera's dedicated shutter. */
export const cameraShutter = {
  diameter: 72,
  ring: 3.5,
  pressedScale: 0.86,
} as const
