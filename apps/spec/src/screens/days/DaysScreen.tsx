import { copy } from '@honome/copy'
import {
  daysLayout,
  daysText,
  line,
  monthThumb,
  printGap,
  radius,
  screenMargin,
  space,
  withAlpha,
} from '@honome/design'
import type { DayKey } from '@honome/domain'
import { useRouter } from 'expo-router'
import { type ReactNode, useRef, useState } from 'react'
import {
  type LayoutChangeEvent,
  type NativeScrollEvent,
  type NativeSyntheticEvent,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  View,
} from 'react-native'
import { PrimaryButton } from '../../components/Buttons'
import { SymbolMark, Wordmark } from '../../components/Logo'
import { BandButtons, navInset } from '../../components/NavButtons'
import { Print } from '../../components/Print'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { listPage, useScreen } from '../../frame/screen'
import {
  type DaysStart,
  exampleMeals,
  referenceDate,
} from '../../mock/dayScenes'
import {
  type Meal,
  mealKey,
  openCamera,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { barsSpace } from '../../shell/barLayout'
import { moveDaysBars } from '../../shell/daysScroll'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { mealPlaceName, mealTime, nightTime } from '../record/placeWords'
import { dayWords, groupDays, monthStarts, receivedPhotos } from './dayGroups'
import { MealReview } from './MealReview'
import { MonthThumb, useMonthThumb } from './MonthThumb'

/** A day is a locator in the list; its place names carry the stronger type. */
function DayHeading({ day }: { readonly day: DayKey }) {
  const [relative, full] = dayWords(day)
  return (
    <View
      style={{
        flexDirection: 'row',
        gap: space.space2,
        paddingHorizontal: screenMargin,
      }}
    >
      {relative ? (
        <Text variant={daysText.date} color="inkSecondary">
          {relative}
        </Text>
      ) : null}
      <Text variant={daysText.date} color="inkSecondary">
        {full}
      </Text>
    </View>
  )
}

/** One meal's place and time, and a sideways strip with a fixed height. */
function MealRow({
  meal,
  width,
  example,
  received,
  startAtEnd,
}: {
  readonly meal: Meal
  readonly width: number
  readonly example?: boolean
  readonly received?: ReadonlySet<string>
  readonly startAtEnd?: boolean
}) {
  const { colors, textSize } = useTheme()
  const tray = useRef<ScrollViewInstance>(null)
  const started = useRef(false)
  const columns = useScreen().fold?.axis === 'horizontal' ? 4 : 3
  const size =
    (width -
      screenMargin * 2 -
      space[printGap] * (columns - 1) -
      (columns === 3 ? daysLayout.printReserve : 0)) /
    columns
  const height =
    daysText.place.lineHeight * tokenScale(daysText.place, textSize)
  const time = nightTime(mealTime(meal))
  const memo = meal.memo?.match(/^[^。！？\n]*[。！？]?/u)?.[0]
  const noPlace = meal.place.type === 'none' && !meal.locating
  const placeVariant = noPlace ? 'footnote' : daysText.place
  const place = mealPlaceName(meal)
  const [wordsWidth, setWordsWidth] = useState(Infinity)
  const showMemo = !example && memo && wordsWidth <= width - screenMargin * 2

  /** Selects the meal in both narrow and open-book layouts. */
  function open(dishId?: string): void {
    updateRecords({
      mealSelection: { mealId: mealKey(meal), dishId },
      daysCompact: false,
    })
  }

  return (
    <View style={{ gap: daysLayout.lineGap }}>
      <Pressable
        disabled={example}
        onPress={() => open()}
        style={{
          height,
          flexDirection: 'row',
          alignItems: 'baseline',
          gap: space.space2,
          paddingHorizontal: screenMargin,
        }}
      >
        <Text
          variant={placeVariant}
          color={noPlace ? 'inkSecondary' : 'ink'}
          numberOfLines={1}
          style={{ minWidth: 0, flexShrink: 1 }}
        >
          {place}
        </Text>
        {!example ? (
          <Text variant="caption" color="inkSecondary">
            {time}
          </Text>
        ) : null}
        {showMemo ? (
          <Text
            variant={daysText.memoPreview}
            numberOfLines={1}
            style={{ flexShrink: 0 }}
          >
            {memo}
          </Text>
        ) : null}
      </Pressable>
      {!example && memo ? (
        <View
          pointerEvents="none"
          onLayout={(event) => setWordsWidth(event.nativeEvent.layout.width)}
          style={
            {
              position: 'absolute',
              top: 0,
              left: 0,
              width: 'max-content',
              maxWidth: 'none',
              flexDirection: 'row',
              gap: space.space2,
              visibility: 'hidden',
            } as object
          }
        >
          <Text variant={placeVariant} numberOfLines={1}>
            {place}
          </Text>
          <Text variant="caption" numberOfLines={1}>
            {time}
          </Text>
          <Text variant={daysText.memoPreview} numberOfLines={1}>
            {memo}
          </Text>
        </View>
      ) : null}
      <ScrollView
        ref={tray}
        horizontal
        scrollEnabled={!example}
        showsHorizontalScrollIndicator={false}
        style={{ height: size, flexGrow: 0 }}
        contentContainerStyle={{
          paddingHorizontal: screenMargin,
          gap: space[printGap],
        }}
        onContentSizeChange={() => {
          if (!startAtEnd || started.current) return
          started.current = true
          tray.current?.scrollToEnd({ animated: false })
        }}
      >
        {[...meal.dishes].reverse().map((dish) => (
          <Pressable
            key={dish.id}
            disabled={example}
            onPress={() => open(dish.id)}
          >
            {received && !received.has(dish.id) ? (
              <View
                style={{
                  width: size,
                  height: size,
                  borderRadius: radius.radiusPhoto,
                  backgroundColor: colors.surface,
                }}
              />
            ) : (
              <Print photo={dish.photo} size={size} />
            )}
          </Pressable>
        ))}
      </ScrollView>
    </View>
  )
}

/** The last page of the record, even when the album has just one meal. */
function DaysEnd({ day }: { readonly day: DayKey }) {
  const { colors } = useTheme()
  return (
    <View
      style={{
        marginHorizontal: screenMargin,
        marginTop: daysLayout.dayGap + daysLayout.dateGap,
        borderColor: colors.ink,
        borderTopWidth: line.noteRule,
        borderBottomWidth: line.noteRule,
        paddingVertical: space.space1,
      }}
    >
      <View
        style={{
          borderTopWidth: line.hairline,
          borderBottomWidth: line.hairline,
          borderColor: colors.ink,
          alignItems: 'center',
          gap: space.space1,
          paddingVertical: space.space6,
        }}
      >
        <SymbolMark size={daysLayout.printReserve} />
        <Wordmark />
        <Text variant="footnote" color="inkSecondary">
          {`${copy.days.firstDay}　${dayWords(day)[1]}`}
        </Text>
      </View>
    </View>
  )
}

/** The first day's blank page, with the same rows faintly printed underneath. */
function FirstDay({
  width,
  showExample,
}: {
  readonly width: number
  readonly showExample: boolean
}) {
  const { appearance, colors } = useTheme()
  return (
    <>
      <DayHeading day={referenceDate} />
      <Text
        variant="footnote"
        color="inkSecondary"
        style={{
          marginHorizontal: screenMargin,
          marginTop: space.space2,
          marginBottom: space.space5,
        }}
      >
        {copy.days.empty}
      </Text>
      {showExample ? (
        <View pointerEvents="none" style={{ gap: space.space5 }}>
          <View
            style={[
              { opacity: appearance === 'dark' ? 0.5 : 0.4, gap: space.space5 },
              { filter: 'saturate(0.5)' } as object,
            ]}
          >
            {exampleMeals.map((meal) => (
              <MealRow key={mealKey(meal)} meal={meal} width={width} example />
            ))}
          </View>
          <View
            style={
              {
                position: 'absolute',
                top: 0,
                right: 0,
                bottom: 0,
                left: 0,
                backgroundImage: `linear-gradient(${withAlpha(colors.paper, 0)} 15%, ${colors.paper})`,
              } as object
            }
          />
        </View>
      ) : null}
    </>
  )
}

/** Keeps the first spread useful by offering the action that makes its first page. */
function FirstRecord({
  page,
}: {
  readonly page: { readonly left: number; readonly width: number }
}) {
  const router = useRouter()
  return (
    <View
      style={{
        position: 'absolute',
        top: 0,
        bottom: 0,
        ...page,
        alignItems: 'center',
        justifyContent: 'center',
        paddingHorizontal: screenMargin,
        gap: space.space6,
      }}
    >
      <SymbolMark size={daysLayout.printReserve} />
      <PrimaryButton
        label={copy.record.shoot}
        icon="camera"
        onPress={() => {
          openCamera()
          router.push('/camera')
        }}
      />
    </View>
  )
}

/** The first page's shapes while its records arrive. The strip shows the message. */
function LoadingRows({ width }: { readonly width: number }) {
  const { colors } = useTheme()
  const size =
    (width - screenMargin * 2 - space[printGap] * 2 - daysLayout.printReserve) /
    3
  return (
    <View style={{ paddingHorizontal: screenMargin, gap: space.space5 }}>
      {[1, 3, 2].map((count, index) => (
        <View key={count} style={{ gap: daysLayout.dateGap }}>
          {index < 2 ? (
            <View
              style={{
                width: size * 1.2,
                height: space.space3,
                borderRadius: radius.radiusPhoto,
                backgroundColor: colors.surface,
              }}
            />
          ) : null}
          <View
            style={{
              width: size * 1.5,
              height: space.space4,
              borderRadius: radius.radiusPhoto,
              backgroundColor: colors.surface,
            }}
          />
          <View style={{ flexDirection: 'row', gap: space[printGap] }}>
            {['first', 'second', 'third'].slice(0, count).map((slot) => (
              <View
                key={slot}
                style={{
                  width: size,
                  height: size,
                  backgroundColor: colors.surface,
                  borderRadius: radius.radiusPhoto,
                }}
              />
            ))}
          </View>
        </View>
      ))}
    </View>
  )
}

/** The first page of 日々 and, on a book-shaped screen, the meal beside it. */
export function DaysScreen({
  gear,
  start,
}: {
  readonly gear: ReactNode
  readonly start?: DaysStart
}) {
  const screen = useScreen()
  const { colors } = useTheme()
  const page = listPage(screen)
  const book = bookPages(screen)
  const {
    meal,
    past,
    restoring,
    hasRecorded,
    mealSelection,
    photosReceived,
    open,
    editing,
    dishMenu,
    feelingOpen,
  } = useRecords()
  const groups = groupDays(meal ? [meal, ...past] : past)
  const months = monthStarts(groups)
  const [reviewCovered, setReviewCovered] = useState(false)
  const thumbEnabled =
    (!mealSelection || book !== undefined) &&
    !open &&
    !editing &&
    !dishMenu &&
    !feelingOpen &&
    !reviewCovered &&
    !restoring &&
    months.length > 1
  const thumb = useMonthThumb(thumbEnabled, start?.monthThumb)
  const received = receivedPhotos(groups, photosReceived)
  const selected = mealSelection
    ? [meal, ...past].find(
        (item) => item && mealKey(item) === mealSelection.mealId,
      )
    : undefined
  const reviewing = selected ?? (book ? groups[0]?.meals[0] : undefined)
  const selection = selected
    ? mealSelection
    : reviewing
      ? { mealId: mealKey(reviewing) }
      : null
  const example = !restoring && !hasRecorded && groups.length === 0
  const paper = useRef<ScrollViewInstance>(null)
  const positions = useRef(new Map<string, number>())
  const jumped = useRef(false)
  const pivot = useRef(0)
  const scrollTarget = useRef<string | null>(null)
  const [pinned, setPinned] = useState<string | undefined>()
  const [leftDetail, setLeftDetail] = useState(false)
  const startGroup = start?.dayKey
  const last = groups.at(-1)

  /** Scrolls instantly to a day's heading, including when dragged to another month. */
  function goToDay(key: string): void {
    const top = positions.current.get(key)
    if (top === undefined) return
    const y = Math.max(0, top - screen.top - space.space1)
    scrollTarget.current = key
    pivot.current = y
    thumb.place(y)
    setPinned(key)
    paper.current?.scrollTo({ y, animated: false })
  }

  /** Scrolls to a pattern's opening position once its day has a measured position. */
  function openAtDay(): void {
    if (!startGroup || jumped.current || !positions.current.has(startGroup))
      return
    jumped.current = true
    requestAnimationFrame(() => goToDay(startGroup))
  }

  /** Records where the heading stands, so the pinned date follows the current day. */
  function measureDay(key: string, event: LayoutChangeEvent): void {
    positions.current.set(key, event.nativeEvent.layout.y)
    openAtDay()
  }

  /** Keeps the date and the bars in step with the list. */
  function scroll(event: NativeSyntheticEvent<NativeScrollEvent>): void {
    const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent
    const y = Math.max(0, contentOffset.y)
    const latest = groups.findLast((group) => {
      const top = positions.current.get(group.key) ?? Infinity
      return top <= y + screen.top + space.space2
    })
    setPinned(latest?.key)
    if (scrollTarget.current) {
      const target = scrollTarget.current
      scrollTarget.current = null
      if (latest?.key === target) return
    }
    if (!selected && groups.length > 0 && !thumb.held) moveDaysBars(y, pivot)
    thumb.scroll(
      y,
      contentSize.height - layoutMeasurement.height,
      layoutMeasurement.height,
    )
  }

  /** Moves to the first recorded day of the month under the thumb. */
  function goToMonth(index: number): void {
    const month = months[index]
    if (month && month !== months[monthIndex]) goToDay(month.key)
  }

  const pinnedDay = groups.find((group) => group.key === pinned)?.day
  const visibleDay = pinnedDay ?? groups[0]?.day
  const monthIndex = months.findIndex(
    ({ day }) => day.y === visibleDay?.y && day.m === visibleDay.m,
  )
  const thumbTop = screen.top + space.space8 + space.space1
  const thumbSpan = Math.max(
    0,
    screen.height - barsSpace(screen) - thumbTop - monthThumb.height,
  )
  return (
    <View style={{ flex: 1 }}>
      <View
        pointerEvents={selected && !book ? 'none' : 'auto'}
        style={[
          { flex: 1 },
          selected && !book ? ({ visibility: 'hidden' } as object) : null,
        ]}
      >
        <ScrollView
          ref={paper}
          style={{ position: 'absolute', top: 0, bottom: 0, ...page }}
          contentContainerStyle={{ paddingBottom: barsSpace(screen) }}
          showsVerticalScrollIndicator={false}
          onScroll={scroll}
          onContentSizeChange={openAtDay}
          scrollEventThrottle={16}
        >
          <View
            style={{
              height: screen.top + daysLayout.header,
              paddingTop: screen.top,
              paddingLeft: screenMargin,
              paddingRight: navInset,
              flexDirection: 'row',
              alignItems: 'center',
              justifyContent: 'space-between',
            }}
          >
            <Wordmark />
            {screen.band ? null : gear}
          </View>
          {restoring && groups.length === 0 ? (
            <LoadingRows width={page.width} />
          ) : null}
          {received &&
          groups.some(({ meals }) =>
            meals.some(({ dishes }) =>
              dishes.some(({ id }) => !received.has(id)),
            ),
          ) ? (
            <Text
              variant="footnote"
              color="inkSecondary"
              style={{
                marginHorizontal: screenMargin,
                marginBottom: space.space3,
              }}
            >
              {copy.days.photoLoading}
            </Text>
          ) : null}
          {!restoring && groups.length === 0 ? (
            <FirstDay width={page.width} showExample={example} />
          ) : null}
          {groups.map((group, index) => (
            <View
              key={group.key}
              onLayout={(event) => measureDay(group.key, event)}
              style={{
                marginTop: index ? daysLayout.dayGap : 0,
                gap: daysLayout.dateGap,
              }}
            >
              <DayHeading day={group.day} />
              <View style={{ gap: space.space5 }}>
                {group.meals.map((item) => (
                  <MealRow
                    key={mealKey(item)}
                    meal={item}
                    width={page.width}
                    received={received}
                    startAtEnd={start?.trayEnd}
                  />
                ))}
              </View>
            </View>
          ))}
          {last && !restoring ? <DaysEnd day={last.day} /> : null}
        </ScrollView>
        {pinnedDay ? (
          <View
            pointerEvents="none"
            style={{
              position: 'absolute',
              top: 0,
              ...page,
              paddingTop: screen.top + space.space1,
              paddingBottom: space.space1,
              backgroundColor: colors.paper,
            }}
          >
            <DayHeading day={pinnedDay} />
          </View>
        ) : null}
        {thumbEnabled && visibleDay && monthIndex >= 0 ? (
          <MonthThumb
            top={thumbTop}
            span={thumbSpan}
            width={page.width}
            day={visibleDay}
            index={monthIndex}
            count={months.length}
            visible={thumb.visible}
            held={thumb.held}
            rounded={screen.band !== undefined}
            onHold={thumb.hold}
            onMonth={goToMonth}
          />
        ) : null}
        {screen.band && !selected ? <BandButtons>{gear}</BandButtons> : null}
      </View>
      {reviewing && selection ? (
        <MealReview
          key={`${mealKey(reviewing)}:${selection.dishId ?? ''}`}
          meal={reviewing}
          selection={selection}
          received={received}
          start={leftDetail ? undefined : start}
          onCoverChange={setReviewCovered}
          onBack={selected ? () => setLeftDetail(true) : undefined}
        />
      ) : null}
      {example && book ? <FirstRecord page={book.right} /> : null}
    </View>
  )
}
