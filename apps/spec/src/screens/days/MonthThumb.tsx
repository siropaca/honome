import { copy } from '@honome/copy'
import {
  daysText,
  monthThumb,
  quietMotion,
  reducedMotionFadeMs,
  withAlpha,
} from '@honome/design'
import type { DayKey } from '@honome/domain'
import { type PointerEvent, useEffect, useRef, useState } from 'react'
import { View, type ViewStyle } from 'react-native'
import { Glass } from '../../components/Glass'
import { Icon } from '../../components/Icon'
import { Text } from '../../components/Text'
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

/** The glass month thumb and its grab area at the right edge of the list. */
export function MonthThumb({
  top,
  span,
  width,
  day,
  index,
  count,
  visible,
  held,
  onHold,
  rounded = false,
  onMonth,
}: {
  readonly top: number
  readonly span: number
  readonly width: number
  readonly day: DayKey
  readonly index: number
  readonly count: number
  readonly visible: boolean
  readonly held: boolean
  readonly rounded?: boolean
  readonly onHold: (held: boolean) => void
  readonly onMonth: (index: number) => void
}) {
  const { colors, reduceMotion } = useTheme()
  const drag = useRef<{
    id: number
    y: number
    index: number
    scale: number
  } | null>(null)
  const offset = count > 1 ? (span * index) / (count - 1) : 0

  /** Captures the same finger even if it leaves the arrows while moving. */
  function begin(event: PointerEvent<HTMLElement>): void {
    if (event.button !== 0 || drag.current || !visible) return
    event.preventDefault()
    const scale =
      event.currentTarget.getBoundingClientRect().height / monthThumb.height
    drag.current = { id: event.pointerId, y: event.clientY, index, scale }
    event.currentTarget.setPointerCapture(event.pointerId)
    onHold(true)
  }

  /** Moves to the closest available month. The list itself supplies the label. */
  function move(event: PointerEvent<HTMLElement>): void {
    const grip = drag.current
    if (!grip || grip.id !== event.pointerId || span <= 0 || grip.scale <= 0)
      return
    const step = span / Math.max(1, count - 1)
    const distance = (event.clientY - grip.y) / grip.scale
    onMonth(
      Math.max(
        0,
        Math.min(count - 1, Math.round(grip.index + distance / step)),
      ),
    )
  }

  /** Leaves the list at the month under the finger. */
  function release(event: PointerEvent<HTMLElement>): void {
    if (drag.current?.id !== event.pointerId) return
    drag.current = null
    onHold(false)
  }

  return (
    <View
      pointerEvents="box-none"
      style={
        {
          position: 'absolute',
          left: 0,
          width,
          top: top + offset,
          alignItems: 'flex-end',
          zIndex: 19,
          opacity: visible ? 1 : 0,
          transform: reduceMotion
            ? []
            : [{ translateX: visible ? '0%' : '100%' }],
          transitionProperty: reduceMotion ? 'opacity' : 'opacity, transform',
          transitionDuration: `${reduceMotion ? reducedMotionFadeMs : quietMotion.slideMs}ms`,
        } as ViewStyle
      }
    >
      <Glass
        testID="month-thumb"
        pointerEvents={visible ? 'auto' : 'none'}
        {...({
          onPointerDown: begin,
          onPointerMove: move,
          onPointerUp: release,
          onPointerCancel: release,
          onLostPointerCapture: release,
          onClick: (event: MouseEvent) => event.stopPropagation(),
        } as object)}
        style={
          {
            height: monthThumb.height,
            borderTopLeftRadius: monthThumb.height / 2,
            borderBottomLeftRadius: monthThumb.height / 2,
            borderTopRightRadius: rounded ? monthThumb.height / 2 : 0,
            borderBottomRightRadius: rounded ? monthThumb.height / 2 : 0,
            marginRight: rounded ? monthThumb.gap : 0,
            paddingLeft: monthThumb.inset,
            gap: monthThumb.gap,
            flexDirection: 'row',
            alignItems: 'center',
            touchAction: 'none',
            cursor: held ? 'grabbing' : 'grab',
            userSelect: 'none',
            ...(held ? { backgroundColor: withAlpha(colors.paper, 0.96) } : {}),
          } as ViewStyle
        }
      >
        <Text pointerEvents="none" variant={daysText.month} numberOfLines={1}>
          {`${day.y}${copy.days.monthYear}${day.m}${copy.meal.month}`}
        </Text>
        <View
          pointerEvents="none"
          style={{
            width: monthThumb.handle,
            height: monthThumb.height,
            alignItems: 'center',
            justifyContent: 'center',
            gap: monthThumb.iconGap,
          }}
        >
          <View
            pointerEvents="none"
            style={{ transform: [{ rotate: '180deg' }] }}
          >
            <Icon name="down" size={monthThumb.icon} color="inkSecondary" />
          </View>
          <View pointerEvents="none">
            <Icon name="down" size={monthThumb.icon} color="inkSecondary" />
          </View>
        </View>
      </Glass>
    </View>
  )
}
