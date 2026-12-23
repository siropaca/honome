import {
  clamp01,
  type Frame,
  frameAt,
  liveFrame,
  type Pin,
  restEnd,
  roundStart,
  settledFrame,
  smooth,
  stillTime,
} from './film'
import { type FilmGeometry, launchSymbol, wordmarkAspect } from './filmLayout'
import type { PaperOver, SampleStart } from './filmProps'

/**
 * Plays ようこそ's moving sample on the page (web only): draws the frame of each time (film.ts)
 * onto the elements WelcomeFilm laid out, and keeps the films at their times. The elements'
 * places are WelcomeFilm's; what changes from frame to frame (opacity, layers, the logo's way,
 * the paper's edge, the films' times) is set here.
 */

/** A layer drawn twice, on the light paper's colors and on the film's. */
export interface TwoInks<T> {
  readonly light: T
  readonly dark: T
}

/** The elements the player draws on. */
export interface PlayerNodes {
  /** The moments' cards, then the quiet table's. */
  readonly cards: readonly HTMLElement[]
  readonly videos: readonly HTMLVideoElement[]
  /** The quiet table's still, under its film, for when the film cannot be read. */
  readonly tableStill: HTMLElement
  /** The launch screen's paper. */
  readonly veil: HTMLElement
  /** The launch screen's symbol, beside its wordmark. */
  readonly launchMark: TwoInks<HTMLElement>
  /** The welcome's symbol, over the wordmark. */
  readonly mark: TwoInks<HTMLElement>
  readonly wordmark: TwoInks<HTMLElement>
  readonly tagline: TwoInks<HTMLElement>
  /** Each moment's record. */
  readonly records: readonly HTMLElement[]
  readonly invite: HTMLElement
  readonly inviteShade: HTMLElement
  readonly pause: HTMLElement
}

/** What the player is asked to do from outside. */
export interface SamplePlayer {
  setGeometry(geometry: FilmGeometry): void
  setLight(light: boolean): void
  /**
   * Signing in has started (the sample comes to rest), or has stopped (it goes on from where it
   * was, unless the pause control had stopped it).
   * @param locked - Whether signing in is under way.
   */
  setLocked(locked: boolean): void
  /**
   * The pause control: stops the sample, or starts it again from where it stopped.
   * @returns Whether it is now stopped by the control.
   */
  togglePause(): boolean
  dispose(): void
}

/** The launch screen's paper's soft edge as it is drawn away (points). */
const paperEdge = 140

/** The slowest a film is played (the browser's floor for the playback rate). */
const slowestRate = 0.0625

/** A film more than this far from its time while playing is put right (seconds). */
const playDrift = 0.25

/**
 * Linear blend.
 * @param a - From.
 * @param b - To.
 * @param p - How far, 0 to 1.
 * @returns The blend.
 */
function mix(a: number, b: number, p: number): number {
  return a + (b - a) * p
}

/**
 * Starts the player on its elements.
 * @param nodes - The elements.
 * @param options - Where things sit, the paper, how it starts, whether signing in has started,
 * whether the films are read, and who is told about the paper.
 * @returns The player.
 */
export function createSamplePlayer(
  nodes: PlayerNodes,
  options: {
    readonly geometry: FilmGeometry
    readonly light: boolean
    readonly start: SampleStart
    readonly locked: boolean
    readonly noFilm: boolean
    readonly onPaper: (paper: PaperOver) => void
  },
): SamplePlayer {
  let geometry = options.geometry
  let light = options.light
  const still = options.start.kind === 'still'
  let locked = options.locked
  /** The clock moves on by itself. */
  let running = false
  /** Stopped by the pause control. */
  let paused = false
  /** When the sample was stopped (the pause control or signing in); Infinity while it runs. */
  let stopAt = Number.POSITIVE_INFINITY
  let pin: Pin | undefined
  let t0 = 0
  let tNow = 0
  let current: Frame | undefined
  let raf = 0
  /** The animation that brings the sample to rest, while it runs. */
  let resting: object | null = null
  let paper: PaperOver | undefined
  /** Films that were playing, so that stopping them never jumps back to an exact frame. */
  const ran = new WeakSet<HTMLVideoElement>()

  /**
   * How far the film has come in behind a height on the screen (0: the launch paper, 1: the
   * film). On the light paper the paper's soft edge comes down; on the dark paper the paper (ink,
   * the film's own ground) dissolves.
   * @param m - How far the paper has been drawn away.
   * @param y - The height.
   * @returns 0 to 1.
   */
  function filmAt(m: number, y: number): number {
    if (m >= 1) return 1
    if (!light) return m
    const e = -paperEdge / 2 + m * (geometry.height + paperEdge)
    return 1 - smooth(clamp01((y - e) / paperEdge + 0.5))
  }

  /**
   * Draws the opening: the paper, the logo on its way from the launch screen's lockup to the
   * welcome's title at the top, and the colors of what is in front of the paper.
   * @param f - The frame.
   */
  function drawOpening(f: Frame): void {
    const g = geometry
    /**
     * How far the film has come in behind a height, in this frame.
     * @param y - The height.
     * @returns 0 to 1.
     */
    function at(y: number): number {
      return filmAt(f.m, y)
    }
    const veil = nodes.veil
    if (light && f.m < 1) {
      const y0 = -paperEdge / 2 + f.m * (g.height + paperEdge) - paperEdge / 2
      const stops = [0, 0.25, 0.5, 0.75, 1]
        .map(
          (p) =>
            `rgba(0, 0, 0, ${smooth(p).toFixed(3)}) ${(y0 + paperEdge * p).toFixed(1)}px`,
        )
        .join(', ')
      setMask(veil, `linear-gradient(to bottom, ${stops})`)
      veil.style.opacity = '1'
    } else {
      setMask(veil, 'none')
      veil.style.opacity = String(1 - f.m)
    }

    // The wordmark: on its way, never fading. Its gold is the paper's until the paper's edge has
    // passed it. The launch screen's symbol goes beside it; the welcome's comes over it.
    const t = g.title
    const endW = wordmarkAspect * t.wordmark
    const endX = t.cx - endW / 2
    const endY = t.top + t.symbol + t.symbolGap
    const x = mix(g.launch.x, endX, f.g)
    const y = mix(g.launch.y, endY, f.g)
    const h = mix(g.launch.h, t.wordmark, f.g)
    const k = h / t.wordmark
    const wm =
      f.g >= 1
        ? 'none'
        : `translate(${(x - endX).toFixed(2)}px, ${(y - endY).toFixed(2)}px) scale(${k.toFixed(5)})`
    const lm = light ? at(y + h / 2) : 1
    nodes.wordmark.light.style.transform = wm
    nodes.wordmark.dark.style.transform = wm
    nodes.wordmark.dark.style.opacity = String(lm)
    nodes.wordmark.light.style.opacity = lm < 1 ? '1' : '0'

    const going = 1 - clamp01(f.g / 0.4)
    const side = launchSymbol.side * h
    const bx = x + launchSymbol.x * h
    const by = y + launchSymbol.y * h
    const lt = `translate(${bx.toFixed(2)}px, ${by.toFixed(2)}px) scale(${(h / g.launch.h).toFixed(5)})`
    const behind = at(by + side / 2)
    nodes.launchMark.light.style.transform = lt
    nodes.launchMark.dark.style.transform = lt
    nodes.launchMark.light.style.opacity = String(
      light ? going * (1 - behind) : 0,
    )
    nodes.launchMark.dark.style.opacity = String(light ? going * behind : going)

    const coming = clamp01((f.g - 0.45) / 0.55)
    const sx = x + (endW * k) / 2 - t.symbol / 2
    const sy = y - t.symbolGap - t.symbol + 4 * (1 - coming)
    const sm = light ? at(sy + t.symbol / 2) : 1
    const st =
      coming >= 1 && f.g >= 1
        ? 'none'
        : `translate(${(sx - (t.cx - t.symbol / 2)).toFixed(2)}px, ${(sy - t.top).toFixed(2)}px)`
    nodes.mark.dark.style.opacity = String(coming * sm)
    nodes.mark.light.style.opacity = String(sm < 1 ? coming : 0)
    nodes.mark.dark.style.transform = st
    nodes.mark.light.style.transform = st

    // 味の記録帳 comes under the wordmark, where the wordmark is.
    const dx = x + (endW * k) / 2 - t.cx
    const dy = y + h - (endY + t.wordmark)
    const tt =
      f.g >= 1 ? 'none' : `translate(${dx.toFixed(2)}px, ${dy.toFixed(2)}px)`
    const tagY = endY + t.wordmark + t.taglineGap + 9
    const tagInk = light && at(tagY) < 0.5
    const tagA = String(clamp01((f.g - 0.55) / 0.45))
    for (const [node, show] of [
      [nodes.tagline.light, tagInk],
      [nodes.tagline.dark, !tagInk],
    ] as const) {
      node.style.transform = tt
      node.style.opacity = show ? tagA : '0'
    }

    // The pause control belongs to the films: it comes as the film comes in behind it.
    nodes.pause.style.opacity = String(light ? at(g.pause.y) : f.m)

    // Each mark over the paper turns as the paper's edge passes it, not all at once.
    const now: PaperOver = {
      status: light && at(g.paper.status) < 0.5,
      home: light && at(g.paper.home) < 0.5,
      consent: light && at(g.paper.consent) < 0.5,
      appleEdge: light ? Math.round((1 - at(g.paper.apple)) * 10) / 10 : 0,
    }
    if (
      !paper ||
      paper.status !== now.status ||
      paper.home !== now.home ||
      paper.consent !== now.consent ||
      paper.appleEdge !== now.appleEdge
    ) {
      paper = now
      options.onPaper(now)
    }
  }

  /**
   * Draws the cards: which show, how much, and which lies over which.
   * @param f - The frame.
   */
  function drawCards(f: Frame): void {
    f.cards.forEach((c, i) => {
      const card = nodes.cards[i]
      if (!card) return
      card.style.visibility = c.a > 0 ? 'visible' : 'hidden'
      card.style.opacity = String(c.a)
      card.style.zIndex = String(c.z)
    })
  }

  /**
   * Draws the records and the invitation.
   * @param f - The frame.
   */
  function drawWords(f: Frame): void {
    nodes.records.forEach((r, i) => {
      const a = f.records[i] ?? 0
      r.style.opacity = String(a)
      r.style.visibility = a > 0 ? 'visible' : 'hidden'
      r.style.transform =
        a >= 1 ? 'none' : `translate(0, ${(4 * (1 - a)).toFixed(2)}px)`
    })
    // The invitation fades in, all of it at once, with the shade behind its letters.
    const a = f.invite * f.inviteA
    nodes.inviteShade.style.opacity = String(a)
    nodes.invite.style.opacity = String(a)
    nodes.invite.style.visibility = a > 0 ? 'visible' : 'hidden'
  }

  /**
   * Draws a frame.
   * @param f - The frame.
   */
  function draw(f: Frame): void {
    current = f
    drawOpening(f)
    drawCards(f)
    drawWords(f)
  }

  /**
   * Sets each film to its time in the current frame. A film that plays plays at its speed, and
   * is put right only if it is far off; every other film holds its frame. A film just stopped
   * stays where it stopped, so stopping never jumps.
   */
  function syncFilms(): void {
    if (!current || options.noFilm) return
    const live = running && !paused && !locked && !still
    nodes.videos.forEach((v, i) => {
      const c = current?.cards[i]
      if (!c) return
      if (live && c.plays) {
        const rate = Math.max(slowestRate, c.rate)
        if (Math.abs(v.playbackRate - rate) > 0.005) v.playbackRate = rate
        if (
          v.readyState >= 2 &&
          !v.seeking &&
          Math.abs(v.currentTime - c.film) > playDrift
        )
          v.currentTime = c.film
        if (v.paused) v.play().catch(() => undefined)
        ran.add(v)
        return
      }
      if (!v.paused) v.pause()
      const off = Math.abs(v.currentTime - c.film)
      if (ran.has(v) && off < 0.3) return
      ran.delete(v)
      if (v.readyState >= 1 && !v.seeking && off > 0.03) v.currentTime = c.film
    })
    // The table's still shows only while its film has no frame to show.
    const table = nodes.videos[nodes.videos.length - 1]
    nodes.tableStill.style.visibility =
      table && table.readyState >= 2 ? 'hidden' : 'visible'
  }

  /**
   * Draws the frame at a time.
   * @param t - The time.
   */
  function render(t: number): void {
    draw(still ? liveFrame(stillTime) : frameAt(t, stopAt, pin))
  }

  /**
   * Advances one frame. The day goes round without end.
   * @param now - The animation frame's time.
   */
  function tick(now: number): void {
    if (!running || paused || away) return
    tNow = (now - t0) / 1000
    render(tNow)
    syncFilms()
    raf = requestAnimationFrame(tick)
  }

  /**
   * Runs from a time.
   * @param from - The time.
   */
  function runFrom(from: number): void {
    resting = null
    paused = false
    tNow = from
    t0 = performance.now() - from * 1000
    running = true
    render(from)
    syncFilms()
    cancelAnimationFrame(raf)
    raf = requestAnimationFrame(tick)
  }

  /**
   * Runs again from where the sample stopped: the films from their frames, and what had come to
   * rest is held until the sample's time catches up with it.
   */
  function goOn(): void {
    const tp = stopAt
    const tr = restEnd(tp, pin)
    pin = tr > tp ? { until: tr, frame: liveFrame(tr) } : undefined
    stopAt = Number.POSITIVE_INFINITY
    runFrom(tp)
  }

  /**
   * Stops the sample where it is: every film stops at once, and what is under way comes to rest
   * (restEnd), drawn as it goes. Its time stays where it was stopped.
   */
  function comeToRest(): void {
    const tp = tNow
    running = false
    cancelAnimationFrame(raf)
    stopAt = tp
    for (const v of nodes.videos) v.pause()
    const tr = restEnd(tp, pin)
    const r = { start: performance.now() }
    resting = r
    /**
     * Draws one step of coming to rest.
     * @param now - The animation frame's time.
     */
    function step(now: number): void {
      if (resting !== r) return
      const s = (now - r.start) / 1000
      draw(frameAt(Math.min(tp + s, tr), tp, pin))
      if (tp + s < tr) requestAnimationFrame(step)
      else resting = null
    }
    requestAnimationFrame(step)
  }

  /** Brings the films to their frames whenever one can be set. */
  function onFilmEvent(): void {
    syncFilms()
  }
  for (const v of nodes.videos) {
    v.addEventListener('loadedmetadata', onFilmEvent)
    v.addEventListener('loadeddata', onFilmEvent)
  }

  /** The app went behind another (the page hidden): the sample is held where it was. */
  let away = false
  /**
   * Holds the sample while the app is behind another, and goes on from where it was held when
   * it is back: the time it was away is not counted, so it never comes back at another dish.
   */
  function onVisibility(): void {
    if (document.visibilityState === 'hidden') {
      if (!running || paused || away) return
      away = true
      cancelAnimationFrame(raf)
      for (const v of nodes.videos) v.pause()
      return
    }
    if (!away) return
    away = false
    if (!running || paused) return
    t0 = performance.now() - tNow * 1000
    syncFilms()
    raf = requestAnimationFrame(tick)
  }
  document.addEventListener('visibilitychange', onVisibility)

  // Start.
  const start = options.start
  if (still) {
    draw(liveFrame(stillTime))
    syncFilms()
  } else if (locked) {
    // Signing in had started: the sample at rest where it was stopped.
    tNow = start.kind === 'held' ? start.at : stillTime
    stopAt = tNow
    draw(settledFrame(tNow))
    syncFilms()
  } else if (start.kind === 'held') {
    // As it is while running at that time, the clock not moving on.
    tNow = start.at
    render(tNow)
    syncFilms()
  } else {
    // The buttons work from the first frame, and the sample starts at once. It never waits for
    // the films.
    runFrom(start.kind === 'again' ? roundStart : 0)
  }

  return {
    setGeometry(next) {
      geometry = next
      if (current) draw(current)
    },
    setLight(next) {
      light = next
      paper = undefined
      if (current) draw(current)
    },
    setLocked(next) {
      if (locked === next) return
      locked = next
      if (still) return
      if (!next) {
        if (!paused) goOn()
      } else if (stopAt === Number.POSITIVE_INFINITY) comeToRest()
    },
    togglePause() {
      if (locked || still) return paused
      if (!paused) {
        paused = true
        comeToRest()
        return true
      }
      goOn()
      return false
    },
    dispose() {
      running = false
      resting = null
      cancelAnimationFrame(raf)
      document.removeEventListener('visibilitychange', onVisibility)
      for (const v of nodes.videos) {
        v.removeEventListener('loadedmetadata', onFilmEvent)
        v.removeEventListener('loadeddata', onFilmEvent)
        v.pause()
      }
    },
  }
}

/**
 * Sets an element's mask (with the prefixed name Safari still reads).
 * @param node - The element.
 * @param mask - The mask image, or none.
 */
function setMask(node: HTMLElement, mask: string): void {
  node.style.maskImage = mask
  node.style.setProperty('-webkit-mask-image', mask)
}
