import { copy } from '@honome/copy'
import {
  logoLockupHorizontal,
  logoWordmark,
  screenMargin,
  textStyles,
  wordmarkHeight,
} from '@honome/design'
import { bookPages } from '../../frame/pages'
import { contentWidth, type ScreenLayout } from '../../frame/screen'
import { filmAspect, sampleDay } from '../../mock/welcome'
import { tableCard } from './film'

/**
 * Where the parts of ようこそ's moving sample sit on one screen (r6-loop.md "縦の並び"). The
 * numbers are the sketch's, on the iPhone 16 (393 × 852) and the iPhone SE (375 × 667); other
 * screens take the tall or the short set. Opened like a book (the iPhone Duo), the films are the
 * left page and the title and the way in are the right page.
 */

/** A box, in points. */
export interface Rect {
  readonly x: number
  readonly y: number
  readonly w: number
  readonly h: number
}

/** The film's dark ground, under the films and behind the title: a shade darker than the ink. */
export const filmGround = '#0E0B08'

/**
 * The film's ground with an alpha.
 * @param alpha - 0 to 1.
 * @returns An rgba().
 */
function ground(alpha: number): string {
  return `rgba(14, 11, 8, ${alpha.toFixed(3)})`
}

/** The welcome's vertical title: the symbol, the wordmark under it, 味の記録帳 under that. */
export interface TitlePlace {
  /** Its middle, across. */
  readonly cx: number
  readonly top: number
  readonly symbol: number
  readonly symbolGap: number
  readonly wordmark: number
  /** Half the wordmark's height, between the wordmark and 味の記録帳 (docs/design/logo). */
  readonly taglineGap: number
}

/** Where everything of the moving sample sits, on the screen (points from its top left). */
export interface FilmGeometry {
  readonly width: number
  readonly height: number
  /** Where the films are: the whole page, or the left page of a book. */
  readonly media: Rect
  /** Each card's film in the media box: the moments', then the quiet table's. */
  readonly fits: readonly Rect[]
  /** How long each film comes out of the ink at its top edge, and goes into it at its foot. */
  readonly feathers: readonly (readonly [number, number])[]
  /** The two gradients over the films that help the words read, as one CSS background. */
  readonly shade: string
  readonly title: TitlePlace
  /** Where the title's wordmark starts: the launch screen's, in its horizontal lockup. */
  readonly launch: {
    readonly x: number
    readonly y: number
    readonly h: number
  }
  /**
   * The record: its top, its middle across, the gap between its two lines (when and where, then
   * the name), and the short screen's smaller name.
   */
  readonly record: {
    readonly top: number
    readonly cx: number
    readonly gap: number
    readonly short: boolean
  }
  /**
   * The invitation on the empty table, in the middle of the screen: its middle across, its box,
   * its lines (broken after each 「、」), its type, and whether it fits between
   * the title and the foot at all (when it does not, the page takes the still layout of the
   * larger text sizes instead).
   */
  readonly invite: {
    readonly cx: number
    readonly top: number
    readonly width: number
    readonly height: number
    readonly lines: readonly string[]
    readonly size: number
    readonly lineHeight: number
    readonly fits: boolean
  }
  /** The middle of the pause control. */
  readonly pause: { readonly x: number; readonly y: number }
  /**
   * The heights at which the launch screen's paper is told to have passed each mark over it:
   * the status bar, Sign in with Apple's outline, the consent, the home indicator. Each turns
   * to the film's colors as the paper's edge passes it.
   */
  readonly paper: {
    readonly status: number
    readonly apple: number
    readonly consent: number
    readonly home: number
  }
}

/** Where the foot of the page is, measured once it is laid out. */
export interface FootPlace {
  /** The top of the buttons (as when they are the two sign-in buttons). */
  readonly buttonsTop: number
  /** The right edge of the buttons. */
  readonly right: number
  /** The middle of Sign in with Apple, and of the consent. */
  readonly appleMid: number
  readonly consentMid: number
}

/** A screen at most this tall takes the short set (the iPhone SE, the Duo closed). */
const shortMax = 700

/** The title, tall and short (the symbol drawn in its simple form under 32, docs/design/logo). */
const titles = {
  tall: { symbol: 40, symbolGap: 8, wordmark: 22, taglineGap: 11 },
  short: { symbol: 28, symbolGap: 5, wordmark: 17, taglineGap: 8 },
} as const

/** How long the films take to come out of the ink under the title, from the wordmark's top. */
const titleInkFade = { tall: 230, short: 160 } as const

/** How long a film set lower than the top comes out of the ink, and goes into it at its foot. */
const featherLength = { tall: [110, 40], short: [70, 30] } as const

/**
 * The invitation's type: the Mincho of the dishes' names, open between its letters
 * (作り手の指摘、2026-12-21、「少しカーニングは広げて」).
 */
const inviteType = {
  tall: { size: 22, lineHeight: 34 },
  short: { size: 18, lineHeight: 28 },
} as const

/** Between the invitation's letters, as a share of their size. */
export const inviteTracking = 0.14

/**
 * How far right of the middle the invitation is set, as a share of its size: its lines end in
 * 「、」 and 「。」, whose ink sits at the left of their box, and the space after its last letter
 * is open too, so set in the true middle it reads as leaning left (作り手の指摘、2026-12-21、
 * 「、と。が右側にあって、文章が左に寄ってるように見えるので、気持ち右に寄せて」).
 */
const inviteHang = 0.3

/** The invitation keeps this far under the title and over the two sign-in buttons. */
const inviteGap = { title: 30, foot: 24 } as const

/**
 * The invitation's lines, set across: it breaks after each 「、」 (作り手の指摘、2026-12-21、
 * 「なんで改行なくしたの。改行させて」).
 */
const inviteLines = copy.welcome.invitation.replace(/、/g, '、\n').split('\n')

/**
 * How wide the invitation's longest line is: its letters are all full width in the Mincho.
 * @param size - The type's size.
 * @returns Its width.
 */
function inviteWidth(size: number): number {
  const longest = Math.max(...inviteLines.map((line) => [...line].length))
  return longest * size * (1 + inviteTracking)
}

/** Between the record's line of when and where and its name under it. */
const recordGap = { tall: 2, short: 1 } as const

/**
 * The record's height: the line of when and where, the gap, and the name (its letters' height,
 * to the foot of which the record is set).
 */
const recordLine = {
  tall: textStyles.footnote.lineHeight + recordGap.tall + 22,
  short: textStyles.footnote.lineHeight + recordGap.short + 19,
} as const

/**
 * Between the foot of the record's name and the top of the buttons: the record stands just over
 * them, low on the film (作り手の指摘、2026-12-21、「位置はもう少し下でいいかも」). A notice over
 * the buttons comes where the record stands, so the record gives way to it (WelcomeFilm).
 */
const recordOverButtons = { tall: 32, short: 26 } as const

/** Between the lowest edge of a dish (or the hand holding it) and the top of the record's line. */
const reachGap = 14

/**
 * On the iPhone Duo held upright, each moment's point keeps this far from the fold, and this far
 * over the record's line; the invitation keeps inviteFoldGap from the fold.
 */
const foldGuard = 40
const overRecord = 40
const inviteFoldGap = 16

/** On the iPhone Duo held upright, the films' top, as far over the title's foot as a phone's. */
const foldLift = 25

/** How far the films' shared top is looked for from foldLift's, either way. */
const foldSearch = 200

/** Room between the record's line and the foot of a book's film page. */
const bookRecordFoot = 32

/**
 * The height of a film set this wide.
 * @param w - Its width.
 * @returns Its height.
 */
function filmHeightOf(w: number): number {
  return w / filmAspect
}

/**
 * The box a film fills so that a point of it is as near the box's middle as it can be.
 * @param focus - The point, 0 to 1 across and down.
 * @param w - The box's width.
 * @param h - The box's height.
 * @returns The film's box, in the box's coordinates.
 */
export function coverFit(
  focus: { readonly u: number; readonly v: number },
  w: number,
  h: number,
): Rect {
  const s = Math.max(w / 720, h / 1280)
  const fw = 720 * s
  const fh = 1280 * s
  return {
    x: Math.min(0, Math.max(w - fw, w / 2 - focus.u * fw)),
    y: Math.min(0, Math.max(h - fh, h / 2 - focus.v * fh)),
    w: fw,
    h: fh,
  }
}

/**
 * A gradient from a list of [height, strength] points, eased between them and sampled every
 * 12pt, so it has no visible edge.
 * @param points - The points, top to bottom.
 * @returns CSS gradient stops, as [height, strength].
 */
function shadeStops(
  points: readonly (readonly [number, number])[],
): [number, number][] {
  const first = points[0] ?? [0, 0]
  const last = points[points.length - 1] ?? first
  /**
   * The strength at a height.
   * @param y - The height.
   * @returns The strength.
   */
  function at(y: number): number {
    for (let i = 1; i < points.length; i++) {
      const [y1, a1] = points[i] ?? last
      if (y <= y1) {
        const [y0, a0] = points[i - 1] ?? first
        const p = (y - y0) / (y1 - y0)
        return a0 + (a1 - a0) * p * p * (3 - 2 * p)
      }
    }
    return last[1]
  }
  const stops: [number, number][] = []
  for (let y = first[0]; y < last[0]; y += 12) stops.push([y, at(y)])
  stops.push([last[0], last[1]])
  return stops
}

/**
 * One gradient as CSS.
 * @param stops - Its stops.
 * @returns A linear-gradient().
 */
function gradientCss(stops: readonly (readonly [number, number])[]): string {
  return `linear-gradient(to bottom, ${stops.map(([y, a]) => `${ground(a)} ${y.toFixed(1)}px`).join(', ')})`
}

/**
 * Lays out the moving sample on a screen.
 * @param screen - The screen.
 * @param foot - Where the foot of the page is (an estimate until it is measured).
 * @returns The geometry.
 */
export function filmGeometry(
  screen: ScreenLayout,
  foot: FootPlace,
): FilmGeometry {
  const pages = bookPages(screen)
  const W = screen.width
  const H = screen.height
  const short = !pages && H <= shortMax
  const size = short ? 'short' : 'tall'
  const page = pages ? pages.right : { left: 0, width: contentWidth(screen) }
  const media: Rect = pages
    ? { x: 0, y: 0, w: pages.left.width, h: H }
    : { x: 0, y: 0, w: contentWidth(screen), h: H }

  // The title, at the top of the page, under the clock.
  const t = titles[size]
  const title: TitlePlace = {
    cx: page.left + page.width / 2,
    top: screen.top + (pages ? 24 : 8),
    ...t,
  }
  const wordmarkTop = title.top + t.symbol + t.symbolGap
  const titleBottom =
    wordmarkTop + t.wordmark + t.taglineGap + textStyles.caption.lineHeight

  // The launch screen's lockup, in the middle of the whole screen, as /launch draws it.
  const k = wordmarkHeight / 100
  const lockupX = W / 2 - (logoLockupHorizontal.width * k) / 2
  const lockupY = H / 2 - (logoLockupHorizontal.height * k) / 2
  const launch = {
    x: lockupX + logoLockupHorizontal.wordmark.translateX * k,
    y: lockupY + logoLockupHorizontal.wordmark.translateY * k,
    h: wordmarkHeight,
  }

  // The record: just over the buttons (a notice comes in its place, and it gives way to one); on
  // a book's film page, near its foot.
  const lineH = recordLine[size]
  const recordBottom = pages
    ? H - Math.max(screen.bottom, 12) - bookRecordFoot
    : foot.buttonsTop - recordOverButtons[size]
  const recordTop = recordBottom - lineH

  // The films: under the title on a page, set lower as each needs; filling a book's left page.
  const fold = screen.fold?.axis === 'horizontal' ? screen.fold : undefined
  const filmW = media.w
  const filmH = filmHeightOf(filmW)
  /**
   * Held upright, the iPhone Duo's fold runs across the middle. The films share one top, so the
   * ink under the title is as deep for every dish, the nearest to a phone's for which every
   * moment's point is off the fold and over the record's line.
   * @param f - The fold.
   * @returns The films' top.
   */
  function foldTop(f: NonNullable<typeof fold>): number {
    const base = titleBottom - foldLift
    /**
     * Whether every moment's point is clear at a top.
     * @param top - The films' top.
     * @returns True when it is.
     */
    function clear(top: number): boolean {
      return sampleDay.every((m) => {
        const y = top + m.focus.v * filmH
        const offFold =
          y <= f.start - foldGuard || y >= f.start + f.width + foldGuard
        return offFold && y <= recordTop - overRecord
      })
    }
    for (let d = 0; d <= foldSearch; d++) {
      if (clear(base - d)) return base - d
      if (clear(base + d)) return base + d
    }
    return base
  }
  const shared = fold ? foldTop(fold) : undefined
  /**
   * Where card i's film sits in the media box.
   * @param i - The card.
   * @returns Its box.
   */
  function fitOf(i: number): Rect {
    const moment = sampleDay[Math.min(i, sampleDay.length - 1)]
    if (!moment) return { x: 0, y: 0, w: media.w, h: media.h }
    if (pages) return coverFit(moment.focus, media.w, media.h)
    if (shared !== undefined) return { x: 0, y: shared, w: filmW, h: filmH }
    let y = titleBottom - moment.lift[size]
    // The film is raised so that the record's line stays under the dish's edge, as far as the
    // ink stays behind the title (its top not over the title's top), and only when that is
    // enough to clear it.
    if (moment.reach !== undefined) {
      const clearTop = recordTop - reachGap - moment.reach * filmH
      if (clearTop < y && clearTop >= title.top) y = clearTop
    }
    // Every film reaches up behind the ink under the title, so it is the ink's gradient alone
    // that lets each come out, the same for every dish.
    return { x: 0, y: Math.min(y, wordmarkTop), w: filmW, h: filmH }
  }
  const fits = Array.from({ length: tableCard + 1 }, (_, i) => fitOf(i))
  /**
   * How long a film comes out of the ink at its top (when it starts under the ink of the title,
   * which otherwise lets it come out), and goes into it at its foot.
   * @param r - Its box.
   * @returns The two lengths (0: it reaches the edge).
   */
  function featherOf(r: Rect): readonly [number, number] {
    return [
      r.y > (pages ? 0 : wordmarkTop) + 0.5 ? featherLength[size][0] : 0,
      r.y + r.h < media.h - 0.5 ? featherLength[size][1] : 0,
    ]
  }

  // The invitation, on the empty table: set across, broken after its 「、」, in the middle of the
  // screen (of a book's film page); between the title
  // and the two sign-in buttons (it only comes while the day goes round, so with no record and no
  // notice on screen), off the fold. Whether it fits does not change when a notice comes.
  const v = inviteType[size]
  const inviteHeight = inviteLines.length * v.lineHeight
  const inviteMin = pages ? screen.top + 24 : titleBottom + inviteGap.title
  const inviteMax =
    (pages ? recordTop : foot.buttonsTop) - inviteGap.foot - inviteHeight
  let inviteTop = Math.min(
    Math.max(media.y + media.h / 2 - inviteHeight / 2, inviteMin),
    inviteMax,
  )
  let inviteFits = inviteMax >= inviteMin
  if (fold && inviteFits) {
    const above = fold.start - inviteFoldGap - inviteHeight
    const below = fold.start + fold.width + inviteFoldGap
    if (inviteTop > above && inviteTop < below) {
      const upOk = above >= inviteMin
      const downOk = below <= inviteMax
      if (upOk && downOk)
        inviteTop = inviteTop - above <= below - inviteTop ? above : below
      else if (upOk) inviteTop = above
      else if (downOk) inviteTop = below
      else inviteFits = false
    }
  }
  const invite = {
    cx: media.x + media.w / 2 + v.size * inviteHang,
    top: inviteTop,
    width: Math.min(media.w - 2 * screenMargin, inviteWidth(v.size)),
    height: inviteHeight,
    lines: inviteLines,
    ...v,
    fits: inviteFits,
  }

  // The two gradients: at the top for the clock and the title (not on a book's film page), at
  // the foot for the record, the buttons and the consent. Nothing lies over the dish. The top
  // one is the ink itself down to the top of the wordmark, whatever film is under it, and the
  // films come out of it slowly from there, so 味の記録帳 stands on the gradient: the ground
  // behind the logo is the same for every dish (作り手の指摘、2026-12-21、「ロゴの後ろの黒の
  // グラデーションが動画ごとに少しずつ違うのが気になる」「味の記録帳はグラデーションの上に乗って
  // くるくらい」「グラデーションはもっと切り替えを緩やかに」).
  const top: readonly (readonly [number, number])[] = [
    [0, 1],
    [wordmarkTop, 1],
    [wordmarkTop + titleInkFade[size], 0],
  ]
  const footStops: readonly (readonly [number, number])[] = pages
    ? [
        [recordTop - 0.145 * H, 0],
        [recordTop - 0.04 * H, 0.3],
        [recordBottom, 0.5],
        [H, 0.62],
      ]
    : [
        [recordTop - 0.145 * H, 0],
        [recordTop - 0.04 * H, 0.3],
        [recordBottom, 0.5],
        [foot.buttonsTop, 0.66],
        [foot.buttonsTop + (H - foot.buttonsTop) * 0.57, 0.8],
        [H, 0.88],
      ]
  const topEnd = top[top.length - 1]?.[0] ?? 0
  const footLayer = `${gradientCss([[0, 0], ...shadeStops(footStops)])} 0 0 / 100% 100% no-repeat`
  const shade = pages
    ? footLayer
    : `${gradientCss(shadeStops(top))} 0 0 / 100% ${topEnd.toFixed(1)}px no-repeat, ${footLayer}`

  return {
    width: W,
    height: H,
    media,
    fits,
    feathers: fits.map(featherOf),
    shade,
    title,
    launch,
    record: {
      top: recordTop,
      cx: media.x + media.w / 2,
      gap: recordGap[size],
      short,
    },
    invite,
    // At the right end of the wordmark's line, its ring's edge on the buttons' edge.
    pause: { x: foot.right - 15, y: wordmarkTop + t.wordmark / 2 },
    paper: {
      status: Math.max(10, screen.top / 2),
      apple: foot.appleMid,
      consent: foot.consentMid,
      home: H - 10,
    },
  }
}

/**
 * Where the foot is before it is measured (the first frame only): the two buttons this far above
 * the screen's foot, as the mock's foot lays them out at the default text size.
 * @param screen - The screen.
 * @returns An estimate.
 */
export function estimatedFoot(screen: ScreenLayout): FootPlace {
  const pages = bookPages(screen)
  const page = pages ? pages.right : { left: 0, width: contentWidth(screen) }
  const short = !pages && screen.height <= shortMax
  const buttonsTop = screen.height - (short ? 206 : 228)
  return {
    buttonsTop,
    right: page.left + page.width - 20,
    appleMid: buttonsTop + 90,
    consentMid: screen.height - (short ? 43 : 65),
  }
}

/** The wordmark's width for its height. */
export const wordmarkAspect =
  Number(logoWordmark.viewBox.split(' ')[2]) /
  Number(logoWordmark.viewBox.split(' ')[3])

/**
 * The launch lockup's symbol, from the wordmark's top left, in wordmark heights (the wordmark is
 * 1 high): where it sits and its side.
 */
export const launchSymbol = {
  x:
    (logoLockupHorizontal.symbol.translateX -
      logoLockupHorizontal.wordmark.translateX) /
    100,
  y:
    (logoLockupHorizontal.symbol.translateY -
      logoLockupHorizontal.wordmark.translateY) /
    100,
  side: (100 * logoLockupHorizontal.symbol.scale) / 100,
} as const

/** One grading over all the films (a little warmth, a little less colour), so they read as one shoot. */
const grading = 'saturate(.86) sepia(.1) contrast(1.04) brightness(.96)'

/**
 * The CSS filter that grades a film.
 * @param moment - The film's moment (some films take a little more).
 * @returns The filter.
 */
export function filmGrade(moment: { readonly grade?: string }): string {
  return moment.grade ? `${grading} ${moment.grade}` : grading
}
