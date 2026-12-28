import { copy } from '@honome/copy'
import {
  daysLayout,
  daysText,
  line,
  mealPaper,
  photo,
  screenMargin,
  space,
  textStyles,
  withAlpha,
} from '@honome/design'
import { useEffect, useRef, useState } from 'react'
import {
  type LayoutChangeEvent,
  type NativeScrollEvent,
  type NativeSyntheticEvent,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewInstance,
} from 'react-native'
import { BandButtons, navInset, TopButtons } from '../../components/NavButtons'
import { Overlay } from '../../components/Overlay'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { RoundButton, roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { ZoomMark } from '../../components/ZoomMark'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import type { DaysStart } from '../../mock/dayScenes'
import {
  type Dish,
  type Meal,
  type MealSelection,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { barsSpace } from '../../shell/barLayout'
import { moveDaysBars } from '../../shell/daysScroll'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { DishCard } from '../record/DishCard'
import { DishLines, editDish } from '../record/DishLines'
import { mealPlaceName } from '../record/placeWords'
import { pinnedWhen, reviewWhen } from './dayGroups'
import { MealMemoCard } from './MealMemoCard'

/** The header paper shows the date, place and memo of the meal. */
function MealPaper({
  meal,
  onMemo,
  onLayout,
}: {
  readonly meal: Meal
  readonly onMemo: () => void
  readonly onLayout: (event: LayoutChangeEvent) => void
}) {
  const screen = useScreen()
  const { appearance, colors } = useTheme()
  const tone = mealPaper[appearance]

  return (
    <View
      onLayout={onLayout}
      style={{
        paddingTop: screen.top + (screen.band ? 0 : daysLayout.mealNav),
        paddingHorizontal: screenMargin,
        paddingBottom: space.space2,
        backgroundColor: tone.background,
        borderBottomColor: withAlpha(colors.ink, 0.12),
        borderBottomWidth: line.hairline,
      }}
    >
      <PaperGrain />
      <Text
        variant="footnote"
        color="inkSecondary"
        style={{ color: tone.secondary }}
      >
        {reviewWhen(meal)}
      </Text>
      <Text
        variant={daysText.mealTitle}
        style={
          meal.place.type === 'none' ? { color: tone.secondary } : undefined
        }
      >
        {mealPlaceName(meal)}
      </Text>
      {meal.area ? (
        <Text variant="footnote" style={{ color: tone.secondary }}>
          {meal.area}
        </Text>
      ) : null}
      <Pressable
        onPress={onMemo}
        style={{
          minHeight: roundButtonSize,
          justifyContent: 'center',
          paddingVertical: space.space2,
        }}
      >
        <Text
          variant={meal.memo ? daysText.mealMemo : 'subhead'}
          style={meal.memo ? undefined : { color: tone.secondary }}
        >
          {meal.memo || copy.days.memoAdd}
        </Text>
      </Pressable>
    </View>
  )
}

/** One photo with its name, menu, feeling and memo below it. */
function ReviewedDish({
  dish,
  ready,
  showWaiting,
  viewer,
  onViewer,
  dimmed,
}: {
  readonly dish: Dish
  readonly ready: boolean
  readonly showWaiting: boolean
  readonly viewer: boolean
  readonly onViewer: (open: boolean) => void
  readonly dimmed: boolean
}) {
  const { colors } = useTheme()
  const image = useRef<ViewInstance>(null)
  const aspectRatio = dish.aspectRatio ?? photo.photoCapture

  return (
    <View style={{ opacity: dimmed ? 0.32 : 1 }}>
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
          <ZoomMark />
        </Pressable>
      ) : (
        <View
          style={{
            aspectRatio,
            backgroundColor: colors.surface,
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          {showWaiting ? (
            <Text variant="footnote" color="inkSecondary">
              {copy.days.photoLoading}
            </Text>
          ) : null}
        </View>
      )}
      <View style={{ paddingHorizontal: screenMargin }}>
        <DishLines dish={dish} reviewing />
        {dish.memo ? (
          <Pressable
            testID={`dish-memo-${dish.id}`}
            onPress={() => editDish(dish.id, 'memo')}
          >
            <Text variant="subhead">{dish.memo}</Text>
          </Pressable>
        ) : null}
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
  const { appearance, colors, reduceMotion, textSize } = useTheme()
  const book = bookPages(screen)
  const page = book?.right ?? { left: 0, width: contentWidth(screen) }
  const tone = mealPaper[appearance]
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
  const header = useRef(0)
  const jump = useRef<number | null>(null)
  const jumped = useRef(false)
  const pivot = useRef(0)
  const [pinned, setPinned] = useState(false)
  const [memo, setMemo] = useState<DaysStart['memo']>(start?.memo)
  const [viewer, setViewer] = useState(start?.viewer)
  const pinnedHeight =
    screen.top +
    Math.ceil(
      textStyles.name.lineHeight * tokenScale(textStyles.name, textSize) +
        textStyles.caption.lineHeight *
          tokenScale(textStyles.caption, textSize),
    ) +
    space.space3
  const covered = Boolean(memo || viewer)
  useEffect(() => {
    onCoverChange(covered)
    return () => onCoverChange(false)
  }, [covered, onCoverChange])

  /** Leaves the detail in place on a book or returns to the same point in the list. */
  function back(): void {
    updateRecords({ mealSelection: null, daysCompact: false })
    onBack?.()
  }

  /** Returns to the full paper when the small paper is pressed. */
  function toTop(): void {
    vertical.current?.scrollTo({ y: 0, animated: !reduceMotion })
  }

  /** Opens at the requested photo after the content is laid out. */
  function openAtPhoto(): void {
    if (jumped.current || jump.current === null) return
    jumped.current = true
    const y = jump.current
    requestAnimationFrame(() => {
      pivot.current = y
      vertical.current?.scrollTo({ y, animated: false })
      setPinned(true)
      updateRecords({ daysCompact: true })
    })
  }

  /** Pins the paper and updates the bars as the photos slide beneath it. */
  function scroll(event: NativeSyntheticEvent<NativeScrollEvent>): void {
    const y = Math.max(0, event.nativeEvent.contentOffset.y)
    setPinned(y >= header.current - pinnedHeight)
    moveDaysBars(y, pivot)
  }

  const backButton = onBack ? <RoundButton icon="back" onPress={back} /> : null
  return (
    <View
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
        <MealPaper
          meal={meal}
          onMemo={() => setMemo('writing')}
          onLayout={(event) => {
            header.current = event.nativeEvent.layout.height
          }}
        />
        {dishes.map((dish, index) => (
          <View
            key={dish.id}
            style={{
              marginTop: index ? space.space8 : daysLayout.mealPhotoGap,
            }}
            onLayout={(event) => {
              if (dish.id !== anchor) return
              const { y } = event.nativeEvent.layout
              const photoHeight =
                page.width / (dish.aspectRatio ?? photo.photoCapture)
              jump.current =
                y -
                pinnedHeight +
                (selection.pinned ? Math.max(0, photoHeight - 120) : 0)
              openAtPhoto()
            }}
          >
            <ReviewedDish
              dish={dish}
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
        <Pressable
          onPress={toTop}
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            right: 0,
            height: pinnedHeight,
            justifyContent: 'center',
            paddingTop: screen.top,
            paddingLeft: screen.band
              ? screenMargin
              : navInset + roundButtonSize + space.space3,
            paddingRight: screenMargin,
            backgroundColor: tone.background,
            borderBottomWidth: line.hairline,
            borderBottomColor: withAlpha(colors.ink, 0.12),
          }}
        >
          <PaperGrain />
          <Text variant="name" numberOfLines={1} style={{ fontWeight: '600' }}>
            {mealPlaceName(meal)}
          </Text>
          <Text
            variant="caption"
            color="inkSecondary"
            numberOfLines={1}
            style={{ color: tone.secondary }}
          >
            {pinnedWhen(meal)}
          </Text>
        </Pressable>
      ) : null}
      {!backButton || screen.band ? null : (
        <TopButtons span={{ left: 0, width: page.width }} left={backButton} />
      )}
      {screen.band && backButton ? (
        <Overlay>
          <BandButtons>{backButton}</BandButtons>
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
          <DishCard dish={edited} meal={meal} start={cardStart} reviewing />
        </Overlay>
      ) : null}
    </View>
  )
}
