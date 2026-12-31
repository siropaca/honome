import { copy } from '@honome/copy'
import {
  daysLayout,
  daysText,
  line,
  printGap,
  radius,
  screenMargin,
  space,
  withAlpha,
} from '@honome/design'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  Animated,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  View,
  type ViewInstance,
} from 'react-native'
import { usePull } from '../../components/BottomSheet'
import { CloseMark, DoneMark } from '../../components/CardButtons'
import { Icon } from '../../components/Icon'
import {
  BandButtons,
  navInset,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { roundButtonSize } from '../../components/RoundButton'
import { Rule } from '../../components/Rule'
import { useSheetMotion } from '../../components/sheetMotion'
import { Text } from '../../components/Text'
import {
  Toast,
  useRoomUnderToast,
  useToast,
  useToastLine,
} from '../../components/Toast'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  type Arrangement,
  choosePlaceOf,
  chosenDishes,
  isArranged,
  keepArrangement,
  merge,
  mergeChosen,
  move,
  openArrangement,
  pair,
  shownMeals,
  split,
  takeApart,
} from '../../mock/arrange'
import {
  type ArrangeStart,
  type Dish,
  type Meal,
  mealKey,
  type Place,
  readRecords,
  samePlace,
  updateRecords,
} from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'
import { mealPlaceName, placeName } from '../record/placeWords'
import {
  AskPanel,
  ChoiceRow,
  ChosenPanel,
  DishName,
  DishPrint,
  FoldedPanel,
  MorePhotos,
  PanelFrame,
  stepWords,
  useLargeText,
} from './ArrangePanel'

/** How softly the page ends under the clock. */
const clockFade = 12

/** Size of the circle a photo is chosen by. */
const photoCircle = 24

/** How much of the paper lies over a chosen photo: the circle alone is lost on a dark one. */
const chosenVeil = 0.32

/** Scrolled this far, the page has come under the clock. */
const underClock = 8

/** Marks what must not stop half under × and ✓: the heads, and the names of the chosen dishes. */
const kept = { dataSet: { arrangeKept: '' } } as object

/** Fixed colors of the circle: it lies on a photo, whatever the paper. */
const onPhoto = {
  edge: '#FFFFFF',
  empty: 'rgba(0, 0, 0, 0.24)',
  filled: '#16130F',
} as const

/** Where a part of the page begins, from the top of what scrolls. */
function topIn(part: HTMLElement, page: HTMLElement): number {
  let top = 0
  let node: HTMLElement | null = part
  while (node && node !== page) {
    top += node.offsetTop
    node = node.offsetParent as HTMLElement | null
  }
  return top
}

/** A photo to choose, with its name under it. The whole of it takes the press. */
function ChoosePhoto({
  dish,
  size,
  chosen,
  onPress,
}: {
  readonly dish: Dish
  readonly size: number
  readonly chosen: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  return (
    <Pressable
      role="button"
      testID={`arrange-${dish.id}`}
      {...({ dataSet: { arrangeDish: dish.id } } as object)}
      onPress={onPress}
      style={({ pressed }) => ({ width: size, opacity: pressed ? 0.8 : 1 })}
    >
      <View>
        <DishPrint dish={dish} size={size} />
        {chosen ? (
          <View
            pointerEvents="none"
            style={{
              position: 'absolute',
              inset: 0,
              borderRadius: radius.radiusPhoto,
              backgroundColor: withAlpha(colors.paper, chosenVeil),
            }}
          />
        ) : null}
        <MorePhotos dish={dish} />
        <View
          pointerEvents="none"
          style={{
            position: 'absolute',
            right: 7,
            bottom: 7,
            width: photoCircle,
            height: photoCircle,
            borderRadius: photoCircle / 2,
            borderWidth: line.noteRule,
            borderColor: onPhoto.edge,
            backgroundColor: chosen ? onPhoto.filled : onPhoto.empty,
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          {chosen ? <Icon name="check" size={15} tint={onPhoto.edge} /> : null}
        </View>
      </View>
      <View style={{ paddingTop: space.space2 }} {...(chosen ? kept : {})}>
        <DishName dish={dish} lines={2} />
        <Text variant="caption" color="inkSecondary">
          {dish.time}
        </Text>
      </View>
    </Pressable>
  )
}

/** The places of merged meals, one of them chosen. */
function PlaceChoices({
  places,
  chosen,
  onChoose,
}: {
  readonly places: readonly Place[]
  readonly chosen: Place
  readonly onChoose: (place: Place) => void
}) {
  return (
    <>
      {places.map((place) => (
        <ChoiceRow
          key={`${place.type}-${placeName(place)}`}
          on={samePlace(place, chosen)}
          onPress={() => onChoose(place)}
        >
          <Text variant={daysText.place}>{placeName(place)}</Text>
        </ChoiceRow>
      ))}
    </>
  )
}

/** One meal of the page: its place, which tells it from the next one, over its photos to choose from. */
function ArrangedMeal({
  meal,
  places,
  width,
  chosen,
  onChoose,
  onPlace,
}: {
  readonly meal: Meal
  readonly places?: readonly Place[]
  readonly width: number
  readonly chosen: ReadonlySet<string>
  readonly onChoose: (id: string) => void
  readonly onPlace: (place: Place) => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const large = useLargeText()
  const columns = (screen.fold?.axis === 'horizontal' ? 4 : 3) - (large ? 1 : 0)
  const gap = space[printGap]
  const size = (width - gap * (columns - 1)) / columns
  return (
    <>
      <View
        {...kept}
        // The first choice begins where the place of any other meal does.
        style={
          places && {
            marginTop: (daysText.place.lineHeight - roundButtonSize) / 2,
          }
        }
      >
        {places ? (
          <PlaceChoices
            places={places}
            chosen={meal.place}
            onChoose={onPlace}
          />
        ) : (
          <Text
            variant={daysText.place}
            color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
          >
            {mealPlaceName(meal)}
          </Text>
        )}
      </View>
      <View
        style={{
          // The rows of the choices bring room of their own.
          marginTop: places ? space.space1 : s('space3'),
          flexDirection: 'row',
          flexWrap: 'wrap',
          columnGap: gap,
          rowGap: s('space4'),
        }}
      >
        {[...meal.dishes].reverse().map((dish) => (
          <ChoosePhoto
            key={dish.id}
            dish={dish}
            size={size}
            chosen={chosen.has(dish.id)}
            onPress={() => onChoose(dish.id)}
          />
        ))}
      </View>
    </>
  )
}

/** What was just done, in the toast every page tells it in, clear of × and ✓. Each action has its own. */
function StepToast({
  text,
  stays,
  onBottom,
}: {
  readonly text: string
  /** It does not close by itself (the patterns). */
  readonly stays: boolean
  readonly onBottom: (bottom: number) => void
}) {
  const screen = useScreen()
  const [shown, close] = useToast(text, !stays)
  if (!shown) return null
  return (
    <Toast
      text={text}
      // On a book 元に戻す is on the right page.
      page={bookPages(screen)?.left ?? { left: 0, width: contentWidth(screen) }}
      under={
        screen.band
          ? undefined
          : screen.top + (navRowHeight + roundButtonSize) / 2
      }
      onClose={close}
      onBottom={onBottom}
    />
  )
}

/** The page once the meal is found. */
function ArrangePage({
  start,
  opening,
}: {
  readonly start: ArrangeStart
  /** The day as it is recorded. */
  readonly opening: Arrangement
}) {
  // It covers the photo that asked for light marks.
  useStatusBarStyle('auto')
  const screen = useScreen()
  const { colors, reduceMotion } = useTheme()
  const s = useSpace()
  const book = bookPages(screen)
  const page = book?.left ?? { left: 0, width: contentWidth(screen) }
  const [arrangement, setArrangement] = useState(
    () =>
      start.done ?? (start.apart ? takeApart(opening, start.apart) : opening),
  )
  const [chosen, setChosen] = useState<ReadonlySet<string>>(
    () => new Set(start.chosen),
  )
  const [told, setTold] = useState<
    { readonly id: number; readonly text: string } | undefined
  >(() =>
    arrangement.last && !start.chosen?.length
      ? { id: 0, text: stepWords(arrangement.last) }
      : undefined,
  )
  const [folded, setFolded] = useState(start.folded ?? false)
  const [asking, setAsking] = useState(start.discarding ?? false)
  const [scrolled, setScrolled] = useState(false)
  const [foot, setFoot] = useState(0)
  const [aim, setAim] = useState<{
    readonly y: number
    /** Paper added under the last photo, so that the page can come to it. */
    readonly room: number
    readonly animated: boolean
  }>()
  const added = useRef(0)
  const paper = useRef<ScrollViewInstance>(null)
  const content = useRef<ViewInstance>(null)
  const at = useRef(0)
  const covered = useRef(0)
  const { up, travel, leave } = useSheetMotion(() =>
    updateRecords({ arranging: undefined }),
  )
  useLayoutEffect(() => {
    if (start.settled) up.setValue(1)
  }, [start.settled, up])
  const pull = usePull(close)
  const changed = isArranged(arrangement, opening)
  const top = screen.top + daysLayout.mealNav
  const { last } = arrangement
  const undo = last && (() => put(last.before))
  const toastLine = useToastLine()
  // The places to choose from stand clear of the toast, and stay where they are until one is chosen.
  const [toastEnd, setToastEnd] = useState<number>()
  const [firstMeal] = shownMeals(arrangement)
  const room = useRoomUnderToast(
    firstMeal && arrangement.places[mealKey(firstMeal)] ? toastEnd : undefined,
    top,
  )

  /** Keeps how much of the foot is covered, for the end of the page and for what comes into view. */
  function cover(height: number): void {
    covered.current = height
    setFoot(height)
  }

  /** × and a pull down: asks first when something was changed. */
  function close(): void {
    if (changed) {
      pull.y.setValue(0)
      setAsking(true)
    } else leave()
  }

  /** ✓: records everything at once, under the page as it goes down. With nothing changed it only closes. */
  function keep(): void {
    if (changed) updateRecords(keepArrangement(readRecords(), arrangement))
    leave()
  }

  /**
   * Scrolls as little as it takes to bring a part clear of the foot. It goes on a little where a head
   * or the name of a chosen dish would stop half under × and ✓.
   * @param part - The part.
   * @param limit - No further than this.
   */
  function bring(part: HTMLElement, limit: number, animated: boolean): void {
    const root = content.current as unknown as HTMLElement | null
    if (!root) return
    const foot = book ? screen.bottom : covered.current
    const end = topIn(part, root) + part.offsetHeight + space.space2
    const least = Math.max(at.current, end + foot - screen.height)
    if (least <= at.current && at.current <= limit) return
    // In the band they stand beside the page.
    const from = screen.band ? 0 : screen.top - clockFade
    const until = screen.band
      ? 1
      : screen.top + (navRowHeight + roundButtonSize) / 2
    const spans = [
      ...root.querySelectorAll<HTMLElement>('[data-arrange-kept]'),
    ].map((node) => {
      const start = topIn(node, root)
      return { start, end: start + node.offsetHeight }
    })
    let y = Math.min(least, limit)
    for (const span of spans)
      if (span.start < y + until && span.end > y + from) y = span.end - from
    const to = Math.max(0, y > limit ? Math.min(least, limit) : y)
    // Near the end of the page there has to be something to scroll over.
    const room = Math.max(
      0,
      to + screen.height - (root.offsetHeight - added.current),
    )
    added.current = room
    setAim({ y: to, room, animated })
  }

  // Only once the page has the room to come there.
  useLayoutEffect(() => {
    if (aim) paper.current?.scrollTo({ y: aim.y, animated: aim.animated })
  }, [aim])

  /** A dish just chosen that the panel would cover comes out above it, its name and time too. */
  function reveal(id: string, animated = !reduceMotion): void {
    requestAnimationFrame(() => {
      const cell = (
        content.current as unknown as HTMLElement | null
      )?.querySelector<HTMLElement>(`[data-arrange-dish="${CSS.escape(id)}"]`)
      if (cell) bring(cell, Number.POSITIVE_INFINITY, animated)
    })
  }

  /** Chooses a dish, or no longer. */
  function choose(id: string): void {
    const next = new Set(chosen)
    if (!next.delete(id)) next.add(id)
    setChosen(next)
    if (!next.size) setFolded(false)
    if (next.has(id)) reveal(id)
  }

  /** Puts the outcome of an action on the page, nothing chosen any more. */
  function put(next: Arrangement): void {
    setArrangement(next)
    setChosen(new Set())
    setFolded(false)
    setToastEnd(undefined)
    // What is taken back is seen on the page.
    setTold(
      (now) =>
        next.last && { id: (now?.id ?? 0) + 1, text: stepWords(next.last) },
    )
  }

  // The meal an action ended in comes into view, as little as it takes.
  const reached = arrangement.last
  const first = useRef(true)
  useEffect(() => {
    const opened = first.current
    first.current = false
    // Once the page has grown by the room for what stands at its foot now.
    const frame = requestAnimationFrame(() => {
      const root = content.current as unknown as HTMLElement | null
      const find = (name: string, id: string | undefined) =>
        id === undefined
          ? null
          : root?.querySelector<HTMLElement>(
              `[data-${name}="${CSS.escape(id)}"]`,
            )
      const last = start.chosen?.at(-1) ?? start.apart
      if (opened && last && !start.scrollTo) {
        reveal(last, false)
        return
      }
      const dish = opened ? find('arrange-dish', start.scrollTo) : null
      if (root && dish) {
        paper.current?.scrollTo({ y: topIn(dish, root) - top, animated: false })
        return
      }
      const meal = find('arrange-meal', reached?.mealId)
      if (!root || !meal) return
      bring(
        meal,
        // Its place is not left under the toast.
        Math.max(0, topIn(meal, root) - top - (screen.band ? 0 : toastLine)),
        !opened && !reduceMotion,
      )
    })
    return () => cancelAnimationFrame(frame)
  }, [reached])

  const closeButton = (
    <View testID="arrange-close">
      <CloseMark onPress={close} />
    </View>
  )
  const doneButton = (
    <View testID="arrange-done">
      <DoneMark onPress={keep} changed={changed} />
    </View>
  )
  const fades =
    screen.band || !scrolled
      ? null
      : ({
          maskImage: `linear-gradient(to bottom, transparent ${screen.top - clockFade}px, black ${screen.top}px)`,
        } as object)
  return (
    <Animated.View
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 40,
        overflow: 'hidden',
        backgroundColor: colors.paper,
        opacity: travel ? 1 : up,
        transform: [{ translateY: pull.y }, ...(travel ? [travel] : [])],
      }}
    >
      <PaperGrain />
      <ScrollView
        ref={paper}
        style={[{ position: 'absolute', top: 0, bottom: 0, ...page }, fades]}
        showsVerticalScrollIndicator={false}
        scrollEventThrottle={16}
        onScroll={({ nativeEvent }) => {
          at.current = nativeEvent.contentOffset.y
          setScrolled(at.current > underClock)
        }}
      >
        <View
          ref={content}
          style={{
            paddingTop: top,
            paddingHorizontal: screenMargin,
            // The last photo can be brought clear of what stands at the foot.
            paddingBottom:
              (book ? screen.bottom : Math.max(foot, screen.bottom)) +
              s('space5') +
              (aim?.room ?? 0),
          }}
        >
          <View
            {...pull.handlers}
            style={[
              {
                position: 'absolute',
                top: 0,
                left: 0,
                right: 0,
                height: screen.top + navRowHeight,
                paddingTop: screen.top,
                paddingHorizontal: screen.band
                  ? screenMargin
                  : navInset + roundButtonSize + space.space2,
                alignItems: 'center',
                justifyContent: 'center',
              },
              { touchAction: 'none' } as object,
            ]}
          >
            <Text
              variant="body"
              maxScale={1.2}
              numberOfLines={1}
              style={{ fontWeight: '600' }}
            >
              {copy.arrange.title}
            </Text>
          </View>
          <Animated.View style={{ height: room }} />
          {shownMeals(arrangement).map((meal, index) => {
            const key = mealKey(meal)
            return (
              <View
                key={key}
                {...({ dataSet: { arrangeMeal: key } } as object)}
              >
                {index ? (
                  <Rule style={{ marginVertical: s('space5') }} />
                ) : null}
                <ArrangedMeal
                  meal={meal}
                  places={arrangement.places[key]}
                  width={page.width - screenMargin * 2}
                  chosen={chosen}
                  onChoose={choose}
                  onPlace={(place) => {
                    setToastEnd(undefined)
                    setArrangement((now) => choosePlaceOf(now, key, place))
                  }}
                />
              </View>
            )
          })}
        </View>
      </ScrollView>
      {screen.band ? (
        <BandButtons>
          {closeButton}
          {doneButton}
        </BandButtons>
      ) : (
        <TopButtons left={closeButton} right={doneButton} />
      )}
      <PanelFrame
        key={chosen.size ? (folded ? 'folded' : 'chosen') : 'ask'}
        onFold={chosen.size && !folded ? () => setFolded(true) : undefined}
        onHeight={cover}
      >
        {!chosen.size ? (
          <AskPanel
            arrangement={arrangement}
            onUndo={undo}
            onMerge={(key) => put(merge(arrangement, key))}
          />
        ) : folded && !book ? (
          <FoldedPanel
            dishes={chosenDishes(arrangement, chosen)}
            onUndo={undo}
            onUnfold={() => setFolded(false)}
          />
        ) : (
          <ChosenPanel
            arrangement={arrangement}
            chosen={chosen}
            onSplit={() => put(split(arrangement, chosen))}
            onMove={(key) => put(move(arrangement, chosen, key))}
            onMerge={(key) => put(mergeChosen(arrangement, chosen, key))}
            onPair={(named) => put(pair(arrangement, chosen, named))}
            onApart={() => {
              const [id] = chosen
              if (id) put(takeApart(arrangement, id))
            }}
          />
        )}
      </PanelFrame>
      {told ? (
        <StepToast
          key={told.id}
          text={told.text}
          stays={told.id === 0 && start.settled === true}
          onBottom={setToastEnd}
        />
      ) : null}
      {asking ? (
        <OsAlert
          title={copy.dish.discardAsk}
          message={copy.dish.discardNote}
          actions={[
            { label: copy.dish.discardNo, onPress: () => setAsking(false) },
            {
              label: copy.dish.discardYes,
              destructive: true,
              onPress: () => {
                setAsking(false)
                leave()
              },
            },
          ]}
        />
      ) : null}
    </Animated.View>
  )
}

/**
 * 品を分ける・まとめる: the photos of a meal to choose from, and at the foot what can be done with them.
 * Nothing is recorded until ✓.
 */
export function ArrangeMeal({ start }: { readonly start: ArrangeStart }) {
  const [opening] = useState(() => openArrangement(readRecords(), start.mealId))
  return opening ? <ArrangePage start={start} opening={opening} /> : null
}
