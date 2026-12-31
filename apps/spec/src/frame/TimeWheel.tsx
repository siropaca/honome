import { minuteOfDay } from '@honome/domain'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  Animated,
  Pressable,
  Text as RNText,
  type ScrollViewInstance,
  View,
} from 'react-native'
import { fontOf, useTheme } from '../theme/theme'

/** Height of iOS's wheels, and of a row of theirs. */
export const wheelHeight = 216
const rowHeight = 34

/** Rows seen over and under the one in the middle, and how far the drum turns for each. */
const reach = 4
const turn = 19

/** How long the wheel is still before its row counts as chosen. */
const restMs = 130

/** Width of a column. */
const columnWidth = 76

/** How much is left of a number that cannot be chosen. */
const pastLimit = 0.32

/** Where and how a row stands on the drum, by how many rows it is from the middle. */
const steps = Array.from({ length: reach * 2 + 1 }, (_, i) => i - reach)
const drum = rowHeight / ((turn * Math.PI) / 180)
const rise = steps.map(
  (step) => drum * Math.sin((step * turn * Math.PI) / 180) - step * rowHeight,
)
const tilt = steps.map((step) => `${-step * turn}deg`)
const fade = steps.map((step) =>
  step === 0 ? 1 : Math.max(0, 0.5 - 0.13 * (Math.abs(step) - 1)),
)

/** One drum of numbers. */
function Column({
  values,
  value,
  align,
  allowed,
  returns,
  onChange,
}: {
  readonly values: readonly string[]
  readonly value: string
  /** Whether a number can be chosen; the others are faint. */
  readonly allowed: (value: string) => boolean
  /** Counts the times the wheels were turned too far, for each drum to come back. */
  readonly returns: number
  readonly align: 'flex-start' | 'flex-end'
  readonly onChange: (value: string) => void
}) {
  const { platform, colors, reduceMotion } = useTheme()
  const list = useRef<ScrollViewInstance>(null)
  const at = Math.max(0, values.indexOf(value))
  const y = useRef(new Animated.Value(at * rowHeight)).current
  const row = useRef(-1)
  const rest = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const turnTo = (index: number, animated: boolean) =>
    list.current?.scrollTo({ y: index * rowHeight, animated })
  // Set from outside (as it opens, back to the time before, or from too far), it turns there.
  useLayoutEffect(() => {
    if (row.current === at) return
    const opening = row.current < 0
    row.current = at
    list.current?.scrollTo({
      y: at * rowHeight,
      animated: !opening && !reduceMotion,
    })
  }, [at, returns, reduceMotion])
  useEffect(() => () => clearTimeout(rest.current), [])
  return (
    <Animated.ScrollView
      ref={list as never}
      showsVerticalScrollIndicator={false}
      scrollEventThrottle={16}
      onScroll={(event: { nativeEvent: { contentOffset: { y: number } } }) => {
        const offset = event.nativeEvent.contentOffset.y
        y.setValue(offset)
        clearTimeout(rest.current)
        rest.current = setTimeout(() => {
          const index = Math.round(offset / rowHeight)
          const next = values[index]
          if (next === undefined || index === row.current) return
          row.current = index
          onChange(next)
        }, restMs)
      }}
      style={
        {
          width: columnWidth,
          height: wheelHeight,
          flexGrow: 0,
          scrollSnapType: 'y mandatory',
          overscrollBehavior: 'contain',
        } as object
      }
      contentContainerStyle={{ paddingVertical: (wheelHeight - rowHeight) / 2 }}
    >
      {values.map((label, index) => {
        const inputRange = steps.map((step) => (index - step) * rowHeight)
        // From the row under the middle to the one over it, as the offset grows.
        const ordered = [...inputRange].reverse()
        const follow = <T,>(range: readonly T[]) => [...range].reverse()
        return (
          <Pressable
            key={label}
            onPress={() => turnTo(index, !reduceMotion)}
            style={{ height: rowHeight, scrollSnapAlign: 'center' } as object}
          >
            <Animated.View
              style={{
                height: rowHeight,
                paddingHorizontal: 18,
                alignItems: align,
                justifyContent: 'center',
                opacity: y.interpolate({
                  inputRange: ordered,
                  outputRange: follow(fade),
                  extrapolate: 'clamp',
                }),
                transform: [
                  {
                    translateY: y.interpolate({
                      inputRange: ordered,
                      outputRange: follow(rise),
                      extrapolate: 'clamp',
                    }),
                  },
                  { perspective: 600 },
                  {
                    rotateX: y.interpolate({
                      inputRange: ordered,
                      outputRange: follow(tilt),
                      extrapolate: 'clamp',
                    }),
                  },
                ],
              }}
            >
              <RNText
                allowFontScaling={false}
                style={{
                  ...fontOf('sans', platform),
                  fontSize: 23,
                  color: colors.ink,
                  opacity: allowed(label) ? 1 : pastLimit,
                  fontVariant: ['tabular-nums'],
                }}
              >
                {label}
              </RNText>
            </Animated.View>
          </Pressable>
        )
      })}
    </Animated.ScrollView>
  )
}

/** The hours of the record's day, from 5:00 on, and the minutes. */
const hours = Array.from({ length: 24 }, (_, i) => String((i + 5) % 24))
const minutes = Array.from({ length: 60 }, (_, i) => String(i).padStart(2, '0'))

/** Minutes of a clock time from 5:00. */
function minuteAt(hour: string, minute: string): number {
  return minuteOfDay(Number(hour), Number(minute))
}

/**
 * A stand-in for iOS's wheels of a time (UIDatePicker, 24 hours), for the times of one day of the
 * record: from 5:00 to 4:59. The time changes once a drum has come to rest, as iOS tells it. What
 * comes after the latest time is faint, and turned there, the wheels go back to it, as with iOS's
 * maximumDate.
 */
export function TimeWheel({
  time,
  latest,
  onChange,
}: {
  /** Clock time (9:12). */
  readonly time: string
  /** The last time that can be chosen. */
  readonly latest?: string
  readonly onChange: (time: string) => void
}) {
  const [hour = '', minute = ''] = time.split(':')
  const [returns, setReturns] = useState(0)
  const [lastHour = '', lastMinute = ''] = latest?.split(':') ?? []
  const last = latest
    ? minuteAt(lastHour, lastMinute)
    : Number.POSITIVE_INFINITY
  const choose = (nextHour: string, nextMinute: string) => {
    if (latest && minuteAt(nextHour, nextMinute) > last) {
      setReturns((count) => count + 1)
      onChange(latest)
    } else onChange(`${nextHour}:${nextMinute}`)
  }
  return (
    <View
      testID="time-wheel"
      style={{
        height: wheelHeight,
        overflow: 'hidden',
        flexDirection: 'row',
        justifyContent: 'center',
      }}
    >
      <View
        pointerEvents="none"
        style={{
          position: 'absolute',
          left: 0,
          right: 0,
          top: (wheelHeight - rowHeight) / 2,
          height: rowHeight,
          borderRadius: rowHeight / 2,
          backgroundColor: 'rgba(120, 120, 128, 0.14)',
        }}
      />
      <Column
        values={hours}
        value={hour}
        align="flex-end"
        allowed={(next) => minuteAt(next, '00') <= last}
        returns={returns}
        onChange={(next) => choose(next, minute)}
      />
      <Column
        values={minutes}
        value={minute}
        align="flex-start"
        allowed={(next) => minuteAt(hour, next) <= last}
        returns={returns}
        onChange={(next) => choose(hour, next)}
      />
    </View>
  )
}
