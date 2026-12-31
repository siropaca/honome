/**
 * Icon symbols. On iOS the app draws the symbol named in `sf` (Light weight, per
 * docs/design/tokens.md "アイコン (記号)"). On web and Android it draws the SVG below, drawn on a
 * 24 x 24 grid in the same thin manner.
 *
 * A name that starts with `honome.` is a custom symbol: apps/ios/Scripts/gen-ios.ts writes it
 * from the drawing below, and no SF Symbol of that name exists. Any other name is an SF Symbol.
 * This list is the only list of the names. HONOME does not invent its own icons; the exceptions
 * are the four tabs (the OS tab bar turns the SF Symbols of the clock and the two people into
 * their filled forms, so all four are custom symbols drawn in lines: stage 0 tech), the stamps,
 * the logo, and the marks of the top kinds in groupMarks.ts.
 */

/** One drawing element of an icon. Strokes use round caps and joins. */
export type IconElement =
  | {
      readonly el: 'path'
      readonly d: string
      readonly fill?: boolean
      readonly w?: number
    }
  | {
      readonly el: 'circle'
      readonly cx: number
      readonly cy: number
      readonly r: number
      readonly fill?: boolean
      readonly w?: number
    }
  | {
      readonly el: 'rect'
      readonly x: number
      readonly y: number
      readonly width: number
      readonly height: number
      readonly rx?: number
      readonly fill?: boolean
      readonly w?: number
    }

/** An icon: its SF Symbol name and its fallback drawing. */
export interface IconDef {
  readonly sf: string
  readonly elements: readonly IconElement[]
}

/**
 * Names of custom symbols start with this; every other `sf` name is an SF Symbol. The marks of
 * groupMarks.ts are custom symbols too, under groupMarkSymbols.
 */
export const customSymbolPrefix = 'honome.'

/** Default stroke width of icon lines on the 24 grid. */
export const iconStroke = 1.5

const p = (d: string, w?: number): IconElement => ({ el: 'path', d, w })
const fp = (d: string): IconElement => ({ el: 'path', d, fill: true })
const c = (cx: number, cy: number, r: number, w?: number): IconElement => ({
  el: 'circle',
  cx,
  cy,
  r,
  w,
})
const fc = (cx: number, cy: number, r: number): IconElement => ({
  el: 'circle',
  cx,
  cy,
  r,
  fill: true,
})
const r = (
  x: number,
  y: number,
  width: number,
  height: number,
  rx?: number,
  w?: number,
): IconElement => ({ el: 'rect', x, y, width, height, rx, w })

/** Every icon the app uses, by role. */
export const icons = {
  /** Tab: 日々 (a clock: the meals run back in time from today). */
  days: {
    sf: 'honome.tab.days',
    elements: [c(12, 12, 8.5), p('M12 6.5v5.5l3.8 2.3')],
  },
  /**
   * Tab: ライブラリ (a shelf of books: two standing, one leaning, on a line; 作り手の指摘、
   * 2026-12-17). A custom symbol like the other three tabs, so that the OS tab bar does not turn
   * it into a filled form; it has no filled form, and stays in lines on the chosen tab too.
   */
  library: {
    sf: 'honome.tab.library',
    elements: [
      p('M3.5 20.5h17'),
      r(5, 6, 3.6, 14.5, 0.8),
      r(10.2, 4, 3.6, 16.5, 0.8),
      p('m15.6 7.4 3.4-1 3 13.8-3.4.8z'),
    ],
  },
  /** Tab: 友だち. */
  friends: {
    sf: 'honome.tab.friends',
    elements: [
      c(9, 9, 3.2),
      p('M3.5 19c.6-3.2 2.8-5 5.5-5s4.9 1.8 5.5 5'),
      c(16.5, 9.5, 2.6, 1.4),
      p('M16 14.2c2.4 0 4 1.5 4.6 4.3', 1.4),
    ],
  },
  /** Tab: 検索. */
  search: {
    sf: 'honome.tab.search',
    elements: [c(10.5, 10.5, 6, 1.8), p('m15 15 5 5', 1.8)],
  },
  /**
   * A photo that opens large when pressed, at its bottom right: the lens of 検索 with a plus, so it
   * is not read as searching (drawn by Codex, 2026-12-12).
   */
  zoom: {
    sf: 'plus.magnifyingglass',
    elements: [
      c(10.5, 10.5, 6, 1.8),
      p('m15 15 5 5', 1.8),
      p('M8 10.5h5M10.5 8v5', 1.8),
    ],
  },
  /** View: 日 (the day list). */
  viewDays: {
    sf: 'rectangle.grid.1x2',
    elements: [r(4.5, 3.5, 15, 7.5, 1.6), r(4.5, 13, 15, 7.5, 1.6)],
  },
  /** View: カレンダー. */
  calendar: {
    sf: 'calendar',
    elements: [
      r(4.5, 5.5, 15, 14.5, 2),
      p('M4.5 10h15M8.5 3.5v3.5M15.5 3.5v3.5'),
    ],
  },
  /** View: 地図. */
  map: {
    sf: 'map',
    elements: [
      p('m3.5 6.5 5.5-2 6 2 5.5-2v13l-5.5 2-6-2-5.5 2z'),
      p('M9 4.5v13M15 6.5v13'),
    ],
  },
  settings: {
    sf: 'gearshape',
    elements: [
      // Eight even teeth, computed (root circle r7.4, tips r9.6), so every tooth is the same.
      p(
        'M10.27 4.80L10.58 2.51A9.6 9.6 0 0 1 13.42 2.51L13.73 4.80A7.4 7.4 0 0 1 15.87 5.69L17.71 4.28A9.6 9.6 0 0 1 19.72 6.29L18.31 8.13A7.4 7.4 0 0 1 19.20 10.27L21.49 10.58A9.6 9.6 0 0 1 21.49 13.42L19.20 13.73A7.4 7.4 0 0 1 18.31 15.87L19.72 17.71A9.6 9.6 0 0 1 17.71 19.72L15.87 18.31A7.4 7.4 0 0 1 13.73 19.20L13.42 21.49A9.6 9.6 0 0 1 10.58 21.49L10.27 19.20A7.4 7.4 0 0 1 8.13 18.31L6.29 19.72A9.6 9.6 0 0 1 4.28 17.71L5.69 15.87A7.4 7.4 0 0 1 4.80 13.73L2.51 13.42A9.6 9.6 0 0 1 2.51 10.58L4.80 10.27A7.4 7.4 0 0 1 5.69 8.13L4.28 6.29A9.6 9.6 0 0 1 6.29 4.28L8.13 5.69A7.4 7.4 0 0 1 10.27 4.80Z',
        1.4,
      ),
      c(12, 12, 3, 1.4),
    ],
  },
  back: { sf: 'chevron.backward', elements: [p('M14.5 5 8 12l6.5 7', 1.8)] },
  forward: { sf: 'chevron.forward', elements: [p('m9.5 5 6.5 7-6.5 7', 1.8)] },
  down: { sf: 'chevron.down', elements: [p('M5 9.5l7 6.5 7-6.5', 1.8)] },
  more: {
    sf: 'ellipsis',
    elements: [fc(6, 12, 1.6), fc(12, 12, 1.6), fc(18, 12, 1.6)],
  },
  close: { sf: 'xmark', elements: [p('M6 6l12 12M18 6 6 18', 1.8)] },
  check: { sf: 'checkmark', elements: [p('M5 12.5l4.5 4.5L19 7.5', 1.8)] },
  plus: { sf: 'plus', elements: [p('M12 5v14M5 12h14', 1.8)] },
  camera: {
    sf: 'camera',
    elements: [
      p(
        'M4 8.5a2 2 0 0 1 2-2h2.2l1.4-2h4.8l1.4 2H18a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z',
        1.7,
      ),
      c(12, 12.6, 3.4, 1.7),
    ],
  },
  flash: { sf: 'bolt', elements: [p('M13 3 6 13.5h5L10 21l8-11h-5z')] },
  /** フラッシュ off: parted by a slash, not by its color alone. */
  flashOff: {
    sf: 'bolt.slash',
    elements: [
      p('M10.2 7.1 13 3v7h5l-2.1 2.8'),
      p('M13.3 16.4 10 21l1-7.5H6l1.8-2.6'),
      p('M4 4 20 20'),
    ],
  },
  photos: {
    sf: 'photo.on.rectangle',
    elements: [
      r(3.5, 6.5, 14, 12, 2),
      p('M7 4.5h11.5a2 2 0 0 1 2 2V15'),
      p('m4 16.5 4-4 3.5 3.5 2-2 3.5 3.5', 1.4),
    ],
  },
  photo: {
    sf: 'photo',
    elements: [
      r(2.5, 5, 19, 14, 2),
      p('M2.5 17 8 11.8 12 15.8 17 11.5 21.5 17', 1.4),
      c(14.5, 8.7, 1.3, 1.4),
    ],
  },
  iphone: {
    sf: 'honome.iphone.outline',
    elements: [r(6.5, 2.5, 11, 19, 2.6), p('M10.5 5h3')],
  },
  /** A missing photo, with gaps around the slash. */
  photoOff: {
    sf: 'honome.photo.slash',
    elements: [
      p('M8.5 5h11a2 2 0 0 1 2 2v10M15.5 19h-11a2 2 0 0 1-2-2V7'),
      p('M2.5 17 8 11.8 12 15.8M16.1 12.27 17 11.5 21.5 17', 1.4),
      c(14.5, 8.7, 1.3, 1.4),
      p('M4 4 20 20'),
    ],
  },
  /** Wi-Fi is unavailable. */
  wifiOff: {
    sf: 'wifi.slash',
    elements: [
      p(
        'M2.45 8.95A13.5 13.5 0 0 1 4.07 7.57M8.87 5.37A13.5 13.5 0 0 1 21.55 8.95',
      ),
      p(
        'M5.07 11.57A9.8 9.8 0 0 1 6.73 10.23M12.2 8.7A9.8 9.8 0 0 1 18.93 11.57',
      ),
      p('M7.76 14.26A6 6 0 0 1 9.53 13.03'),
      fc(12, 18.5, 1.25),
      p('M4 4 20 20'),
    ],
  },
  /**
   * まとめる (items into one): two lines joining into one, pointing right. Two squares on each
   * other read as copy, and pointing up it read less as a flow (作り手の指摘、2026-12-10). In
   * SwiftUI, the SF Symbol turned a quarter to the right.
   */
  merge: {
    sf: 'arrow.triangle.merge',
    elements: [
      p('M11.5 12H20'),
      p('M16 8l4 4-4 4'),
      p('M3.5 5H5c3.5 0 3 7 6.5 7'),
      p('M3.5 19H5c3.5 0 3-7 6.5-7'),
    ],
  },
  /** 分ける (a meal into two): one line parting in two, the reverse of merge, pointing right. */
  split: {
    sf: 'arrow.triangle.branch',
    elements: [
      p('M3.5 12H8.5'),
      p('M8.5 12c3.5 0 3-7 6.5-7H20'),
      p('M8.5 12c3.5 0 3 7 6.5 7H20'),
      p('M17 2l3 3-3 3'),
      p('M17 16l3 3-3 3'),
    ],
  },
  /** 新しい食事に分ける: a frame with a plus on its corner, a meal of its own. */
  newMeal: {
    sf: 'rectangle.badge.plus',
    elements: [
      p('M12 5.5H5.5Q2.5 5.5 2.5 8.5V16Q2.5 19 5.5 19H16Q19 19 19 16V14.75'),
      p('M14.5 8.5H21.5M18 5V12'),
    ],
  },
  /** To the meal before (移す, まとめる): up, where that meal lies on the page. */
  moveUp: {
    sf: 'arrow.up.to.line',
    elements: [
      p('M4.5 3.5H19.5'),
      p('M12 20.5V7.5M6.75 12.75 12 7.5 17.25 12.75'),
    ],
  },
  /** To the meal after (移す, まとめる): down, where that meal lies on the page. */
  moveDown: {
    sf: 'arrow.down.to.line',
    elements: [
      p('M4.5 20.5H19.5'),
      p('M12 3.5V16.5M6.75 11.25 12 16.5 17.25 11.25'),
    ],
  },
  edit: {
    sf: 'pencil',
    elements: [p('M5 19l1-4L16 5l3 3L9 18z'), p('M14 7l3 3')],
  },
  pin: {
    sf: 'mappin',
    elements: [
      p('M12 21s-6-5.6-6-10.5a6 6 0 0 1 12 0C18 15.4 12 21 12 21z'),
      c(12, 10.5, 2.2),
    ],
  },
  location: {
    sf: 'location',
    elements: [p('M19.5 4.5 4.5 11l6.5 2.5L13.5 20z')],
  },
  home: {
    sf: 'house',
    elements: [
      p('M4.5 11 12 4.5l7.5 6.5'),
      p('M6.5 9.5V19.5h11V9.5'),
      p('M10 19.5v-5h4v5'),
    ],
  },
  /**
   * A shop: where it was eaten or bought. A storefront, not a fork and knife: the fork and knife
   * is the mark of 洋食 on slips (groupMarks.ts), and a shop is also where food is bought.
   */
  shop: {
    sf: 'storefront',
    elements: [
      p(
        'M5 4.5h14l1.5 4.5a2.13 2.13 0 0 1-4.25 0 2.13 2.13 0 0 1-4.25 0 2.13 2.13 0 0 1-4.25 0 2.13 2.13 0 0 1-4.25 0z',
      ),
      p('M5 11.5v9h14v-9'),
      p('M10 20.5v-5h4v5'),
    ],
  },
  share: {
    sf: 'square.and.arrow.up',
    elements: [
      p('M12 3.5v11M8 7l4-4 4 4'),
      p(
        'M8.5 10H6.5A1.5 1.5 0 0 0 5 11.5v7.5a1.5 1.5 0 0 0 1.5 1.5h11a1.5 1.5 0 0 0 1.5-1.5v-7.5a1.5 1.5 0 0 0-1.5-1.5h-2',
      ),
    ],
  },
  download: {
    sf: 'square.and.arrow.down',
    elements: [
      p('M12 3.5v11M8 10.5l4 4 4-4'),
      p(
        'M8.5 10H6.5A1.5 1.5 0 0 0 5 11.5v7.5a1.5 1.5 0 0 0 1.5 1.5h11a1.5 1.5 0 0 0 1.5-1.5v-7.5a1.5 1.5 0 0 0-1.5-1.5h-2',
      ),
    ],
  },
  trash: {
    sf: 'trash',
    elements: [
      p('M4.5 6.5h15M9.5 6.5V4.5h5v2'),
      p('M6.5 6.5l1 13a1.5 1.5 0 0 0 1.5 1.4h6a1.5 1.5 0 0 0 1.5-1.4l1-13'),
      p('M10 10.5v6.5M14 10.5v6.5'),
    ],
  },
  undo: {
    sf: 'arrow.uturn.backward',
    elements: [p('M9 5.5 4.5 10 9 14.5'), p('M4.5 10h10a5 5 0 0 1 0 10h-3')],
  },
  /** 前にも: the earlier records of the same item. */
  previous: {
    sf: 'clock.arrow.circlepath',
    elements: [
      p('M4.5 12a7.5 7.5 0 1 0 2.2-5.3'),
      p('M4.5 4.5v3.2h3.2'),
      p('M12 8v4.5l3 2'),
    ],
  },
  compare: {
    sf: 'arrow.left.arrow.right',
    elements: [
      p('M4.5 8.5h15M15.5 4.5l4 4-4 4'),
      p('M19.5 15.5h-15M8.5 11.5l-4 4 4 4'),
    ],
  },
  bell: {
    sf: 'bell',
    elements: [
      p('M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 2h-15z'),
      p('M10 20.5a2 2 0 0 0 4 0'),
    ],
  },
  message: {
    sf: 'bubble.left',
    elements: [
      p(
        'M6.5 4.5h11a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H11l-4.5 3.5V16.5a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z',
      ),
    ],
  },
  qr: {
    sf: 'qrcode',
    elements: [
      r(4, 4, 6, 6, 1),
      r(14, 4, 6, 6, 1),
      r(4, 14, 6, 6, 1),
      fp(
        'M14 14h2.5v2.5H14zM17.5 17.5H20V20h-2.5zM17.5 14H20v2.5h-2.5zM14 17.5h2.5V20H14z',
      ),
    ],
  },
  person: {
    sf: 'person.crop.circle',
    elements: [
      c(12, 12, 8.5),
      c(12, 10, 2.8),
      p('M7 17.6c1-2 2.8-3.1 5-3.1s4 1.1 5 3.1'),
    ],
  },
  lock: {
    sf: 'lock',
    elements: [r(5.5, 10.5, 13, 10, 2), p('M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5')],
  },
  /**
   * 好みに入れない: a circle with a slash, the mark of 「入れない」. The record stays in 日々 and
   * search, so an eye with a slash (hidden from view) said the wrong thing (作り手の指摘、
   * 2026-12-10). The same mark as block, which means another thing in another place.
   */
  exclude: {
    sf: 'nosign',
    elements: [c(12, 12, 7.5), p('M6.7 6.7l10.6 10.6')],
  },
  /** コピー (a message). */
  copy: {
    sf: 'doc.on.doc',
    elements: [
      r(8.5, 8.5, 11, 12, 2),
      p('M15.5 8.5V6a2 2 0 0 0-2-2h-7a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h2'),
    ],
  },
  report: {
    sf: 'flag',
    elements: [p('M5.5 21V4'), p('M5.5 4.5h11l-2 4 2 4h-11')],
  },
  block: { sf: 'nosign', elements: [c(12, 12, 7.5), p('M6.7 6.7l10.6 10.6')] },
  info: {
    sf: 'info.circle',
    elements: [c(12, 12, 8), p('M12 11v5'), fc(12, 8, 0.9)],
  },
  caution: {
    sf: 'exclamationmark.circle',
    elements: [c(12, 12, 8), p('M12 8v5'), fc(12, 16, 0.9)],
  },
  mail: { sf: 'envelope', elements: [r(3.5, 6, 17, 12, 2), p('M4 7l8 6 8-6')] },
  album: {
    sf: 'book',
    elements: [
      p(
        'M12 6.5c-2-1.5-4.5-2-7.5-2v14c3 0 5.5.5 7.5 2 2-1.5 4.5-2 7.5-2v-14c-3 0-5.5.5-7.5 2z',
      ),
      p('M12 6.5v14'),
    ],
  },
  arrowRight: {
    sf: 'arrow.right',
    elements: [p('M4.5 12h15M14 6.5l5.5 5.5-5.5 5.5')],
  },
  sort: {
    sf: 'arrow.up.arrow.down',
    elements: [
      p('M8 19.5v-15M4.5 8 8 4.5 11.5 8'),
      p('M16 4.5v15M12.5 16l3.5 3.5 3.5-3.5'),
    ],
  },
} as const satisfies Record<string, IconDef>

/** Names of the icons. */
export type IconName = keyof typeof icons
