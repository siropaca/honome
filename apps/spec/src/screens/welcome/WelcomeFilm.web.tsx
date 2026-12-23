import { copy } from '@honome/copy'
import { paletteFor, quietMotion } from '@honome/design'
import {
  type CSSProperties,
  type ReactNode,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from 'react'
import { Pressable, View } from 'react-native'
import Svg, { Path, Rect as SvgRect } from 'react-native-svg'
import { SymbolMark, Tagline, Wordmark } from '../../components/Logo'
import { Text } from '../../components/Text'
import {
  clockTime,
  filmAspect,
  noteDay,
  quietTable,
  sampleDay,
} from '../../mock/welcome'
import { OnPaper } from '../../theme/theme'
import { smooth, tableCard } from './film'
import {
  filmGrade,
  filmGround,
  inviteTracking,
  launchSymbol,
  type Rect,
  wordmarkAspect,
} from './filmLayout'
import type { WelcomeFilmProps } from './filmProps'
import {
  createSamplePlayer,
  type PlayerNodes,
  type SamplePlayer,
  type TwoInks,
} from './samplePlayer'

/** The film's words: the dark paper's ink (kinari), on either paper. */
const kinari = paletteFor('dark').ink

/** The launch screen's paper, on each paper. */
const launchPaper = {
  light: paletteFor('light').paper,
  dark: paletteFor('dark').paper,
} as const

/** A little grain over the films, so the three read as one shoot. */
const filmGrain = `url("data:image/svg+xml;utf8,${encodeURIComponent(
  "<svg xmlns='http://www.w3.org/2000/svg' width='220' height='220'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.85' numOctaves='2' stitchTiles='stitch'/><feColorMatrix values='0 0 0 0 .5  0 0 0 0 .5  0 0 0 0 .5  0 0 0 1.6 -.3'/></filter><rect width='100%' height='100%' filter='url(%23n)'/></svg>",
)}")`

/** Behind the invitation's letters only, a faint shade, so the light Mincho holds on the cloth. */
const inviteShadeCss =
  'radial-gradient(closest-side, rgba(14, 11, 8, .34), rgba(14, 11, 8, .22) 45%, rgba(14, 11, 8, .08) 75%, rgba(14, 11, 8, 0))'

/** The pause control's touch area, and its ring. */
const pauseHit = 44
const pauseRing = 30

/**
 * A box as absolute CSS.
 * @param r - The box.
 * @returns Its style.
 */
function boxStyle(r: Rect): CSSProperties {
  return { position: 'absolute', left: r.x, top: r.y, width: r.w, height: r.h }
}

/**
 * The mask that lets a film come out of the ink at its top edge and go into it at its foot,
 * with no visible edge.
 * @param feather - The two lengths (0: none).
 * @returns The mask, or none.
 */
function featherMask(feather: readonly [number, number]): string {
  const [top, foot] = feather
  if (!top && !foot) return 'none'
  const ps = [0, 0.25, 0.5, 0.75, 1]
  const stops = [
    ...ps.map(
      (p) => `rgba(0, 0, 0, ${smooth(p).toFixed(3)}) ${(top * p).toFixed(1)}px`,
    ),
    ...ps.map(
      (p) =>
        `rgba(0, 0, 0, ${smooth(1 - p).toFixed(3)}) calc(100% - ${(foot * (1 - p)).toFixed(1)}px)`,
    ),
  ]
  return `linear-gradient(to bottom, ${stops.join(', ')})`
}

/**
 * Reads an element from its ref, which must be there once the page is laid out.
 * @param node - The element, or null.
 * @returns The element.
 */
function must<T>(node: T | null | undefined): T {
  if (!node) throw new Error('WelcomeFilm: an element is missing')
  return node
}

/** A layer of the title, drawn on one paper's colors. */
function Layer({
  ink,
  style,
  nodeRef,
  children,
}: {
  readonly ink: 'light' | 'dark'
  readonly style: CSSProperties
  readonly nodeRef: (node: HTMLDivElement | null) => void
  readonly children: ReactNode
}) {
  return (
    <div
      ref={nodeRef}
      style={{
        position: 'absolute',
        transformOrigin: '0 0',
        display: 'flex',
        opacity: 0,
        ...style,
      }}
    >
      <OnPaper appearance={ink}>{children}</OnPaper>
    </div>
  )
}

/**
 * ようこそ's moving sample (r6-loop.md), on the web: the three moments of one day and the quiet
 * table, each a film that fills the page (a book's left page), one dissolving into the next
 * without end; the title, which comes up from the launch screen's lockup on the launch screen's
 * paper before the paper is drawn away; the record set over each film as it slows; the invitation
 * on the empty table; and the pause control. Read out: the title once, then the sample as one
 * short element, then the pause control. A finger on the films does nothing. Drawn frame by
 * frame by the sample player; laid out here.
 */
export function WelcomeFilm({
  start,
  locked,
  toast,
  geometry,
  light,
  noFilm,
  onPaper,
}: WelcomeFilmProps) {
  const cards = useRef<(HTMLDivElement | null)[]>([])
  const videos = useRef<(HTMLVideoElement | null)[]>([])
  const records = useRef<(HTMLDivElement | null)[]>([])
  const layers = useRef<Record<string, HTMLDivElement | null>>({})
  const tableStill = useRef<HTMLDivElement>(null)
  const veil = useRef<HTMLDivElement>(null)
  const invite = useRef<HTMLDivElement>(null)
  const inviteShade = useRef<HTMLDivElement>(null)
  const pause = useRef<HTMLDivElement>(null)
  const player = useRef<SamplePlayer | null>(null)
  const tellPaper = useRef(onPaper)
  tellPaper.current = onPaper
  const [paused, setPaused] = useState(false)

  /**
   * The ref of one layer of the title.
   * @param name - The layer's name.
   * @returns The ref.
   */
  function layerRef(name: string): (node: HTMLDivElement | null) => void {
    return (node) => {
      layers.current[name] = node
    }
  }

  /**
   * A layer drawn twice, from the refs.
   * @param name - The layer's name.
   * @returns Both of its elements.
   */
  function twoInks(name: string): TwoInks<HTMLElement> {
    return {
      light: must(layers.current[`${name}Light`]),
      dark: must(layers.current[`${name}Dark`]),
    }
  }

  // biome-ignore lint/correctness/useExhaustiveDependencies: the player starts once, as the page opens; what changes later is passed on below
  useLayoutEffect(() => {
    const nodes: PlayerNodes = {
      cards: cards.current.map(must),
      videos: videos.current.map(must),
      tableStill: must(tableStill.current),
      veil: must(veil.current),
      launchMark: twoInks('launchMark'),
      mark: twoInks('mark'),
      wordmark: twoInks('wordmark'),
      tagline: twoInks('tagline'),
      records: records.current.map(must),
      invite: must(invite.current),
      inviteShade: must(inviteShade.current),
      pause: must(pause.current),
    }
    player.current = createSamplePlayer(nodes, {
      geometry,
      light,
      start,
      locked,
      noFilm,
      onPaper: (p) => tellPaper.current(p),
    })
    return () => {
      player.current?.dispose()
      player.current = null
    }
  }, [])
  useLayoutEffect(() => player.current?.setGeometry(geometry), [geometry])
  useEffect(() => player.current?.setLight(light), [light])
  useEffect(() => {
    player.current?.setLocked(locked)
  }, [locked])

  const g = geometry
  const t = g.title
  const wordmarkW = wordmarkAspect * t.wordmark
  const wordmarkTop = t.top + t.symbol + t.symbolGap
  const taglineTop = wordmarkTop + t.wordmark + t.taglineGap
  const launchSide = launchSymbol.side * g.launch.h
  const inviteW = g.invite.width
  const inviteH = g.invite.height
  const inviteTop = g.invite.top
  // The toast stands where the control is, as over the title.
  const showPause = !locked && !toast && start.kind !== 'still'

  return (
    <OnPaper appearance="dark">
      <div
        style={{
          position: 'absolute',
          left: 0,
          top: 0,
          width: g.width,
          height: g.height,
          overflow: 'hidden',
          pointerEvents: 'none',
          // Its layers stay under the foot, which comes after it.
          isolation: 'isolate',
          zIndex: 0,
        }}
      >
        {/* Read first, once: the title. */}
        <View
          accessible
          accessibilityRole="header"
          accessibilityLabel={copy.welcome.title}
          style={{ position: 'absolute', left: 0, top: 0, zIndex: 4 }}
        >
          {/* It gives way to a toast at the top, and comes back when the toast is closed. */}
          <div
            aria-hidden
            style={{
              opacity: toast ? 0 : 1,
              transition: `opacity ${toast ? quietMotion.exitMs : quietMotion.enterMs}ms ease-out`,
            }}
          >
            {(['light', 'dark'] as const).map((ink) => (
              <Layer
                key={`launch-${ink}`}
                ink={ink}
                nodeRef={layerRef(
                  `launchMark${ink === 'light' ? 'Light' : 'Dark'}`,
                )}
                style={{ left: 0, top: 0 }}
              >
                <SymbolMark size={launchSide} />
              </Layer>
            ))}
            {(['light', 'dark'] as const).map((ink) => (
              <Layer
                key={`mark-${ink}`}
                ink={ink}
                nodeRef={layerRef(`mark${ink === 'light' ? 'Light' : 'Dark'}`)}
                style={{ left: t.cx - t.symbol / 2, top: t.top }}
              >
                <SymbolMark size={t.symbol} />
              </Layer>
            ))}
            {(['light', 'dark'] as const).map((ink) => (
              <Layer
                key={`wordmark-${ink}`}
                ink={ink}
                nodeRef={layerRef(
                  `wordmark${ink === 'light' ? 'Light' : 'Dark'}`,
                )}
                style={{ left: t.cx - wordmarkW / 2, top: wordmarkTop }}
              >
                <Wordmark height={t.wordmark} />
              </Layer>
            ))}
            {(['light', 'dark'] as const).map((ink) => (
              <Layer
                key={`tagline-${ink}`}
                ink={ink}
                nodeRef={layerRef(
                  `tagline${ink === 'light' ? 'Light' : 'Dark'}`,
                )}
                style={{
                  left: t.cx - 100,
                  width: 200,
                  top: taglineTop,
                  justifyContent: 'center',
                }}
              >
                <Tagline />
              </Layer>
            ))}
          </div>
        </View>

        {/* Then the sample, as one short element, so one swipe passes it. */}
        <View
          accessible
          accessibilityRole="image"
          accessibilityLabel={copy.welcome.sampleSpoken}
          style={{
            position: 'absolute',
            left: g.media.x,
            top: g.media.y,
            width: g.media.w,
            height: g.media.h,
            overflow: 'hidden',
            backgroundColor: filmGround,
            zIndex: 1,
          }}
        >
          {g.fits.map((fit, i) => {
            const moment = sampleDay[Math.min(i, sampleDay.length - 1)]
            if (!moment) return null
            const mask = featherMask(g.feathers[i] ?? [0, 0])
            const isTable = i === tableCard
            const stillW = fit.w / quietTable.stillPart
            return (
              <div
                // biome-ignore lint/suspicious/noArrayIndexKey: the cards are fixed, in the day's order
                key={i}
                ref={(node) => {
                  cards.current[i] = node
                }}
                style={{
                  position: 'absolute',
                  left: 0,
                  top: 0,
                  width: g.media.w,
                  height: g.media.h,
                  overflow: 'hidden',
                  visibility: 'hidden',
                }}
              >
                {isTable ? (
                  <div
                    ref={tableStill}
                    style={{
                      ...boxStyle(fit),
                      overflow: 'hidden',
                      filter: filmGrade(moment),
                      maskImage: mask,
                      WebkitMaskImage: mask,
                    }}
                  >
                    <img
                      alt=""
                      src={moment.poster}
                      style={{
                        position: 'absolute',
                        left: 0,
                        top: 0,
                        width: stillW,
                        height: stillW / filmAspect,
                        maxWidth: 'none',
                      }}
                    />
                  </div>
                ) : null}
                <video
                  ref={(node) => {
                    videos.current[i] = node
                  }}
                  muted
                  playsInline
                  disableRemotePlayback
                  preload={start.kind === 'opening' ? 'auto' : 'metadata'}
                  poster={isTable ? undefined : moment.poster}
                  src={noFilm ? undefined : moment.video}
                  style={{
                    ...boxStyle(fit),
                    display: 'block',
                    maxWidth: 'none',
                    objectFit: 'fill',
                    filter: filmGrade(moment),
                    maskImage: mask,
                    WebkitMaskImage: mask,
                  }}
                />
              </div>
            )
          })}
          <div
            style={{
              position: 'absolute',
              inset: 0,
              zIndex: 20,
              background: g.shade,
            }}
          />
          <div
            style={{
              position: 'absolute',
              inset: 0,
              zIndex: 70,
              opacity: 0.11,
              mixBlendMode: 'overlay',
              backgroundImage: filmGrain,
            }}
          />
        </View>

        {/* The launch screen's paper, drawn away in the first moments. */}
        <div
          ref={veil}
          style={{
            position: 'absolute',
            inset: 0,
            zIndex: 3,
            background: light ? launchPaper.light : launchPaper.dark,
          }}
        />

        {/* Each moment's record over its film: when and where on one line, what under it. */}
        <div aria-hidden>
          {sampleDay.map((moment, i) => {
            const words = copy.welcome.sample[moment.words]
            const meta = {
              color: 'rgba(242, 237, 228, 0.9)',
              textShadow: '0 1px 3px rgba(0, 0, 0, .3)',
              letterSpacing: 0.26,
            }
            return (
              <div
                key={moment.words}
                ref={(node) => {
                  records.current[i] = node
                }}
                style={{
                  position: 'absolute',
                  left: g.media.x,
                  width: g.media.w,
                  top: g.record.top,
                  zIndex: 4,
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  gap: g.record.gap,
                  whiteSpace: 'nowrap',
                  opacity: 0,
                  visibility: 'hidden',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'baseline' }}>
                  <Text
                    variant="footnote"
                    maxScale={1}
                    style={{ ...meta, fontVariant: ['tabular-nums'] } as object}
                  >
                    {noteDay(moment.month, moment.day)}
                  </Text>
                  <Text
                    variant="footnote"
                    maxScale={1}
                    style={
                      {
                        ...meta,
                        marginLeft: 8,
                        fontVariant: ['tabular-nums'],
                      } as object
                    }
                  >
                    {clockTime(moment.hour, moment.minute)}
                  </Text>
                  <Text
                    variant="footnote"
                    maxScale={1}
                    style={{ ...meta, marginLeft: 12 } as object}
                  >
                    {words.place}
                  </Text>
                </div>
                <Text
                  variant="title"
                  maxScale={1}
                  style={
                    {
                      color: kinari,
                      letterSpacing: 0.9,
                      textShadow: '0 1px 3px rgba(0, 0, 0, .3)',
                      ...(g.record.short
                        ? { fontSize: 19, lineHeight: 26 }
                        : {}),
                    } as object
                  }
                >
                  {words.name}
                </Text>
              </div>
            )
          })}
        </div>

        {/* The invitation, across the middle of the screen on the empty table. */}
        <div
          ref={inviteShade}
          aria-hidden
          style={{
            position: 'absolute',
            left: g.invite.cx - inviteW * 0.7,
            top: inviteTop - g.invite.lineHeight,
            width: inviteW * 1.4,
            height: inviteH + 2 * g.invite.lineHeight,
            zIndex: 4,
            opacity: 0,
            background: inviteShadeCss,
          }}
        />
        <div
          ref={invite}
          aria-hidden
          style={{
            position: 'absolute',
            left: g.invite.cx - inviteW / 2 - 8,
            top: inviteTop,
            width: inviteW + 16,
            height: inviteH,
            zIndex: 5,
            display: 'flex',
            justifyContent: 'center',
            visibility: 'hidden',
          }}
        >
          <Text
            variant="title"
            maxScale={1}
            style={
              {
                textAlign: 'center',
                whiteSpace: 'pre',
                fontSize: g.invite.size,
                lineHeight: g.invite.lineHeight,
                letterSpacing: g.invite.size * inviteTracking,
                color: kinari,
                textShadow:
                  '0 0 9px rgba(14, 11, 8, .55), 0 1px 2px rgba(14, 11, 8, .4)',
              } as object
            }
          >
            {g.invite.lines.join('\n')}
          </Text>
        </div>

        {/* The pause control (WCAG 2.2.2): at the right end of the wordmark's line. */}
        <div
          ref={pause}
          style={{
            position: 'absolute',
            left: g.pause.x - pauseHit / 2,
            top: g.pause.y - pauseHit / 2,
            width: pauseHit,
            height: pauseHit,
            zIndex: 12,
            pointerEvents: 'auto',
            display: showPause ? 'flex' : 'none',
            opacity: 0,
          }}
        >
          <Pressable
            accessibilityRole="button"
            accessibilityLabel={
              paused ? copy.welcome.playSample : copy.welcome.pauseSample
            }
            onPress={() => setPaused(player.current?.togglePause() ?? false)}
            style={{
              width: pauseHit,
              height: pauseHit,
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <View
              style={{
                width: pauseRing,
                height: pauseRing,
                borderRadius: pauseRing / 2,
                borderWidth: 1,
                borderColor: 'rgba(242, 237, 228, 0.5)',
                backgroundColor: 'rgba(14, 11, 8, 0.35)',
                alignItems: 'center',
                justifyContent: 'center',
              }}
            >
              <Svg width={10} height={10} viewBox="0 0 10 10" aria-hidden>
                {paused ? (
                  <Path d="M2.6 1.2 L8.6 5 L2.6 8.8 Z" fill={kinari} />
                ) : (
                  <>
                    <SvgRect x={1.6} y={1} width={2} height={8} fill={kinari} />
                    <SvgRect x={6.4} y={1} width={2} height={8} fill={kinari} />
                  </>
                )}
              </Svg>
            </View>
          </Pressable>
        </div>
      </div>
    </OnPaper>
  )
}
