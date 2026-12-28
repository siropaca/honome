import { copy } from '@honome/copy'
import {
  daysText,
  monthThumb,
  quietMotion,
  reducedMotionFadeMs,
  textStyles,
} from '@honome/design'
import type { DayKey } from '@honome/domain'
import { type PointerEvent, useEffect, useRef, useState } from 'react'
import { View, type ViewStyle } from 'react-native'
import { PaperGrain } from '../../components/PaperGrain'
import { Text } from '../../components/Text'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'

/** Point speed of a flick; short events are measured over at least one frame. */
const flickSpeed = 1.6
const idleMs = 1500
const minimumTravel = 1.5

/** Reveals the thumb after a flick, and hides it when the list comes to rest. */
export function useMonthThumb(enabled: boolean, pattern?: 'shown' | 'held') {
  const [visible, setVisible] = useState(false)
  const [held, setHeld] = useState(false)
  const [preview, setPreview] = useState(pattern)
  const prior = useRef({ y: 0, time: 0 })
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)

  useEffect(() => () => clearTimeout(timer.current), [])
  useEffect(() => {
    if (enabled) return
    clearTimeout(timer.current)
    setVisible(false)
    setHeld(false)
  }, [enabled])

  /** Schedules the disappearance after scrolling or dragging has ended. */
  function idle(): void {
    clearTimeout(timer.current)
    timer.current = setTimeout(() => setVisible(false), idleMs)
  }

  /** Seeds the speed sample when entering directly at a saved position. */
  function place(y: number): void {
    prior.current = { y, time: performance.now() }
  }

  /** Considers only movement of the vertical list. */
  function scroll(y: number, travel: number, screenHeight: number): void {
    const time = performance.now()
    const delta = Math.abs(y - prior.current.y)
    const elapsed = Math.max(16, Math.min(64, time - prior.current.time))
    prior.current = { y, time }
    if (!enabled || held || travel < screenHeight * minimumTravel || delta < 1)
      return
    if (preview) setPreview(undefined)
    if (delta / elapsed >= flickSpeed || visible || preview) {
      setVisible(true)
      idle()
    }
  }

  /** Holds the thumb in view across the whole pointer gesture. */
  function hold(down: boolean): void {
    setPreview(undefined)
    setHeld(down)
    setVisible(true)
    if (down) clearTimeout(timer.current)
    else idle()
  }

  return {
    visible: enabled && (visible || preview !== undefined),
    held: held || preview === 'held',
    hold,
    place,
    scroll,
  }
}

/** A month's place on the scale. The turn of a year leaves one step empty. */
export function monthSlots(days: readonly DayKey[]): readonly number[] {
  return days.map(
    (_, index) =>
      index +
      days.slice(1, index + 1).filter((day, at) => day.y !== days[at]?.y)
        .length,
  )
}

/**
 * Hides a meal's time while the thumb's paper lies on any part of it, so that it is never read
 * half cut (the mock measures the page; the app knows its rows).
 */
export function clearTimesUnderThumb(): void {
  const slip = document
    .querySelector('[data-testid="month-slip"][data-shown="true"]')
    ?.getBoundingClientRect()
  for (const time of document.querySelectorAll<HTMLElement>(
    '[data-testid="meal-time"]',
  )) {
    const rect = time.getBoundingClientRect()
    const under =
      slip !== undefined &&
      rect.right > slip.left &&
      rect.left < slip.right &&
      rect.bottom > slip.top &&
      rect.top < slip.bottom
    time.style.visibility = under ? 'hidden' : ''
  }
}

/** The month at the right edge of the list, and the scale that comes out while it is held. */
export function MonthThumb({
  top,
  bottom,
  right,
  days,
  index,
  visible,
  held,
  onHold,
  onMonth,
}: {
  /** The first month's place on the scale, from the top of the screen. */
  readonly top: number
  /** The lowest the finger may go. */
  readonly bottom: number
  /** The right edge of the list, from the left of the screen. */
  readonly right: number
  /** A day of each month with records, newest first. */
  readonly days: readonly DayKey[]
  readonly index: number
  readonly visible: boolean
  readonly held: boolean
  readonly onHold: (held: boolean) => void
  readonly onMonth: (index: number) => void
}) {
  const { colors, reduceMotion, textSize } = useTheme()
  const drag = useRef<{
    id: number
    y: number
    slot: number
    scale: number
  } | null>(null)
  const slots = monthSlots(days)
  const step = Math.min(
    monthThumb.step,
    Math.max(0, bottom - monthThumb.lift - top) /
      Math.max(1, slots.at(-1) ?? 1),
  )
  const day = days[index]
  const slot = slots[index] ?? 0
  const line = slot * step + (held ? 0 : monthThumb.lift)
  const scale = held
    ? 1
    : tokenScale(textStyles.name, textSize, monthThumb.maxScale)
  const over =
    (held ? daysText.monthHeld.size : textStyles.name.size * scale) +
    monthThumb.textGap
  const under = textStyles.caption2.size * scale + monthThumb.textGap
  const fade = {
    opacity: visible ? 1 : 0,
    transitionProperty: 'opacity',
    transitionDuration: `${reduceMotion ? reducedMotionFadeMs : quietMotion.slideMs}ms`,
  }

  // The thumb has moved, appeared or gone: again once it has come to rest.
  useEffect(() => {
    clearTimesUnderThumb()
    const settled = setTimeout(clearTimesUnderThumb, quietMotion.slideMs + 20)
    return () => clearTimeout(settled)
  })
  useEffect(
    () => () => {
      requestAnimationFrame(clearTimesUnderThumb)
    },
    [],
  )

  /** Captures the finger, so that it may leave the line while it moves. */
  function begin(event: PointerEvent<HTMLElement>): void {
    if (event.button !== 0 || drag.current || !visible) return
    event.preventDefault()
    // The whole phone may be drawn smaller to fit the window.
    const scale =
      event.currentTarget.getBoundingClientRect().height / monthThumb.hitHeight
    drag.current = { id: event.pointerId, y: event.clientY, slot, scale }
    event.currentTarget.setPointerCapture(event.pointerId)
    onHold(true)
  }

  /** Moves to the closest month with records. The list itself supplies the label. */
  function move(event: PointerEvent<HTMLElement>): void {
    const grip = drag.current
    if (!grip || grip.id !== event.pointerId || step <= 0 || grip.scale <= 0)
      return
    const at = grip.slot + (event.clientY - grip.y) / grip.scale / step
    let nearest = 0
    slots.forEach((place, month) => {
      if (Math.abs(place - at) < Math.abs((slots[nearest] ?? 0) - at))
        nearest = month
    })
    onMonth(nearest)
  }

  /** Leaves the list at the month under the finger. */
  function release(event: PointerEvent<HTMLElement>): void {
    if (drag.current?.id !== event.pointerId) return
    drag.current = null
    onHold(false)
  }

  if (!day) return null
  return (
    <View
      pointerEvents="box-none"
      style={{ position: 'absolute', left: right, top, width: 0, zIndex: 19 }}
    >
      {held
        ? slots.map((place, month) =>
            month === index ? null : (
              <View
                key={place}
                pointerEvents="none"
                style={{
                  position: 'absolute',
                  right: 0,
                  top: place * step - monthThumb.tickEdge,
                  paddingVertical: monthThumb.tickEdge,
                  paddingLeft: monthThumb.tickEdge,
                  backgroundColor: colors.paper,
                }}
              >
                <View
                  style={{
                    width: monthThumb.tick,
                    height: monthThumb.tickWeight,
                    backgroundColor: colors.inkSecondary,
                  }}
                />
              </View>
            ),
          )
        : null}
      <View
        testID="month-thumb"
        {...({
          onPointerDown: begin,
          onPointerMove: move,
          onPointerUp: release,
          onPointerCancel: release,
          onLostPointerCapture: release,
          onClick: (event: MouseEvent) => event.stopPropagation(),
        } as object)}
        pointerEvents={visible ? 'auto' : 'none'}
        style={
          {
            position: 'absolute',
            right: 0,
            top: -monthThumb.hitHeight / 2,
            width: monthThumb.hitWidth,
            height: monthThumb.hitHeight,
            transform: [{ translateY: line }],
            transitionProperty: 'transform',
            transitionDuration: `${reduceMotion || !visible ? 0 : quietMotion.slideMs / 2}ms`,
            touchAction: 'none',
            cursor: held ? 'grabbing' : 'grab',
            userSelect: 'none',
          } as ViewStyle
        }
      >
        <View
          testID="month-slip"
          {...({ dataSet: { shown: visible } } as object)}
          pointerEvents="none"
          style={
            {
              position: 'absolute',
              right: 0,
              top: monthThumb.hitHeight / 2 - over - monthThumb.slip,
              width: monthThumb.line + monthThumb.slip,
              height: over + under + monthThumb.slip * 2,
              borderTopLeftRadius: monthThumb.slipRadius,
              borderBottomLeftRadius: monthThumb.slipRadius,
              overflow: 'hidden',
              backgroundColor: colors.paper,
              ...fade,
            } as ViewStyle
          }
        >
          <PaperGrain />
          <View
            style={{
              position: 'absolute',
              left: monthThumb.slip,
              bottom: under + monthThumb.slip + monthThumb.textGap,
              flexDirection: 'row',
              alignItems: 'baseline',
              gap: held ? monthThumb.textGap : 0,
            }}
          >
            {held ? (
              <>
                <Text variant={daysText.monthHeld}>{day.m}</Text>
                <Text variant="name" leading={1} maxScale={1}>
                  {copy.meal.month}
                </Text>
              </>
            ) : (
              <Text
                variant="name"
                leading={1}
                maxScale={monthThumb.maxScale}
                numberOfLines={1}
              >
                {`${day.m}${copy.meal.month}`}
              </Text>
            )}
          </View>
          <Text
            variant="caption2"
            color="inkSecondary"
            leading={1}
            maxScale={scale}
            numberOfLines={1}
            style={{
              position: 'absolute',
              left: monthThumb.slip,
              top: over + monthThumb.slip + monthThumb.textGap,
            }}
          >
            {`${day.y}${copy.days.monthYear}`}
          </Text>
        </View>
        <View
          pointerEvents="none"
          style={
            {
              position: 'absolute',
              right: 0,
              top: (monthThumb.hitHeight - monthThumb.lineWeight) / 2,
              width: monthThumb.line,
              height: monthThumb.lineWeight,
              backgroundColor: colors.gold,
              ...fade,
              transform: [{ scaleX: visible || reduceMotion ? 1 : 0 }],
              transformOrigin: 'right',
              transitionProperty: 'opacity, transform',
            } as ViewStyle
          }
        />
      </View>
    </View>
  )
}
