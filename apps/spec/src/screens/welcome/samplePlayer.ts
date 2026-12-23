import {
  type Frame,
  frameAt,
  liveFrame,
  type Pin,
  restEnd,
  settledFrame,
  stillTime,
} from './film'
import type { SampleStart } from './filmProps'

/**
 * Plays ようこそ's moving sample on the page (web only): draws the frame of each time (film.ts)
 * onto the elements WelcomeFilm laid out, and keeps the films at their times. The elements'
 * places are WelcomeFilm's; what changes from frame to frame (opacity, layers, the films' times)
 * is set here.
 */

/** The elements the player draws on. */
export interface PlayerNodes {
  /** The moments' cards, then the quiet table's. */
  readonly cards: readonly HTMLElement[]
  readonly videos: readonly HTMLVideoElement[]
  /** The quiet table's still, under its film, for when the film cannot be read. */
  readonly tableStill: HTMLElement
  /** Each moment's record. */
  readonly records: readonly HTMLElement[]
  readonly invite: HTMLElement
  readonly inviteShade: HTMLElement
}

/** What the player is asked to do from outside. */
export interface SamplePlayer {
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

/** The slowest a film is played (the browser's floor for the playback rate). */
const slowestRate = 0.0625

/** A film more than this far from its time while playing is put right (seconds). */
const playDrift = 0.25

/**
 * Starts the player on its elements.
 * @param nodes - The elements.
 * @param options - How it starts, whether signing in has started, and whether the films are read.
 * @returns The player.
 */
export function createSamplePlayer(
  nodes: PlayerNodes,
  options: {
    readonly start: SampleStart
    readonly locked: boolean
    readonly noFilm: boolean
  },
): SamplePlayer {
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
  /** Films that were playing, so that stopping them never jumps back to an exact frame. */
  const ran = new WeakSet<HTMLVideoElement>()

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
    runFrom(0)
  }

  return {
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
