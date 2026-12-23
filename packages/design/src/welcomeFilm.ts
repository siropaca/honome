/**
 * The moving sample of ようこそ in time, as numbers (r6-loop.md "動きの流れ", in the sketch
 * 2026-12-18-welcome-luxury): three moments of one day, morning to night, each a
 * short film, and then the same table before the last dish was set on it, with the invitation
 * set where the dish stood (it fades in all at once). Each gives way to the next where it is (a short dissolve between
 * two dishes, a longer one where only the bowl goes), and after the table the day begins again
 * with the first moment, without end. In each moment the film slows a little as its record
 * comes, and runs on again while it is read. The launch screen's paper is drawn away once, at the
 * very start, after the logo has gone up to its place.
 *
 * Times are in seconds from the start of the page. What is on screen depends only on the time,
 * and on when the sample was stopped (the pause control or signing in), so a time always draws
 * the same frame. Nothing here touches the screen; WelcomeFilm draws the frames.
 */

/** The positions of the records in their source films and the duration of each card, in seconds. */
const filmMoments = [
  { words: 'morning', moment: 7.0, length: 3.1 },
  { words: 'noon', moment: 2.93, length: 2.5 },
  { words: 'night', moment: 2.0, length: 3.1 },
] as const

/** The held frame of the last film and the time the table stays on screen, in seconds. */
const quietTable = { at: 0.3, length: 3.6 } as const

/** How many moments the day has; the quiet table comes after them. */
const moments = filmMoments.length

/** The quiet table's place among the cards (after the moments). */
export const tableCard = moments

/** The launch screen's wordmark goes up to its place at the top. */
export const logoMove = { at: 0.04, length: 0.6 } as const

/**
 * The launch screen's paper is drawn away, once the logo is in its place, so the paper's edge
 * never crosses a moving word.
 */
export const paperAway = { at: 0.55, length: 0.68 } as const

/** When the first moment begins to give way (it starts under the paper). */
export const firstEnd = 3.5

/** The day's order after the first moment: the other moments, the table, and the first again. */
const order: readonly number[] = [
  ...filmMoments.slice(1).map((_, i) => i + 1),
  tableCard,
  0,
]

/** How long each card is on screen before it begins to give way. */
const lengths: readonly number[] = [
  ...filmMoments.map((d) => d.length),
  quietTable.length,
]

/** One round of the day after the first moment (12.3 s). */
export const period = order.reduce((sum, i) => sum + (lengths[i] ?? 0), 0)

/**
 * When the first moment begins to come over the table again: where the day starts when the
 * launch screen is not what was on screen before (after signing out).
 */
export const roundStart = firstEnd + period - (lengths[0] ?? 0)

/** The card after the table: the day begins again. */
const afterTable = order[(order.indexOf(tableCard) + 1) % order.length] ?? 0

/**
 * A record's line: it comes in (rising a little) this long before its moment gives way, stays
 * whole for 1.6 s, and goes before the moment gives way, so a name is never over another dish.
 */
const record = { lead: 2.05, comeIn: 0.25, goOut: 0.2 } as const

/**
 * The film's speed in a moment, in seconds before it begins to give way: from `from` it slows to
 * `to` of its own speed by `low` (the record has begun to come; the film is at its moment), stays
 * so until `rise`, and is back to its own speed by `back`. It never stops.
 */
const slow = { to: 0.45, from: 2.4, low: 1.95, rise: 1.45, back: 0.95 } as const

/** The invitation: fades in once the table is there; goes before it gives way. */
const invite = { after: 0.55, length: 0.6, goOut: 0.35 } as const

/**
 * The still sample (motion reduced, VoiceOver, the larger text sizes): the
 * first moment at its slowest, its record read.
 */
export const stillTime = firstEnd - 1.7

/** How long a dissolve into a moment or the table takes, in seconds. */
const dissolve = { table: 0.45, moment: 0.25 } as const

/**
 * How long card i takes to come in over the one before: short between two dishes, longer into
 * the table, where only the bowl goes.
 * @param i - The card.
 * @returns Seconds.
 */
function dissolveInto(i: number): number {
  return i === tableCard ? dissolve.table : dissolve.moment
}

/** The timing values used to play or bake the welcome film. Times are in seconds. */
export const welcomeFilm = {
  moments: filmMoments,
  quietTable,
  tableCard,
  logoMove,
  paperAway,
  firstEnd,
  order,
  period,
  roundStart,
  record,
  slow,
  invite,
  dissolve,
  stillTime,
} as const

/** One card on screen at one time. */
export interface CardFrame {
  /** Opacity (0: not on screen). */
  readonly a: number
  /** Layer: the one giving way lies over the one coming. */
  readonly z: number
  /** Where its film is, in seconds of the film. */
  readonly film: number
  /** How fast its film runs (1: its own speed). */
  readonly rate: number
  /** Whether its film plays. */
  readonly plays: boolean
}

/** Everything on screen at one time, as numbers. */
export interface Frame {
  /** How far the launch screen's paper has been drawn away (0 to 1). */
  readonly m: number
  /** How far the logo has gone to its place at the top (0 to 1). */
  readonly g: number
  /** The moments' cards, then the quiet table's. */
  readonly cards: readonly CardFrame[]
  /** How much of each moment's record shows (0 to 1). */
  readonly records: readonly number[]
  /** How far the invitation has come in (0 to 1), and how much of it is left as it goes. */
  readonly invite: number
  readonly inviteA: number
}

/**
 * What had come to rest while the pause control had the sample stopped: held, once the sample
 * runs again, until its time catches up with it, so nothing that had finished comes back half
 * done, and nothing jumps.
 */
export interface Pin {
  readonly until: number
  readonly frame: Frame
}

/**
 * Clamps to 0..1.
 * @param x - A number.
 * @returns It, clamped.
 */
export function clamp01(x: number): number {
  return Math.min(Math.max(x, 0), 1)
}

/**
 * Eases in and out (sine).
 * @param p - Progress, 0 to 1.
 * @returns Eased progress.
 */
function sine(p: number): number {
  return (1 - Math.cos(Math.PI * p)) / 2
}

/**
 * The area under sine() from 0 to p.
 * @param p - Progress, 0 to 1.
 * @returns The area.
 */
function sineArea(p: number): number {
  return p / 2 - Math.sin(Math.PI * p) / (2 * Math.PI)
}

/**
 * Eases out (cubic).
 * @param p - Progress, 0 to 1.
 * @returns Eased progress.
 */
function easeOut(p: number): number {
  return 1 - (1 - p) ** 3
}

/**
 * Smoothstep.
 * @param p - Progress, 0 to 1.
 * @returns Eased progress.
 */
export function smooth(p: number): number {
  return p * p * (3 - 2 * p)
}

/**
 * Progress of t through [a, a + d], eased.
 * @param t - The time.
 * @param a - When it starts.
 * @param d - How long it takes.
 * @param ease - The easing.
 * @returns Eased progress, 0 to 1.
 */
function span(t: number, a: number, d: number, ease = sine): number {
  return ease(clamp01((t - a) / d))
}

/** The stretch of the day on screen at one time. */
interface Stretch {
  /** The card. */
  readonly item: number
  /** When it comes in, over the one before. */
  readonly start: number
  /** When it begins to give way. */
  readonly end: number
  /** The card before it (null for the very first). */
  readonly prev: number | null
}

/**
 * The stretch of the day on screen at time t.
 * @param t - The time.
 * @returns The stretch.
 */
function stretchAt(t: number): Stretch {
  if (t < firstEnd) return { item: 0, start: 0, end: firstEnd, prev: null }
  const round = Math.floor((t - firstEnd) / period)
  let s = firstEnd + round * period
  for (let j = 0; j < order.length; j++) {
    const item = order[j] ?? 0
    const e = s + (lengths[item] ?? 0)
    if (t < e) return { item, start: s, end: e, prev: order[j - 1] ?? 0 }
    s = e
  }
  return { item: 0, start: s - (lengths[0] ?? 0), end: s, prev: tableCard }
}

/**
 * A moment's film speed, w seconds before the moment begins to give way.
 * @param w - Seconds before it gives way.
 * @returns The speed (1: its own).
 */
function rateAt(w: number): number {
  const k = 1 - slow.to
  if (w >= slow.from || w <= slow.back) return 1
  if (w > slow.low)
    return 1 - k * sine((slow.from - w) / (slow.from - slow.low))
  if (w >= slow.rise) return slow.to
  return slow.to + k * sine((slow.rise - w) / (slow.rise - slow.back))
}

/**
 * How much film a moment has not played by w seconds before it gives way, for having slowed.
 * @param w - Seconds before it gives way.
 * @returns Seconds of film.
 */
function lagAt(w: number): number {
  const k = 1 - slow.to
  const a = slow.from - slow.low
  const b = slow.low - slow.rise
  const c = slow.rise - slow.back
  if (w >= slow.from) return 0
  if (w >= slow.low) return k * a * sineArea((slow.from - w) / a)
  if (w >= slow.rise) return k * (a / 2 + (slow.low - w))
  if (w >= slow.back) {
    const p = (slow.rise - w) / c
    return k * (a / 2 + b + c * (p - sineArea(p)))
  }
  return k * (a / 2 + b + c / 2)
}

/**
 * Where in its film a card is at time x, while it is on screen in a stretch ending at `end` (it
 * plays on through its giving way), and how fast it runs there. The quiet table is one frame,
 * held.
 * @param item - The card.
 * @param end - When its stretch begins to give way.
 * @param x - The time.
 * @returns The film's time and speed.
 */
function filmIn(
  item: number,
  end: number,
  x: number,
): { film: number; rate: number } {
  const moment = filmMoments[item]
  if (!moment) return { film: quietTable.at, rate: 0 }
  const w = end - x
  return {
    film: moment.moment + (slow.low - w) - (lagAt(w) - lagAt(slow.low)),
    rate: rateAt(w),
  }
}

/**
 * How much of a moment's record shows at time x, in a stretch ending at `end`.
 * @param end - When the stretch begins to give way.
 * @param x - The time.
 * @returns 0 to 1.
 */
function recordIn(end: number, x: number): number {
  return Math.min(
    span(x, end - record.lead, record.comeIn, easeOut),
    1 - span(x, end - record.goOut, record.goOut, sine),
  )
}

/**
 * The frame of moment i's film held in a still (the larger text sizes): as far into its moment
 * as the first moment's film is at stillTime, its record read.
 * @param i - The moment.
 * @returns The film's time, in seconds.
 */
export function stillFilm(i: number): number {
  const length = lengths[i] ?? 0
  return filmIn(i, length, length - (firstEnd - stillTime)).film
}

/**
 * What is on screen at time t while the sample runs by itself.
 * @param t - The time.
 * @returns The frame.
 */
export function liveFrame(t: number): Frame {
  const st = stretchAt(t)
  const d = st.prev === null ? 1 : span(t, st.start, dissolveInto(st.item))
  const cards: CardFrame[] = []
  for (let i = 0; i <= moments; i++) {
    // A card off screen holds the frame it will start from, so it never has to be put right
    // while it shows.
    cards.push({
      a: 0,
      z: 10,
      film: filmIn(i, lengths[i] ?? 0, 0).film,
      rate: 0,
      plays: false,
    })
  }
  const cur = filmIn(st.item, st.end, t)
  cards[st.item] = {
    a: 1,
    z: 11,
    film: cur.film,
    rate: cur.rate,
    plays: st.item !== tableCard,
  }
  if (st.prev !== null && d < 1) {
    const p = filmIn(st.prev, st.start, t)
    cards[st.prev] = {
      a: 1 - d,
      z: 12,
      film: p.film,
      rate: p.rate,
      plays: st.prev !== tableCard,
    }
  }
  const records = filmMoments.map((_, i) =>
    i === st.item ? recordIn(st.end, t) : 0,
  )
  const onTable = st.item === tableCard
  return {
    m: span(t, paperAway.at, paperAway.length),
    g: span(t, logoMove.at, logoMove.length),
    cards,
    records,
    invite: onTable ? span(t, st.start + invite.after, invite.length) : 0,
    inviteA: onTable ? 1 - span(t, st.end - invite.goOut, invite.goOut) : 0,
  }
}

/**
 * The time by which what is under way at tp has come to rest, the sample stopped at tp (the
 * pause control or signing in; both the same, r6-loop.md "止まった姿"):
 * - the opening (the paper, the logo) finishes: it is the page itself, not the sample;
 * - a dissolve finishes; a record that has begun to come comes whole, and one that has begun to
 *   go goes;
 * - on the table (from when its bowl begins to go) the invitation comes in whole; once the
 *   invitation has begun to go, the next moment comes in instead, so the table never stays
 *   without it.
 * @param tp - When it was stopped.
 * @param pin - What is held from an earlier stop.
 * @returns The time.
 */
export function restEnd(tp: number, pin?: Pin): number {
  if (pin && tp < pin.until) return pin.until
  const st = stretchAt(tp)
  const ends = [tp]
  if (tp < paperAway.at + paperAway.length)
    ends.push(paperAway.at + paperAway.length)
  if (st.prev !== null && tp < st.start + dissolveInto(st.item))
    ends.push(st.start + dissolveInto(st.item))
  if (st.item === tableCard) {
    const written = st.start + invite.after + invite.length
    if (tp >= st.end - invite.goOut)
      ends.push(st.end + dissolveInto(afterTable))
    else if (tp < written) ends.push(written)
  } else {
    const from = st.end - record.lead
    if (tp >= from && tp < from + record.comeIn) ends.push(from + record.comeIn)
    if (tp >= st.end - record.goOut) ends.push(st.end - 1e-4)
  }
  return Math.max(...ends)
}

/**
 * What is on screen at time t, the sample stopped at tp (Infinity while it runs). Stopped, every
 * film holds the frame it had at tp, and the rest goes on to restEnd(tp) and stays there: nothing
 * that had not begun begins. Running again after the pause control, what had come to rest is
 * held until the time catches up with it (pin).
 * @param t - The time.
 * @param tp - When it was stopped.
 * @param pin - What is held from an earlier stop.
 * @returns The frame.
 */
export function welcomeFrame(
  t: number,
  tp = Number.POSITIVE_INFINITY,
  pin?: Pin,
): Frame {
  if (tp < t) {
    const tr = restEnd(tp, pin)
    const held = liveFrame(tp)
    const f = liveFrame(pin && tp < pin.until ? tr : Math.min(t, tr))
    return {
      ...f,
      cards: f.cards.map((c, i) => ({
        ...c,
        film: held.cards[i]?.film ?? c.film,
        rate: 0,
        plays: false,
      })),
    }
  }
  const f = liveFrame(t)
  if (!pin || t >= pin.until) return f
  const p = pin.frame
  return {
    ...f,
    m: p.m,
    g: p.g,
    records: p.records,
    invite: p.invite,
    inviteA: p.inviteA,
    cards: f.cards.map((c, i) => ({
      ...c,
      a: p.cards[i]?.a ?? c.a,
      z: p.cards[i]?.z ?? c.z,
    })),
  }
}

/**
 * The frame the sample comes to rest at, stopped at tp.
 * @param tp - When it was stopped.
 * @returns The frame.
 */
export function settledFrame(tp: number): Frame {
  return welcomeFrame(restEnd(tp) + 0.05, tp)
}
