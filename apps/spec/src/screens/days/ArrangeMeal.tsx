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
import { CloseMark } from '../../components/CardButtons'
import { Icon } from '../../components/Icon'
import {
  BandButtons,
  navInset,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { PaperGrain } from '../../components/PaperGrain'
import { roundButtonSize } from '../../components/RoundButton'
import { useSheetMotion } from '../../components/sheetMotion'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { useMockSettings } from '../../frame/settings'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  type Arranged,
  type Arrangement,
  chosenDishes,
  mealsBeside,
  merge,
  move,
  namesOf,
  openArrangement,
  pair,
  placesToChoose,
  recordArranged,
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
  updateRecords,
} from '../../mock/records'
import { useSpace, useTheme } from '../../theme/theme'
import { mealPlaceName } from '../record/placeWords'
import {
  ChosenPanel,
  DishName,
  DishPrint,
  FoldedPanel,
  MergePanel,
  MorePhotos,
  NamePanel,
  PanelFrame,
  PlacePanel,
  useLargeText,
} from './ArrangePanel'

/** How softly the page ends under the clock. */
const clockFade = 12

/** Size of the circle a photo is chosen by. */
const photoCircle = 24

/** How far it stands in from the corner. */
const circleInset = 7

/** How much of the paper lies over a chosen photo: the circle alone is lost on a dark one. */
const chosenVeil = 0.32

/** Scrolled this far, the page has come under the clock. */
const underClock = 8

/** Marks what must not stop half under ×: the title, what to do first, the place, the circles, and the names of the chosen dishes. */
const kept = { dataSet: { arrangeKept: '' } } as object

/** Marks a slip: only the name on it must not stop half under ×, not the whole of the slip. */
const keptName = { dataSet: { arrangeName: '' } } as object

/** Fixed colors of the circle: it lies on a photo, whatever the paper. */
const onPhoto = {
  edge: '#FFFFFF',
  empty: 'rgba(0, 0, 0, 0.24)',
  filled: '#16130F',
  check: '#FFFFFF',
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

/** What a mark is about: the name alone on a slip, which is the innermost of it, else all of it. */
function markedPart(node: HTMLElement): HTMLElement {
  let part = node
  if (node.dataset.arrangeName !== undefined)
    while (part.firstElementChild) part = part.firstElementChild as HTMLElement
  return part
}

/** A photo to choose, with its name under it. The whole of it takes the press. */
function ChoosePhoto({
  dish,
  size,
  chosen,
  asking,
  onPress,
}: {
  readonly dish: Dish
  readonly size: number
  readonly chosen: boolean
  /** The foot asks for something else, and photos are not chosen now. */
  readonly asking: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  const nameOnSlip = useMockSettings().settings.slip === 'once'
  // On a slip it is drawn with the inks of the paper, which the slip is a part of.
  const circle = dish.photo
    ? onPhoto
    : {
        edge: colors.inkSecondary,
        empty: 'transparent',
        filled: colors.ink,
        check: colors.paper,
      }
  return (
    <Pressable
      role="button"
      testID={`arrange-${dish.id}`}
      {...({ dataSet: { arrangeDish: dish.id } } as object)}
      disabled={asking}
      onPress={onPress}
      style={({ pressed }) => ({ width: size, opacity: pressed ? 0.8 : 1 })}
    >
      <View>
        <View {...(dish.photo ? {} : keptName)}>
          <DishPrint
            dish={dish}
            size={size}
            footed={photoCircle + circleInset}
          />
        </View>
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
        {asking && !chosen ? null : (
          <View
            pointerEvents="none"
            {...kept}
            style={{
              position: 'absolute',
              right: circleInset,
              bottom: circleInset,
              width: photoCircle,
              height: photoCircle,
              borderRadius: photoCircle / 2,
              borderWidth: line.noteRule,
              borderColor: circle.edge,
              backgroundColor: chosen ? circle.filled : circle.empty,
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            {chosen ? (
              <Icon name="check" size={15} tint={circle.check} />
            ) : null}
          </View>
        )}
      </View>
      {/* On a slip that bears the name, it is not written twice. */}
      {!dish.photo && nameOnSlip ? null : (
        <View style={{ paddingTop: space.space2 }} {...(chosen ? kept : {})}>
          <DishName dish={dish} lines={2} />
        </View>
      )}
    </Pressable>
  )
}

/** The place of the meal over its photos to choose from. */
function MealPhotos({
  meal,
  width,
  chosen,
  asking,
  onChoose,
}: {
  readonly meal: Meal
  readonly width: number
  readonly chosen: ReadonlySet<string>
  readonly asking: boolean
  readonly onChoose: (id: string) => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const large = useLargeText()
  const columns = (screen.fold?.axis === 'horizontal' ? 4 : 3) - (large ? 1 : 0)
  const gap = space[printGap]
  const size = (width - gap * (columns - 1)) / columns
  return (
    <>
      <View {...kept}>
        <Text
          variant={daysText.place}
          color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
        >
          {mealPlaceName(meal)}
        </Text>
      </View>
      <View
        style={{
          marginTop: s('space3'),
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
            asking={asking}
            onPress={() => onChoose(dish.id)}
          />
        ))}
      </View>
    </>
  )
}

/** The page once the meal is found. */
function ArrangePage({
  start,
  arrangement,
  onArranged,
}: {
  readonly start: ArrangeStart
  /** The day as it is recorded. */
  readonly arrangement: Arrangement
  readonly onArranged?: () => void
}) {
  // It covers the photo that asked for light marks.
  useStatusBarStyle('auto')
  const screen = useScreen()
  const { colors, reduceMotion } = useTheme()
  const s = useSpace()
  const book = bookPages(screen)
  const page = book?.left ?? { left: 0, width: contentWidth(screen) }
  const [chosen, setChosen] = useState<ReadonlySet<string>>(
    () => new Set(start.chosen),
  )
  const [folded, setFolded] = useState(start.folded ?? false)
  // The meal to merge with, while one of the two places is to be chosen.
  const [merging, setMerging] = useState(() =>
    arrangement.meals.find((meal) => mealKey(meal) === start.merging),
  )
  // The names differ, and one of them is to be chosen.
  const [naming, setNaming] = useState(start.naming ?? false)
  const asking = !!merging || naming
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
  const pull = usePull(() => leave())
  const done = useRef(false)
  const top = screen.top + daysLayout.mealNav

  /** Keeps how much of the foot is covered, for the end of the page and for what comes into view. */
  function cover(height: number): void {
    covered.current = height
    setFoot(height)
  }

  // With nothing chosen and no other meal that day there is nothing to do yet, and no panel.
  const beside = mealsBeside(arrangement)
  const paneled = !!(merging || chosen.size || beside.before || beside.after)
  useLayoutEffect(() => {
    if (paneled) return
    covered.current = 0
    setFoot(0)
  }, [paneled])

  /**
   * One press does it: what is under the page is already the outcome as the page goes down.
   * @param arranged - The outcome.
   */
  function finish(arranged: Arranged | undefined): void {
    if (!arranged || done.current) return
    done.current = true
    recordArranged(arranged)
    onArranged?.()
    leave()
  }

  /** Merges with a whole meal, once it is known which of two places it is at. */
  function mergeWith(meal: Meal, place?: Place): void {
    if (!place && placesToChoose(arrangement, meal).length) setMerging(meal)
    else finish(merge(arrangement, mealKey(meal), place))
  }

  /**
   * Scrolls as little as it takes to bring a part clear of the foot. It goes on a little where the
   * place, a circle, the name of a chosen dish or a name on a slip would stop half under ×, but never
   * so far that the part itself comes under it.
   * @param part - The part.
   * @param animated - Whether it is seen to scroll.
   */
  function bring(part: HTMLElement, animated: boolean): void {
    const root = content.current as unknown as HTMLElement | null
    if (!root) return
    const foot = book ? screen.bottom : covered.current
    const end = topIn(part, root) + part.offsetHeight + space.space2
    const least = Math.max(at.current, end + foot - screen.height)
    if (least <= at.current) return
    // In the band it stands beside the page.
    const from = screen.band ? 0 : screen.top - clockFade
    const until = screen.band
      ? 1
      : screen.top + (navRowHeight + roundButtonSize) / 2
    const spans = [
      ...root.querySelectorAll<HTMLElement>(
        '[data-arrange-kept], [data-arrange-name]',
      ),
    ].map((node) => {
      const marked = markedPart(node)
      const start = topIn(marked, root)
      return { start, end: start + marked.offsetHeight }
    })
    let y = least
    for (const span of spans)
      if (span.start < y + until && span.end > y + from) y = span.end - from
    y = Math.max(least, Math.min(y, topIn(part, root) - until))
    // Near the end of the page there has to be something to scroll over.
    const room = Math.max(
      0,
      y + screen.height - (root.offsetHeight - added.current),
    )
    added.current = room
    setAim({ y, room, animated })
  }

  // Only once the page has the room to come there.
  useLayoutEffect(() => {
    if (aim) paper.current?.scrollTo({ y: aim.y, animated: aim.animated })
  }, [aim])

  /** A dish just chosen that the panel would cover comes out above it, its name too. */
  function reveal(id: string, animated = !reduceMotion): void {
    requestAnimationFrame(() => {
      const cell = (
        content.current as unknown as HTMLElement | null
      )?.querySelector<HTMLElement>(`[data-arrange-dish="${CSS.escape(id)}"]`)
      if (cell) bring(cell, animated)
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

  // The page opens at the dish asked for, or with the last chosen one in sight.
  useEffect(() => {
    const last = start.chosen?.at(-1)
    // Once the page has grown by the room for what stands at its foot now.
    const frame = requestAnimationFrame(() => {
      const root = content.current as unknown as HTMLElement | null
      const dish =
        start.scrollTo &&
        root?.querySelector<HTMLElement>(
          `[data-arrange-dish="${CSS.escape(start.scrollTo)}"]`,
        )
      if (root && dish)
        paper.current?.scrollTo({ y: topIn(dish, root) - top, animated: false })
      else if (last) reveal(last, false)
    })
    return () => cancelAnimationFrame(frame)
  }, [])

  const closeButton = (
    <View testID="arrange-close">
      <CloseMark onPress={() => leave()} />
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
            <View {...kept}>
              <Text
                variant="body"
                maxScale={1.2}
                numberOfLines={1}
                style={{ fontWeight: '600' }}
              >
                {copy.arrange.title}
              </Text>
            </View>
          </View>
          {/* Close under the title, which it goes with. Its room stays once it is done. */}
          <View
            style={{
              marginTop: -space.space3,
              marginBottom: s('space4'),
              opacity: asking || chosen.size ? 0 : 1,
            }}
            {...kept}
          >
            <Text
              variant="footnote"
              color="inkSecondary"
              style={{ textAlign: 'center' }}
            >
              {copy.arrange.chooseDishes}
            </Text>
          </View>
          <MealPhotos
            meal={arrangement.opened}
            width={page.width - screenMargin * 2}
            chosen={chosen}
            asking={asking}
            onChoose={choose}
          />
        </View>
      </ScrollView>
      {screen.band ? (
        <BandButtons>{closeButton}</BandButtons>
      ) : (
        <TopButtons right={closeButton} />
      )}
      {paneled ? (
        <PanelFrame
          key={
            merging
              ? 'place'
              : naming
                ? 'name'
                : chosen.size
                  ? folded
                    ? 'folded'
                    : 'chosen'
                  : 'merge'
          }
          onFold={
            chosen.size && !folded && !asking
              ? () => setFolded(true)
              : undefined
          }
          onHeight={cover}
        >
          {merging ? (
            <PlacePanel
              places={placesToChoose(arrangement, merging)}
              onChoose={(place) => mergeWith(merging, place)}
              onBack={() => setMerging(undefined)}
            />
          ) : naming ? (
            <NamePanel
              dishes={chosenDishes(arrangement, chosen)}
              onChoose={(id) => finish(pair(arrangement, chosen, id))}
              onBack={() => setNaming(false)}
            />
          ) : !chosen.size ? (
            <MergePanel arrangement={arrangement} onMerge={mergeWith} />
          ) : folded && !book ? (
            <FoldedPanel
              dishes={chosenDishes(arrangement, chosen)}
              onUnfold={() => setFolded(false)}
            />
          ) : (
            <ChosenPanel
              arrangement={arrangement}
              chosen={chosen}
              onSplit={() => finish(split(arrangement, chosen))}
              onMove={(meal) =>
                finish(move(arrangement, chosen, mealKey(meal)))
              }
              onMerge={mergeWith}
              onPair={() => {
                if (namesOf(chosenDishes(arrangement, chosen)).length > 1)
                  setNaming(true)
                else finish(pair(arrangement, chosen))
              }}
              onApart={() => {
                const [id] = chosen
                if (id) finish(takeApart(arrangement, id))
              }}
            />
          )}
        </PanelFrame>
      ) : null}
    </Animated.View>
  )
}

/**
 * 品を分ける・まとめる: the photos of a meal to choose from, and at the foot what can be done with them.
 * One press records it, and the page goes down over its outcome in 日々.
 */
export function ArrangeMeal({
  start,
  onArranged,
}: {
  readonly start: ArrangeStart
  /** Called once it is recorded, to bring 日々 up where another tab is open. */
  readonly onArranged?: () => void
}) {
  const [arrangement] = useState(() =>
    openArrangement(readRecords(), start.mealId),
  )
  return arrangement ? (
    <ArrangePage
      start={start}
      arrangement={arrangement}
      onArranged={onArranged}
    />
  ) : null
}
