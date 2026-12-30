import { copy } from '@honome/copy'
import {
  daysLayout,
  daysText,
  dishFeelingMotion,
  photo,
  screenMargin,
  space,
  textStyles,
} from '@honome/design'
import { useEffect, useRef, useState } from 'react'
import {
  type NativeScrollEvent,
  type NativeSyntheticEvent,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewInstance,
} from 'react-native'
import { Glass } from '../../components/Glass'
import {
  BandButtons,
  navInset,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { Overlay } from '../../components/Overlay'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { RoundButton, roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import type { DaysStart } from '../../mock/dayScenes'
import {
  type Dish,
  type Meal,
  type MealSelection,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { barsSpace } from '../../shell/barLayout'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { DishCard } from '../record/DishCard'
import { DishLines } from '../record/DishLines'
import { usePhotoStatus } from '../record/photoStatus'
import { mealPlaceName } from '../record/placeWords'
import { pinnedWhen, reviewWhen } from './dayGroups'
import { MealMemoCard } from './MealMemoCard'

/** Marks the words that end where the clock begins. The photos go on under it. */
const underClockWords = { dataSet: { underClock: 'words' } } as object

/** How softly the words end under the clock. */
const clockFade = 12

/** Ends the words of the page where the clock begins. */
function fadeWords(page: HTMLElement | null, clock: number): void {
  if (!page) return
  const top = page.getBoundingClientRect().top + clock
  for (const words of page.querySelectorAll<HTMLElement>(
    '[data-under-clock]',
  )) {
    const end = top - words.getBoundingClientRect().top
    words.style.maskImage =
      clock > 0 && end > 0
        ? `linear-gradient(to bottom, transparent ${end - clockFade}px, black ${end}px)`
        : ''
  }
}

/** The date, place and memo of the meal, on the page's own paper right above its first photo. */
function MealHead({
  meal,
  onMemo,
  onTitleEnd,
}: {
  readonly meal: Meal
  readonly onMemo: () => void
  /** Told where the place's name ends in the page. */
  readonly onTitleEnd: (y: number) => void
}) {
  const screen = useScreen()
  return (
    <View
      {...underClockWords}
      style={{
        paddingTop: screen.top + (screen.band ? 0 : daysLayout.mealNav),
        paddingHorizontal: screenMargin,
        paddingBottom: space.space1,
      }}
    >
      <Text variant="footnote" color="inkSecondary">
        {reviewWhen(meal)}
      </Text>
      <Text
        variant={daysText.mealTitle}
        color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
        onLayout={(event) => {
          const { y, height } = event.nativeEvent.layout
          onTitleEnd(y + height)
        }}
      >
        {mealPlaceName(meal)}
      </Text>
      {meal.area ? (
        <Text variant="footnote" color="inkSecondary">
          {meal.area}
        </Text>
      ) : null}
      <Pressable
        onPress={onMemo}
        style={{
          minHeight: roundButtonSize,
          justifyContent: 'center',
          paddingVertical: space.space2,
          // Only the words take the tap, not the whole line.
          alignSelf: 'flex-start',
        }}
      >
        <Text variant="subhead" color={meal.memo ? 'ink' : 'inkSecondary'}>
          {meal.memo || copy.days.memoAdd}
        </Text>
      </Pressable>
    </View>
  )
}

/** Keeps the clock readable while this photo lies under it. */
function ClockOnPhoto({
  dish,
  width,
}: {
  readonly dish: Dish
  readonly width: number
}) {
  const screen = useScreen()
  const ratio = dish.aspectRatio ?? photo.photoCapture
  useStatusBarStyle(
    usePhotoStatus(dish.photo, width, width / ratio, screen.top, ratio),
    'auto',
  )
  return null
}

/** One photo with its name, menu, memo and feeling below it. */
function ReviewedDish({
  dish,
  width,
  ready,
  showWaiting,
  viewer,
  onViewer,
  dimmed,
}: {
  readonly dish: Dish
  /** Width of the page, which the photo fills. */
  readonly width: number
  readonly ready: boolean
  readonly showWaiting: boolean
  readonly viewer: boolean
  readonly onViewer: (open: boolean) => void
  readonly dimmed: boolean
}) {
  const image = useRef<ViewInstance>(null)
  const { feelingOpen } = useRecords()
  const aspectRatio = dish.aspectRatio ?? photo.photoCapture

  return (
    <View style={{ opacity: dimmed ? dishFeelingMotion.othersOpacity : 1 }}>
      {ready ? (
        <Pressable
          ref={image}
          onPress={() => onViewer(true)}
          style={{ aspectRatio }}
        >
          <PhotoFill
            photo={dish.photo}
            aspectRatio={aspectRatio}
            style={{ flex: 1 }}
          />
          {feelingOpen ? null : <ZoomMark />}
        </Pressable>
      ) : (
        <WaitingPhoto
          short={width * Math.min(1, 1 / aspectRatio)}
          words={showWaiting ? copy.days.photoLoading : undefined}
          style={{ aspectRatio }}
        />
      )}
      <View
        {...underClockWords}
        // The name must not press against the photo above it.
        style={{ paddingHorizontal: screenMargin, paddingTop: space.space2 }}
      >
        <DishLines dish={dish} reviewing />
      </View>
      {viewer && ready ? (
        <PhotoViewer
          photo={dish.photo}
          aspectRatio={aspectRatio}
          from={image}
          onClose={() => onViewer(false)}
        />
      ) : null}
    </View>
  )
}

/** A meal's page. Its scroll view stays mounted when the Duo changes shape. */
export function MealReview({
  meal,
  selection,
  received,
  start,
  onCoverChange,
  onBack,
}: {
  readonly meal: Meal
  readonly selection: MealSelection
  readonly received?: ReadonlySet<string>
  readonly start?: DaysStart
  readonly onCoverChange: (covered: boolean) => void
  readonly onBack?: () => void
}) {
  const screen = useScreen()
  const { colors, reduceMotion, textSize } = useTheme()
  const book = bookPages(screen)
  const page = book?.right ?? { left: 0, width: contentWidth(screen) }
  const { editing, cardStart, feelingOpen, open } = useRecords()
  const dishes = [...meal.dishes].reverse()
  const edited = open ? undefined : dishes.find((dish) => dish.id === editing)
  const first = dishes[0]?.id
  const anchor =
    selection.pinned || selection.dishId !== first
      ? selection.dishId
      : undefined
  const showing =
    dishes.find((dish) => dish.id === selection.dishId)?.id ?? first
  const vertical = useRef<ScrollViewInstance>(null)
  const titleEnd = useRef(0)
  const paper = useRef<ViewInstance>(null)
  const jump = useRef<number | null>(null)
  const jumped = useRef(false)
  const [pinned, setPinned] = useState(false)
  const photos = useRef(new Map<string, { top: number; bottom: number }>())
  const [underClock, setUnderClock] = useState<string>()
  const [memo, setMemo] = useState<DaysStart['memo']>(start?.memo)
  const [viewer, setViewer] = useState(start?.viewer)
  const titleHeight = Math.max(
    roundButtonSize,
    Math.ceil(
      textStyles.name.lineHeight * tokenScale(textStyles.name, textSize) +
        textStyles.caption.lineHeight *
          tokenScale(textStyles.caption, textSize),
    ) + space.space1,
  )
  // The capsule stands on the middle of the row of buttons, and keeps clear of both its ends.
  const titleTop = screen.top + Math.max(0, (navRowHeight - titleHeight) / 2)
  const titleSide = screen.band
    ? screenMargin
    : navInset + roundButtonSize + space.space3
  const covered = Boolean(memo || viewer)
  useEffect(() => {
    onCoverChange(covered)
    return () => onCoverChange(false)
  }, [covered, onCoverChange])

  /** Leaves the detail in place on a book or returns to the same point in the list. */
  function back(): void {
    updateRecords({ mealSelection: null })
    onBack?.()
  }

  /** Returns to the head of the page when the pinned one is pressed. */
  function toTop(): void {
    vertical.current?.scrollTo({ y: 0, animated: !reduceMotion })
  }

  /** Opens at the requested photo after the content is laid out. */
  function openAtPhoto(): void {
    if (jumped.current || jump.current === null) return
    jumped.current = true
    const y = jump.current
    requestAnimationFrame(() => {
      vertical.current?.scrollTo({ y, animated: false })
      setPinned(true)
    })
  }

  /** Shows the place in the row of buttons once the page's own has gone under it. */
  function scroll(event: NativeSyntheticEvent<NativeScrollEvent>): void {
    const y = Math.max(0, event.nativeEvent.contentOffset.y)
    const clock = y + screen.top / 2
    const under = [...photos.current].find(
      ([, place]) => place.top <= clock && place.bottom > clock,
    )
    setUnderClock(under?.[0])
    setPinned(y > 0 && y + titleTop >= titleEnd.current)
    fadeWords(
      paper.current as unknown as HTMLElement | null,
      screen.band ? 0 : screen.top,
    )
  }

  const backButton = onBack ? <RoundButton icon="back" onPress={back} /> : null
  return (
    <View
      ref={paper}
      style={{
        position: 'absolute',
        top: 0,
        bottom: 0,
        ...page,
        backgroundColor: colors.paper,
      }}
    >
      <PaperGrain />
      <ScrollView
        ref={vertical}
        style={{ flex: 1 }}
        contentContainerStyle={{ paddingBottom: barsSpace(screen) }}
        showsVerticalScrollIndicator={false}
        scrollEventThrottle={16}
        onScroll={scroll}
        onContentSizeChange={openAtPhoto}
      >
        <MealHead
          meal={meal}
          onMemo={() => setMemo('writing')}
          onTitleEnd={(y) => {
            titleEnd.current = y
          }}
        />
        {dishes.map((dish, index) => (
          <View
            key={dish.id}
            style={{
              marginTop: index ? space.space8 : 0,
            }}
            onLayout={(event) => {
              const { y } = event.nativeEvent.layout
              const photoHeight =
                page.width / (dish.aspectRatio ?? photo.photoCapture)
              photos.current.set(dish.id, { top: y, bottom: y + photoHeight })
              if (dish.id !== anchor) return
              jump.current =
                y + (selection.pinned ? Math.max(0, photoHeight - 240) : 0)
              openAtPhoto()
            }}
          >
            {underClock === dish.id && !screen.band ? (
              <ClockOnPhoto dish={dish} width={page.width} />
            ) : null}
            <ReviewedDish
              dish={dish}
              width={page.width}
              ready={received?.has(dish.id) ?? true}
              showWaiting={dish.id === showing}
              viewer={viewer === dish.id}
              dimmed={feelingOpen !== null && feelingOpen !== dish.id}
              onViewer={(open) => setViewer(open ? dish.id : undefined)}
            />
          </View>
        ))}
      </ScrollView>
      {pinned ? (
        <View
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            top: titleTop,
            left: titleSide,
            right: titleSide,
            alignItems: 'center',
            zIndex: 20,
          }}
        >
          <Pressable onPress={toTop} style={{ maxWidth: '100%' }}>
            <Glass
              style={{
                height: titleHeight,
                borderRadius: titleHeight / 2,
                paddingHorizontal: space.space5,
                alignItems: 'center',
                justifyContent: 'center',
              }}
            >
              <Text
                variant="name"
                numberOfLines={1}
                style={{ fontWeight: '600' }}
              >
                {mealPlaceName(meal)}
              </Text>
              <Text variant="caption" color="inkSecondary" numberOfLines={1}>
                {pinnedWhen(meal)}
              </Text>
            </Glass>
          </Pressable>
        </View>
      ) : null}
      {!backButton || screen.band ? null : (
        <TopButtons span={{ left: 0, width: page.width }} left={backButton} />
      )}
      {screen.band && backButton ? (
        <Overlay>
          {/* On a book the list is still there, and so is its gear, above this one. */}
          <BandButtons after={book ? 1 : 0}>{backButton}</BandButtons>
        </Overlay>
      ) : null}
      {memo ? (
        <Overlay>
          <MealMemoCard
            meal={meal}
            received={received}
            start={memo}
            onClose={() => setMemo(undefined)}
          />
        </Overlay>
      ) : null}
      {edited ? (
        <Overlay>
          <DishCard dish={edited} start={cardStart} />
        </Overlay>
      ) : null}
    </View>
  )
}
