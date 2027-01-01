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
import { useRouter } from 'expo-router'
import { useEffect, useRef, useState } from 'react'
import {
  type NativeScrollEvent,
  type NativeSyntheticEvent,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewInstance,
  type ViewStyle,
} from 'react-native'
import { Glass } from '../../components/Glass'
import { Menu } from '../../components/Menu'
import {
  BandButtons,
  navInset,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { Overlay } from '../../components/Overlay'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoThumbs } from '../../components/PhotoThumbs'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { RoundButton, roundButtonSize } from '../../components/RoundButton'
import { Slip, SlipBand, slipPageRatio } from '../../components/Slip'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { useMockSettings } from '../../frame/settings'
import { useStatusBarStyle } from '../../frame/statusBar'
import { canArrange } from '../../mock/arrange'
import type { DaysStart } from '../../mock/dayScenes'
import { dishPhotos } from '../../mock/dishEdit'
import {
  type Dish,
  type Meal,
  type MealSelection,
  mealKey,
  openWriting,
  removeMeal,
  updateRecords,
  useRecords,
} from '../../mock/records'
import { type PhotoWait, useSync } from '../../mock/sync'
import { barsSpace } from '../../shell/barLayout'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { DishCard } from '../record/DishCard'
import { DishLines, DishRemovalAlert } from '../record/DishLines'
import { PlaceSheet } from '../record/PlaceSheet'
import { usePhotoStatus } from '../record/photoStatus'
import { mealPlaceName } from '../record/placeWords'
import { pinnedWhen, reviewWhen } from './dayGroups'
import { MealMemoCard } from './MealMemoCard'
import { RemoveMealSheet } from './RemoveMealSheet'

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

/** The memo's place in the head, the same for one written and for the words that add one. */
const memoPlace: ViewStyle = {
  minHeight: roundButtonSize,
  justifyContent: 'center',
  paddingVertical: space.space2,
  // Only the words take the tap, not the whole line.
  alignSelf: 'flex-start',
}

/**
 * The date, place and memo of the meal, on the page's own paper right above its first photo. A
 * memo is only read here: it is edited from the 「…」 of the meal, as the name of a dish is from its own.
 */
function MealHead({
  meal,
  onMemo,
  onTitleEnd,
}: {
  readonly meal: Meal
  /** Adds the first memo. */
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
      {meal.memo ? (
        <View style={memoPlace}>
          <Text variant="subhead">{meal.memo}</Text>
        </View>
      ) : (
        <Pressable testID="meal-memo" onPress={onMemo} style={memoPlace}>
          <Text variant="subhead" color="inkSecondary">
            {copy.days.memoAdd}
          </Text>
        </Pressable>
      )}
    </View>
  )
}

/** Width divided by height of a dish on the page: of its photo, or of the slip in its place. */
function dishRatio(dish: Dish): number {
  return dish.photo ? (dish.aspectRatio ?? photo.photoCapture) : slipPageRatio
}

/** Whether a dish stands on the page as a band with its name, and not as a square or a photo. */
function useBanded(): (dish: Dish) => boolean {
  const { slip } = useMockSettings().settings
  return (dish) => slip === 'once' && !dish.photo
}

/** Keeps the clock readable while this photo lies under it. */
function ClockOnPhoto({
  dish,
  shown,
  width,
}: {
  readonly dish: Dish
  /** Which of its photos is there. */
  readonly shown: number
  readonly width: number
}) {
  const screen = useScreen()
  const ratio = dishRatio(dish)
  useStatusBarStyle(
    usePhotoStatus(
      dishPhotos(dish)[shown] ?? dish.photo,
      width,
      width / ratio,
      screen.top,
      ratio,
    ),
    'auto',
  )
  return null
}

/**
 * One photo with its name, menu, memo and feeling below it. The other photos of the dish stand
 * small at the foot of it.
 */
function ReviewedDish({
  dish,
  shown,
  onShown,
  width,
  photoHeight,
  unavailable,
  showWaiting,
  viewer,
  onViewer,
  dimmed,
}: {
  readonly dish: Dish
  /** Which of its photos is shown, counted from 0. */
  readonly shown: number
  readonly onShown: (index: number) => void
  /** Width of the page, which the photo fills. */
  readonly width: number
  readonly photoHeight: number
  readonly unavailable?: PhotoWait
  readonly showWaiting: boolean
  readonly viewer: boolean
  readonly onViewer: (open: boolean) => void
  readonly dimmed: boolean
}) {
  const screen = useScreen()
  const image = useRef<ViewInstance>(null)
  const { feelingOpen } = useRecords()
  const aspectRatio = dishRatio(dish)
  const photos = dishPhotos(dish)
  const photoShown = photos[shown] ?? dish.photo
  const banded = useBanded()(dish)
  // A photo as tall as the screen ends under the bars: its small ones stand clear of them.
  const thumbsFoot = Math.max(
    space.space4,
    screen.band ? 0 : width / aspectRatio + barsSpace(screen) - screen.height,
  )

  return (
    <View style={{ opacity: dimmed ? dishFeelingMotion.othersOpacity : 1 }}>
      {banded ? (
        <SlipBand name={dish.name ?? ''} width={width} />
      ) : !photoShown ? (
        <Slip name={dish.name} width={width} height={photoHeight} bleed />
      ) : !unavailable ? (
        <View>
          <Pressable
            ref={image}
            onPress={() => onViewer(true)}
            style={{ aspectRatio }}
          >
            <PhotoFill
              photo={photoShown}
              aspectRatio={aspectRatio}
              style={{ flex: 1 }}
            />
            {feelingOpen ? null : <ZoomMark />}
          </Pressable>
          {photos.length > 1 && !feelingOpen ? (
            <View
              style={{
                position: 'absolute',
                left: 0,
                bottom: 0,
                paddingLeft: screenMargin,
                paddingRight: space.space3,
                paddingTop: space.space4,
                paddingBottom: thumbsFoot,
              }}
            >
              <PhotoThumbs
                photos={photos}
                shown={shown}
                onChoose={onShown}
                onMore={(index) => {
                  onShown(index)
                  onViewer(true)
                }}
              />
            </View>
          ) : null}
        </View>
      ) : (
        <WaitingPhoto
          short={Math.min(width, photoHeight)}
          reason={unavailable}
          large
          words={
            showWaiting && unavailable === 'loading'
              ? copy.days.photoLoading
              : undefined
          }
          style={{ height: photoHeight }}
        />
      )}
      <View
        {...underClockWords}
        // The name must not press against the photo above it.
        style={{ paddingHorizontal: screenMargin, paddingTop: space.space2 }}
      >
        <DishLines dish={dish} reviewing removable named={banded} />
      </View>
      {viewer && !unavailable && photoShown ? (
        <PhotoViewer
          photo={photoShown}
          aspectRatio={aspectRatio}
          from={image}
          among={{ photos, shown, onChoose: onShown }}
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
  const router = useRouter()
  const screen = useScreen()
  const { colors, reduceMotion, textSize } = useTheme()
  const book = bookPages(screen)
  const page = book?.right ?? { left: 0, width: contentWidth(screen) }
  const {
    meal: latest,
    past,
    editing,
    cardStart,
    feelingOpen,
    mealRemoval,
    open,
    removing,
  } = useRecords()
  const key = mealKey(meal)
  const removal = mealRemoval?.mealId === key && !open ? mealRemoval : undefined
  const sheetCoversPage =
    open === 'meal' ||
    open === 'mealPlace' ||
    removal?.layer === 'confirm' ||
    removal?.layer === 'place'
  const more = useRef<ViewInstance>(null)
  const sync = useSync()
  const isBanded = useBanded()
  const { slip } = useMockSettings().settings
  const dishes = [...meal.dishes].reverse()
  /** Finds the placeholder reason for an unavailable photo. */
  function photoWait(id: string): PhotoWait | undefined {
    return (
      sync.photos?.get(id) ??
      (received && !received.has(id) ? 'loading' : undefined)
    )
  }
  // A message can use less height than the original photo, leaving room for the name,
  // feeling and the first lines of a memo when opening at that frame.
  const photoRoom = screen.height - barsSpace(screen) - roundButtonSize * 2
  const memoLines =
    textStyles.subhead.lineHeight * tokenScale(textStyles.subhead, textSize) * 2
  const availablePhotos = sync.photos
    ? new Set(dishes.filter(({ id }) => !photoWait(id)).map(({ id }) => id))
    : received
  const edited = open ? undefined : dishes.find((dish) => dish.id === editing)
  const removed = open ? undefined : dishes.find((dish) => dish.id === removing)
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
  const [photosShown, setPhotosShown] = useState<
    Readonly<Record<string, number>>
  >(
    selection.dishId && start?.photoShown
      ? { [selection.dishId]: start.photoShown }
      : {},
  )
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
  const covered = Boolean(memo || viewer || removal || removed)
  useEffect(() => {
    onCoverChange(covered)
    return () => onCoverChange(false)
  }, [covered, onCoverChange])

  /** Leaves the detail in place on a book or returns to the same point in the list. */
  function back(): void {
    updateRecords({ mealSelection: null, mealRemoval: undefined })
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
    const under = dishes.find(({ id }) => {
      const place = photos.current.get(id)
      return place && place.top <= clock && place.bottom > clock
    })
    setUnderClock(under?.id)
    setPinned(y > 0 && y + titleTop >= titleEnd.current)
    fadeWords(
      paper.current as unknown as HTMLElement | null,
      // Over a band the line before it would show between the clock and the buttons.
      screen.band ? 0 : screen.top + (slip === 'once' ? navRowHeight / 2 : 0),
    )
  }

  /** Closes what the 「…」 of the meal opened. */
  function closeRemoval(): void {
    updateRecords({ mealRemoval: undefined })
  }

  const backButton = onBack ? <RoundButton icon="back" onPress={back} /> : null
  const moreButton = (
    <View ref={more} testID="meal-more">
      <RoundButton
        icon="more"
        onPress={() =>
          updateRecords({ mealRemoval: { mealId: key, layer: 'menu' } })
        }
      />
    </View>
  )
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
        style={[{ flex: 1 }, { overflowAnchor: 'none' } as object]}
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
        {dishes.map((dish, index) => {
          const unavailable = photoWait(dish.id)
          const fullHeight = page.width / dishRatio(dish)
          const photoHeight =
            unavailable && unavailable !== 'loading'
              ? Math.min(fullHeight, photoRoom - (dish.memo ? memoLines : 0))
              : fullHeight
          return (
            <View
              key={dish.id}
              style={{ marginTop: index ? space.space8 : 0 }}
              onLayout={(event) => {
                const { y } = event.nativeEvent.layout
                photos.current.set(dish.id, { top: y, bottom: y + photoHeight })
                if (dish.id !== anchor) return
                // A message in the frame needs to stay below the pinned controls.
                jump.current = isBanded(dish)
                  ? // The name is at the very top of a band: it comes clear of the buttons.
                    Math.max(0, y - titleTop - titleHeight - space.space1)
                  : y +
                    (selection.pinned && !unavailable
                      ? Math.max(0, photoHeight - 240)
                      : 0)
                openAtPhoto()
              }}
            >
              {/* What is opened over the page has the clock to itself. */}
              {underClock === dish.id &&
              !edited &&
              !screen.band &&
              dish.photo &&
              !unavailable ? (
                <ClockOnPhoto
                  dish={dish}
                  shown={photosShown[dish.id] ?? 0}
                  width={page.width}
                />
              ) : null}
              <ReviewedDish
                dish={dish}
                shown={photosShown[dish.id] ?? 0}
                onShown={(index) =>
                  setPhotosShown((now) => ({ ...now, [dish.id]: index }))
                }
                width={page.width}
                photoHeight={photoHeight}
                unavailable={unavailable}
                showWaiting={dish.id === showing}
                viewer={viewer === dish.id}
                dimmed={feelingOpen !== null && feelingOpen !== dish.id}
                onViewer={(open) => setViewer(open ? dish.id : undefined)}
              />
            </View>
          )
        })}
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
      {screen.band ? null : (
        <TopButtons
          span={{ left: 0, width: page.width }}
          left={backButton}
          right={moreButton}
        />
      )}
      {screen.band && !sheetCoversPage ? (
        <Overlay>
          {/* On a book the list is still there, and so is its gear, above this one. */}
          <BandButtons after={book ? 1 : 0}>
            {backButton}
            {/* The memo's × and ✓ take the places of the first two; this one goes away. */}
            {book && memo ? null : moreButton}
          </BandButtons>
        </Overlay>
      ) : null}
      {removal?.layer === 'menu' ? (
        <Overlay>
          <Menu
            from={more}
            span={page}
            heading={mealPlaceName(meal)}
            onClose={closeRemoval}
            items={[
              // To いまの食事 a dish is added from the ＋ of the strip, on this same page.
              ...(meal.now
                ? []
                : [
                    {
                      label: copy.meal.add,
                      icon: 'plus' as const,
                      testID: 'menu-add-dish',
                      onPress: () => {
                        openWriting({ mealId: key })
                        router.push('/write')
                      },
                    },
                  ]),
              {
                label: copy.place.change,
                icon: 'pin',
                testID: 'menu-place',
                onPress: () =>
                  updateRecords({
                    mealRemoval: { mealId: key, layer: 'place' },
                  }),
              },
              {
                label: copy.days.memoEdit,
                icon: 'edit',
                testID: 'menu-memo',
                onPress: () => {
                  closeRemoval()
                  setMemo('writing')
                },
              },
              ...(canArrange({ meal: latest, past }, key)
                ? [
                    {
                      label: copy.arrange.title,
                      icon: 'split' as const,
                      testID: 'menu-arrange',
                      onPress: () =>
                        updateRecords({
                          mealRemoval: undefined,
                          arranging: { mealId: key },
                        }),
                    },
                  ]
                : []),
              {
                label: copy.meal.removeMeal,
                icon: 'exclude',
                testID: 'menu-remove-meal',
                destructive: true,
                onPress: () =>
                  updateRecords({
                    mealRemoval: { mealId: key, layer: 'confirm' },
                  }),
              },
            ]}
          />
        </Overlay>
      ) : null}
      {removal?.layer === 'place' ? (
        <Overlay>
          <PlaceSheet of="meal" target={meal} onClose={closeRemoval} />
        </Overlay>
      ) : null}
      {removal?.layer === 'confirm' ? (
        <Overlay>
          <RemoveMealSheet
            meal={meal}
            received={availablePhotos}
            settled={removal.settled}
            onClose={closeRemoval}
            onRemove={() => removeMeal(key)}
          />
        </Overlay>
      ) : null}
      {removed ? (
        <DishRemovalAlert dish={removed} meal={meal} reviewing />
      ) : null}
      {memo ? (
        <Overlay>
          <MealMemoCard
            meal={meal}
            received={availablePhotos}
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
