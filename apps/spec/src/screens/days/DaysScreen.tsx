import { copy } from '@honome/copy'
import {
  daysLayout,
  daysText,
  monthThumb,
  printGap,
  radius,
  screenMargin,
  space,
  withAlpha,
} from '@honome/design'
import type { DayKey } from '@honome/domain'
import { useLocalSearchParams } from 'expo-router'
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
import { Wordmark } from '../../components/Logo'
import { BandButtons, navInset } from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { Print } from '../../components/Print'
import { roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { bookPages } from '../../frame/pages'
import { listPage, useScreen } from '../../frame/screen'
import {
  type DaysStart,
  exampleMeals,
  referenceDate,
} from '../../mock/dayScenes'
import {
  countAllUnsent,
  type Meal,
  mealKey,
  updateRecords,
  useRecords,
} from '../../mock/records'
import {
  defaultSync,
  dismissUnsavedLost,
  listDelayNote,
  photoDelayNote,
  useSync,
  useSyncScene,
} from '../../mock/sync'
import { syncOfDays } from '../../mock/syncScenes'
import { barsSpace } from '../../shell/barLayout'
import { sampleInk } from '../../theme/sample'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { mealPlaceName, mealTime } from '../record/placeWords'
import { dayWords, groupDays, monthStarts, receivedPhotos } from './dayGroups'
import { MealReview } from './MealReview'
import { clearTimesUnderThumb, MonthThumb, useMonthThumb } from './MonthThumb'
import { StartHere } from './StartHere'
import { SyncNotice, syncNotice } from './SyncNotice'

/** A day is a locator in the list; its place names carry the stronger type. */
function DayHeading({ day }: { readonly day: DayKey }) {
  return (
    <Text
      variant={daysText.date}
      color="inkSecondary"
      style={{ paddingHorizontal: screenMargin }}
    >
      {dayWords(day)}
    </Text>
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
  const { textSize } = useTheme()
  const { photos } = useSync()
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
  const time = mealTime(meal)
  const memo = meal.memo?.match(/^[^。！？\n]*[。！？]?/u)?.[0]
  const place = mealPlaceName(meal)

  /** Selects the meal in both narrow and open-book layouts. */
  function open(dishId?: string): void {
    updateRecords({
      mealSelection: { mealId: mealKey(meal), dishId },
    })
  }

  return (
    <View style={{ gap: daysLayout.lineGap }}>
      <Pressable
        disabled={example}
        onPress={() => open()}
        style={{ paddingHorizontal: screenMargin }}
      >
        <View
          style={{
            height,
            flexDirection: 'row',
            alignItems: 'baseline',
            gap: space.space2,
          }}
        >
          <Text
            variant={daysText.place}
            color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
            numberOfLines={1}
            style={{ minWidth: 0, flexShrink: 1 }}
          >
            {place}
          </Text>
          {!example ? (
            <Text testID="meal-time" variant="caption" color="inkSecondary">
              {time}
            </Text>
          ) : null}
        </View>
        {!example && memo ? (
          <Text
            variant={daysText.memoPreview}
            color="inkSecondary"
            numberOfLines={1}
          >
            {memo}
          </Text>
        ) : null}
      </Pressable>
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
            {photos?.has(dish.id) || (received && !received.has(dish.id)) ? (
              <WaitingPhoto
                short={size}
                reason={photos?.get(dish.id)}
                name={dish.name}
                style={{
                  width: size,
                  height: size,
                  borderRadius: radius.radiusPhoto,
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

/** A page without records: before the first, with the same rows faintly printed underneath. */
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
      <Text
        variant="footnote"
        color="inkSecondary"
        style={{ marginHorizontal: screenMargin, marginBottom: space.space5 }}
      >
        {showExample ? copy.days.empty : copy.days.removed}
      </Text>
      {showExample ? (
        <View pointerEvents="none" style={{ gap: daysLayout.dateGap }}>
          <DayHeading day={referenceDate} />
          <View style={[{ gap: space.space5 }, sampleInk(appearance)]}>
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
              <WaitingPhoto
                key={slot}
                short={size}
                style={{
                  width: size,
                  height: size,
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
  const { state } = useLocalSearchParams<{ state?: string }>()
  useSyncScene(syncOfDays(state) ?? defaultSync)
  const syncState = useSync()
  const page = listPage(screen)
  const book = bookPages(screen)
  // The iPhone Duo held open upright keeps the gear while the list scrolls (layouts.md).
  const gearStays = screen.fold?.axis === 'horizontal'
  const records = useRecords()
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
  } = records
  const notice = syncNotice(syncState, countAllUnsent(records))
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
  const photoLoading =
    received &&
    groups.some(({ meals }) =>
      meals.some(({ dishes }) => dishes.some(({ id }) => !received.has(id))),
    )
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
  const scrollTarget = useRef<string | null>(null)
  const [pinned, setPinned] = useState<string | undefined>()
  const [leftDetail, setLeftDetail] = useState(false)
  const startGroup = start?.dayKey

  /** Scrolls instantly to a day's heading, including when dragged to another month. */
  function goToDay(key: string): void {
    const top = positions.current.get(key)
    if (top === undefined) return
    const y = Math.max(0, top - screen.top - space.space1)
    scrollTarget.current = key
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

  /** Keeps the date in step with the list. */
  function scroll(event: NativeSyntheticEvent<NativeScrollEvent>): void {
    const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent
    const y = Math.max(0, contentOffset.y)
    const latest = groups.findLast((group) => {
      const top = positions.current.get(group.key) ?? Infinity
      return top <= y + screen.top + space.space2
    })
    setPinned(latest?.key)
    clearTimesUnderThumb()
    if (scrollTarget.current) {
      const target = scrollTarget.current
      scrollTarget.current = null
      if (latest?.key === target) return
    }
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
            {screen.band || gearStays ? null : gear}
          </View>
          {notice ? <SyncNotice notice={notice} /> : null}
          {syncState.listDelay ? (
            <View
              style={{
                marginHorizontal: screenMargin,
                marginBottom: space.space4,
                gap: space.space1,
              }}
            >
              <Text variant="body" style={{ fontWeight: '600' }}>
                {copy.sync.listTitle}
              </Text>
              <Text variant="footnote" color="inkSecondary">
                {listDelayNote(syncState.listDelay)}
              </Text>
            </View>
          ) : restoring && groups.length === 0 ? (
            <LoadingRows width={page.width} />
          ) : null}
          {!notice && (syncState.photoDelay || photoLoading) ? (
            <Text
              variant="footnote"
              color="inkSecondary"
              style={{
                marginHorizontal: screenMargin,
                marginBottom: space.space3,
              }}
            >
              {syncState.photoDelay
                ? photoDelayNote(syncState.photoDelay)
                : copy.days.photoLoading}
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
        {thumbEnabled && monthIndex >= 0 ? (
          <MonthThumb
            top={screen.top + monthThumb.top}
            bottom={
              screen.height - barsSpace(screen) - monthThumb.hitHeight / 2
            }
            right={page.left + page.width}
            days={months.map(({ day }) => day)}
            index={monthIndex}
            visible={thumb.visible}
            held={thumb.held}
            onHold={thumb.hold}
            onMonth={goToMonth}
          />
        ) : null}
        {gearStays ? (
          <View
            style={{
              position: 'absolute',
              top: screen.top,
              left: page.left + page.width - navInset - roundButtonSize,
              height: daysLayout.header,
              justifyContent: 'center',
            }}
          >
            {gear}
          </View>
        ) : null}
        {screen.band && (!selected || book) ? (
          <BandButtons>{gear}</BandButtons>
        ) : null}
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
      {example ? <StartHere /> : null}
      {syncState.unsavedLost ? (
        <OsAlert
          page={page}
          title={copy.sync.unsavedLostTitle}
          message={copy.sync.unsavedLostNote}
          actions={[
            {
              label: copy.meal.ok,
              preferred: true,
              onPress: dismissUnsavedLost,
            },
          ]}
        />
      ) : null}
    </View>
  )
}
