import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  feelingStamp,
  type IconName,
  line,
  quietMotion,
  radius,
  reducedMotionFadeMs,
  screenMargin,
  space,
  textStyles,
  withAlpha,
} from '@honome/design'
import { feelingLabel } from '@honome/domain'
import type { SamplePhoto } from '@honome/fixtures'
import {
  type ReactNode,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import {
  Animated,
  Easing,
  PanResponder,
  Pressable,
  ScrollView,
  View,
  type ViewInstance,
} from 'react-native'
import { usePull } from '../../components/BottomSheet'
import { buttonMinHeight } from '../../components/Buttons'
import { Icon } from '../../components/Icon'
import { PhotoViewer } from '../../components/PhotoViewer'
import { Print } from '../../components/Print'
import { roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import {
  type Arrangement,
  canSplit,
  chosenDishes,
  mealsBeside,
  namesOf,
  pairOf,
  partsOf,
  photosOf,
} from '../../mock/arrange'
import type { Dish, Meal, Place } from '../../mock/records'
import { useSync } from '../../mock/sync'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'
import { mealPlaceName, placeName } from '../record/placeWords'

/** Sizes of the prints: of a meal beside, of the chosen dishes, and in the lines at the foot. */
const prints = { meal: 44, chosen: 56, part: 52, line: 36 } as const

/** Between prints that belong to one thing. */
const printsGap = space.space1

/** Most prints of the chosen dishes, before the rest is told by its number. */
const maxChosen = 3

/** Size of the circle one of a few things is chosen by. */
const choiceCircle = 22

/** The icons of the actions, all of one size. */
const actionIcons = {
  split: 'newMeal',
  before: 'arrowLeft',
  after: 'arrowRight',
  pair: 'merge',
  apart: 'split',
} as const satisfies Record<string, IconName>

/** The icons of the places to choose from, as 場所を変更 has them. */
const placeIcons = {
  shop: 'shop',
  home: 'home',
  area: 'pin',
  none: 'pin',
} as const satisfies Record<Place['type'], IconName>

/** Size of those icons, and the room before what the action is called. */
const actionIcon = { size: 20, gap: 6 } as const

/** The panel floats this far in from the screen's edges, with a corner that follows them. */
const floating = { inset: 8, radius: 40, radiusSquare: 26 } as const

/** Height of the row of the grabber. */
const grabberRow = 20

/** A finger that has moved up this far opens the folded panel. */
const unfoldDistance = 12

/** How much of the screen's height the panel takes at most. */
const panelShare = 0.62

/** Whether what stands side by side goes one under the other: from 文字を大きく on. */
export function useLargeText(): boolean {
  const { textSize } = useTheme()
  return tokenScale(textStyles.body, textSize) > 1.3
}

/** A square print of a dish, or what stands for it while its photo is not here. */
export function DishPrint({
  dish,
  photo = dish.photo,
  size,
}: {
  readonly dish: Dish
  readonly photo?: SamplePhoto
  readonly size: number
}) {
  const reason = useSync().photos?.get(dish.id)
  if (!reason) return <Print photo={photo} size={size} />
  return (
    <WaitingPhoto
      short={size}
      reason={reason}
      style={{ width: size, height: size, borderRadius: radius.radiusPhoto }}
    />
  )
}

/** How many more there are than the prints shown. */
function MorePrints({
  count,
  size,
}: {
  readonly count: number
  readonly size: number
}) {
  const { colors } = useTheme()
  return (
    <View
      style={{
        width: size,
        height: size,
        borderRadius: radius.radiusPhoto,
        backgroundColor: colors.surface,
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <Text variant="footnote" color="inkSecondary" maxScale={1.2}>
        {`+${count}`}
      </Text>
    </View>
  )
}

/** A few prints side by side, for the lines at the foot. */
function LinePrints({
  photos,
  most,
}: {
  readonly photos: readonly SamplePhoto[]
  readonly most: number
}) {
  // With room for one, the photo says more than its number.
  const shown =
    photos.length > most ? photos.slice(0, Math.max(1, most - 1)) : photos
  const rest = photos.length - shown.length
  return (
    <View style={{ flexDirection: 'row', gap: printsGap }}>
      {shown.map((photo, index) => (
        <Print
          // The same sample can stand twice in a row that is never reordered.
          key={`${photo.key}-${index}`}
          photo={photo}
          size={prints.line}
        />
      ))}
      {rest && most > 1 ? <MorePrints count={rest} size={prints.line} /> : null}
    </View>
  )
}

/** A print that opens large when pressed, to tell whether two are of the same drink. */
function ZoomPrint({ dish }: { readonly dish: Dish }) {
  const print = useRef<ViewInstance>(null)
  const [open, setOpen] = useState(false)
  return (
    <>
      <Pressable
        role="button"
        ref={print}
        onPress={() => setOpen(true)}
        style={{ opacity: open ? 0 : 1 }}
      >
        <DishPrint dish={dish} size={prints.chosen} />
        <ZoomMark small />
      </Pressable>
      {open ? (
        <PhotoViewer
          photo={dish.photo}
          aspectRatio={dish.aspectRatio}
          from={print}
          onClose={() => setOpen(false)}
        />
      ) : null}
    </>
  )
}

/** The 好み of a dish in its frame, as it is seen on the card. */
function FeelingSeal({ dish }: { readonly dish: Dish }) {
  const { colors } = useTheme()
  const word = dish.feeling
    ? feelingLabel[dish.feeling]
    : dish.declined
      ? copy.dish.feelingDecline
      : undefined
  if (!word) return null
  return (
    <View
      style={{
        flexShrink: 0,
        padding: 1.5,
        borderWidth: line.hairline,
        borderRadius: feelingStamp.radius,
        borderColor: withAlpha(colors.ink, feelingStamp.outerInk),
      }}
    >
      <View
        style={{
          paddingHorizontal: space.space1,
          borderWidth: feelingStamp.innerStroke,
          borderRadius: feelingStamp.radius - feelingStamp.innerRadiusInset,
          borderColor: withAlpha(colors.ink, feelingStamp.innerInk),
        }}
      >
        <Text variant="nameSmall" numberOfLines={1}>
          {word}
        </Text>
      </View>
    </View>
  )
}

/** The name a dish has, or that it has none. */
export function DishName({
  dish,
  lines,
}: {
  readonly dish: Dish
  readonly lines?: number
}) {
  return (
    <Text
      variant="nameSmall"
      color={dish.name ? 'ink' : 'inkPlaceholder'}
      numberOfLines={lines}
    >
      {dish.name || copy.dish.unnamed}
    </Text>
  )
}

/** A whole meal of the same day: its prints, its place, which one it is, and how many dishes there will be. */
function MergeRow({
  side,
  meal,
  count,
  onMerge,
}: {
  readonly side: 'before' | 'after'
  readonly meal: Meal
  /** How many dishes the meal has once they are one. */
  readonly count: number
  readonly onMerge: () => void
}) {
  const s = useSpace()
  const large = useLargeText()
  const dishes = [...meal.dishes].reverse().slice(0, large ? 1 : 2)
  return (
    <View
      style={{
        minHeight: 64,
        paddingVertical: large ? s('space2') : 0,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space3'),
      }}
    >
      <View style={{ flexDirection: 'row', gap: printsGap }}>
        {dishes.map((dish) => (
          <DishPrint key={dish.id} dish={dish} size={prints.meal} />
        ))}
      </View>
      <View style={{ flex: 1, minWidth: 0 }}>
        <Text
          variant="name"
          numberOfLines={1}
          color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
          style={{ fontWeight: '600' }}
        >
          {mealPlaceName(meal)}
        </Text>
        <Text variant="footnote" color="inkSecondary">
          {`${copy.arrange[side]} · ${meal.dishes.length}${copy.meal.dishes} → ${count}${copy.meal.dishes}`}
        </Text>
      </View>
      <TextButton
        testID={`arrange-merge-${side}`}
        label={copy.arrange.merge}
        onPress={onMerge}
      />
    </View>
  )
}

/** What the panel asks for, with what goes back from it. */
function PanelTitle({
  title,
  onBack,
}: {
  readonly title: string
  readonly onBack?: () => void
}) {
  const s = useSpace()
  return (
    <View
      style={{
        minHeight: roundButtonSize,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space3'),
      }}
    >
      <Text
        variant="subhead"
        style={{ flex: 1, minWidth: 0, fontWeight: '600' }}
      >
        {title}
      </Text>
      {onBack ? (
        <TextButton
          testID="arrange-place-back"
          label={copy.arrange.back}
          onPress={onBack}
        />
      ) : null}
    </View>
  )
}

/** Nothing chosen: what to do first, and the meals that can be merged whole. */
export function AskPanel({
  arrangement,
  onMerge,
}: {
  readonly arrangement: Arrangement
  readonly onMerge: (meal: Meal) => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  const beside = mealsBeside(arrangement)
  const { opened } = arrangement
  return (
    <View>
      <PanelTitle title={copy.arrange.choose} />
      {beside.before || beside.after ? (
        <View
          style={{
            marginTop: s('space1'),
            paddingTop: s('space3'),
            borderTopWidth: line.hairline,
            borderTopColor: colors.rule,
          }}
        >
          <Text variant="footnote" color="inkSecondary">
            {copy.arrange.wholeMeals}
          </Text>
          {(['before', 'after'] as const).map((side) => {
            const meal = beside[side]
            return meal ? (
              <MergeRow
                key={side}
                side={side}
                meal={meal}
                count={opened.dishes.length + meal.dishes.length}
                onMerge={() => onMerge(meal)}
              />
            ) : null
          })}
        </View>
      ) : null}
    </View>
  )
}

/** Before meals of different places become one: which of the two it is at. A press merges them. */
export function PlacePanel({
  places,
  onChoose,
  onBack,
}: {
  readonly places: readonly Place[]
  readonly onChoose: (place: Place) => void
  readonly onBack: () => void
}) {
  const s = useSpace()
  const shops = places.every(({ type }) => type === 'shop')
  return (
    <View>
      <PanelTitle
        title={shops ? copy.arrange.whichShop : copy.arrange.whichPlace}
        onBack={onBack}
      />
      <View style={{ gap: s('space2'), marginTop: s('space1') }}>
        {places.map((place, index) => (
          <ActionTile
            key={`${place.type}-${placeName(place)}`}
            icon={placeIcons[place.type]}
            testID={`arrange-place-${index + 1}`}
            onPress={() => onChoose(place)}
          >
            <Text variant="name" style={{ fontWeight: '600' }}>
              {placeName(place)}
            </Text>
          </ActionTile>
        ))}
      </View>
    </View>
  )
}

/** How much larger what the actions are called is, and their icons with it. */
function useLabelScale(): number {
  const { textSize } = useTheme()
  return tokenScale(textStyles.subhead, textSize)
}

/**
 * An action of the panel: every one lies on the same faint ground, its icon in a column of its own
 * and what it leads to beside it.
 */
function ActionTile({
  icon,
  testID,
  onPress,
  basis,
  holds,
  children,
}: {
  readonly icon: IconName
  readonly testID: string
  readonly onPress: () => void
  /** It holds things to press of its own, which a button cannot on the web. */
  readonly holds?: boolean
  /** The width it asks for beside another. */
  readonly basis?: number
  readonly children: ReactNode
}) {
  const { colors } = useTheme()
  const scale = useLabelScale()
  return (
    <Pressable
      role={holds ? undefined : 'button'}
      testID={testID}
      onPress={onPress}
      style={({ pressed }) => ({
        ...(basis === undefined
          ? {}
          : { flexGrow: 1, flexShrink: 0, flexBasis: basis }),
        minWidth: 0,
        minHeight: buttonMinHeight,
        padding: space.space2,
        borderRadius: radius.radiusField,
        backgroundColor: colors.surface,
        justifyContent: 'center',
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <View style={{ flexDirection: 'row', gap: actionIcon.gap }}>
        <View
          style={{
            alignSelf: 'flex-start',
            minHeight: textStyles.subhead.lineHeight * scale,
            justifyContent: 'center',
          }}
        >
          <Icon name={icon} size={actionIcon.size * scale} />
        </View>
        <View style={{ flex: 1, minWidth: 0 }}>{children}</View>
      </View>
    </Pressable>
  )
}

/** What an action is called. */
function ActionLabel({ label }: { readonly label: string }) {
  return (
    <Text variant="subhead" style={{ flexShrink: 1, fontWeight: '600' }}>
      {label}
    </Text>
  )
}

/** The chosen dishes become a meal of their own. */
function SplitTile({
  dishes,
  onPress,
}: {
  readonly dishes: readonly Dish[]
  readonly onPress: () => void
}) {
  const s = useSpace()
  return (
    <ActionTile
      icon={actionIcons.split}
      testID="arrange-action-split"
      onPress={onPress}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-between',
          columnGap: s('space3'),
        }}
      >
        <ActionLabel label={copy.arrange.split} />
        <Text variant="caption" color="inkSecondary">
          {`${dishes.length}${copy.meal.dishes}`}
        </Text>
      </View>
    </ActionTile>
  )
}

/** The chosen dishes go into the meal before or after, or their whole meal does. */
function MoveTile({
  side,
  whole,
  meal,
  onPress,
}: {
  readonly side: 'before' | 'after'
  /** Every dish is chosen, and the meals become one. */
  readonly whole: boolean
  readonly meal: Meal
  readonly onPress: () => void
}) {
  const scale = useLabelScale()
  const large = useLargeText()
  const label = {
    before: whole ? copy.arrange.mergeBefore : copy.arrange.moveBefore,
    after: whole ? copy.arrange.mergeAfter : copy.arrange.moveAfter,
  }[side]
  // The place gives way before the label does.
  const width =
    space.space2 * 2 +
    actionIcon.size * scale +
    actionIcon.gap +
    label.length * textStyles.subhead.size * scale
  return (
    <ActionTile
      icon={actionIcons[side]}
      testID={`arrange-action-${side}`}
      onPress={onPress}
      basis={large ? undefined : Math.ceil(width)}
    >
      <ActionLabel label={label} />
      <Text variant="caption" color="inkSecondary" numberOfLines={1}>
        {mealPlaceName(meal)}
      </Text>
    </ActionTile>
  )
}

/** One of a few things to choose from, with its circle. The whole row takes the press. */
function ChoiceRow({
  on,
  onPress,
  children,
}: {
  readonly on: boolean
  readonly onPress: () => void
  readonly children: ReactNode
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <Pressable
      role="button"
      onPress={onPress}
      style={({ pressed }) => ({
        minHeight: roundButtonSize,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space3'),
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <View
        style={{
          flexShrink: 0,
          width: choiceCircle,
          height: choiceCircle,
          borderRadius: choiceCircle / 2,
          borderWidth: on ? 7 : line.noteRule,
          borderColor: on ? colors.ink : colors.inkSecondary,
        }}
      />
      <View style={{ flexShrink: 1, minWidth: 0 }}>{children}</View>
    </Pressable>
  )
}

/** Several dishes chosen: the one they become, with the name and the 好み it gets. */
function PairTile({
  dishes,
  onPair,
}: {
  readonly dishes: readonly Dish[]
  /** Given the dish whose name was chosen, where the names differ. */
  readonly onPair: (named?: string) => void
}) {
  const s = useSpace()
  const large = useLargeText()
  const names = namesOf(dishes)
  const [picked, setPicked] = useState<string>()
  const named = names.find(({ id }) => id === picked) ?? names[0]
  const made = pairOf(dishes, named?.id)
  if (!made) return null
  const shown =
    dishes.length > maxChosen ? dishes.slice(0, maxChosen - 1) : dishes
  const rest = dishes.length - shown.length
  const differ = names.length > 1
  return (
    <ActionTile
      icon={actionIcons.pair}
      testID="arrange-action-pair"
      holds
      onPress={() => onPair(named?.id)}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: s('space2'),
          marginBottom: s('space2'),
        }}
      >
        <ActionLabel label={`${dishes.length}${copy.arrange.pair}`} />
        <FeelingSeal dish={made} />
      </View>
      <View
        style={{
          flexDirection: large || differ ? 'column' : 'row',
          alignItems: large || differ ? 'stretch' : 'center',
          columnGap: s('space3'),
          rowGap: differ ? space.space1 : s('space2'),
        }}
      >
        <View style={{ flexDirection: 'row', gap: printsGap }}>
          {shown.map((dish) => (
            <ZoomPrint key={dish.id} dish={dish} />
          ))}
          {rest ? <MorePrints count={rest} size={prints.chosen} /> : null}
        </View>
        {differ ? (
          <View>
            {names.map((dish) => (
              <ChoiceRow
                key={dish.id}
                on={dish === named}
                onPress={() => setPicked(dish.id)}
              >
                <DishName dish={dish} />
              </ChoiceRow>
            ))}
          </View>
        ) : (
          <View style={large ? undefined : { flex: 1, minWidth: 0 }}>
            <DishName dish={made} />
          </View>
        )}
      </View>
    </ActionTile>
  )
}

/** One dish of several photos chosen: the dishes it goes back to. */
function ApartTile({
  dish,
  onApart,
}: {
  readonly dish: Dish
  readonly onApart: () => void
}) {
  const s = useSpace()
  const parts = partsOf(dish)
  const columns = parts.map((part) => (
    <View
      key={part.id}
      style={
        parts.length > 2
          ? { width: prints.part * 2.6 }
          : { flex: 1, minWidth: 0 }
      }
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'center',
          gap: s('space2'),
          marginBottom: s('space1'),
        }}
      >
        <DishPrint dish={part} size={prints.part} />
        {part.feeling || part.declined ? (
          <FeelingSeal dish={part} />
        ) : (
          <Text
            variant="caption"
            color="inkSecondary"
            style={{ flexShrink: 1 }}
          >
            {copy.arrange.noFeeling}
          </Text>
        )}
      </View>
      <DishName dish={part} lines={2} />
    </View>
  ))
  return (
    <ActionTile
      icon={actionIcons.apart}
      testID="arrange-action-apart"
      onPress={onApart}
    >
      <View style={{ marginBottom: s('space2') }}>
        <ActionLabel label={copy.arrange.apart} />
      </View>
      {parts.length > 2 ? (
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          contentContainerStyle={{ gap: s('space3') }}
        >
          {columns}
        </ScrollView>
      ) : (
        <View style={{ flexDirection: 'row', gap: s('space3') }}>
          {columns}
        </View>
      )}
    </ActionTile>
  )
}

/** Dishes chosen: where they can go, and under a line what they can become. */
export function ChosenPanel({
  arrangement,
  chosen,
  onSplit,
  onMove,
  onMerge,
  onPair,
  onApart,
}: {
  readonly arrangement: Arrangement
  readonly chosen: ReadonlySet<string>
  readonly onSplit: () => void
  readonly onMove: (meal: Meal) => void
  /** Every dish of the meal is chosen: the meal goes whole. */
  readonly onMerge: (meal: Meal) => void
  readonly onPair: (named?: string) => void
  readonly onApart: () => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  const large = useLargeText()
  const dishes = chosenDishes(arrangement, chosen)
  const beside = mealsBeside(arrangement)
  const { before, after } = beside
  const splits = canSplit(arrangement, chosen)
  const [only] = dishes
  const joined = dishes.length === 1 && only?.morePhotos?.length
  // Another dish to choose is on the page.
  const lacks = dishes.length === 1 && splits
  const moves = splits || before || after
  return (
    <View>
      {moves ? (
        <View style={{ gap: s('space2') }}>
          {splits ? <SplitTile dishes={dishes} onPress={onSplit} /> : null}
          {before || after ? (
            <View
              style={{
                flexDirection: large ? 'column' : 'row',
                flexWrap: large ? 'nowrap' : 'wrap',
                gap: space.space2,
              }}
            >
              {(['before', 'after'] as const).map((side) => {
                const meal = beside[side]
                return meal ? (
                  <MoveTile
                    key={side}
                    side={side}
                    whole={!splits}
                    meal={meal}
                    onPress={() => (splits ? onMove : onMerge)(meal)}
                  />
                ) : null
              })}
            </View>
          ) : null}
        </View>
      ) : null}
      {dishes.length > 1 || joined || lacks ? (
        <View
          style={
            moves
              ? {
                  marginTop: s('space3'),
                  paddingTop: s('space3'),
                  borderTopWidth: line.hairline,
                  borderTopColor: colors.rule,
                }
              : { paddingTop: s('space1') }
          }
        >
          {joined && only ? (
            <ApartTile dish={only} onApart={onApart} />
          ) : lacks ? (
            <Text variant="footnote" color="inkSecondary">
              {copy.arrange.pairNeeds}
            </Text>
          ) : (
            <PairTile
              key={dishes.map(({ id }) => id).join()}
              dishes={dishes}
              onPair={onPair}
            />
          )}
        </View>
      ) : null}
    </View>
  )
}

/** The panel folded to one line, to look over the photos. A press or a pull up opens it again. */
export function FoldedPanel({
  dishes,
  onUnfold,
}: {
  readonly dishes: readonly Dish[]
  readonly onUnfold: () => void
}) {
  const s = useSpace()
  const unfold = useRef(onUnfold)
  unfold.current = onUnfold
  const handlers = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponder: (_, g) => g.dy < -unfoldDistance,
        onPanResponderRelease: () => unfold.current(),
      }).panHandlers,
    [],
  )
  return (
    <View
      {...handlers}
      style={[
        { flexDirection: 'row', alignItems: 'center' },
        { touchAction: 'none' } as object,
      ]}
    >
      <Pressable
        role="button"
        onPress={onUnfold}
        style={{
          flex: 1,
          minWidth: 0,
          minHeight: roundButtonSize,
          flexDirection: 'row',
          alignItems: 'center',
          gap: s('space3'),
        }}
      >
        <LinePrints
          photos={dishes.map(({ photo }) => photo)}
          most={maxChosen}
        />
        <Text
          variant="subhead"
          style={{ flex: 1, minWidth: 0, fontWeight: '600' }}
        >
          {`${dishes.length}${copy.arrange.chosen}`}
        </Text>
      </Pressable>
      <Pressable
        role="button"
        onPress={onUnfold}
        style={{
          minHeight: roundButtonSize,
          paddingLeft: s('space3'),
          justifyContent: 'center',
        }}
      >
        <View style={{ transform: [{ rotate: '180deg' }] }}>
          <Icon name="down" size={18} color="inkSecondary" />
        </View>
      </Pressable>
    </View>
  )
}

/** Comes in place of what stood at the foot before, a little from below. */
function Appear({ children }: { readonly children: ReactNode }) {
  const { reduceMotion } = useTheme()
  const up = useRef(new Animated.Value(0)).current
  useEffect(() => {
    Animated.timing(up, {
      toValue: 1,
      duration: reduceMotion ? reducedMotionFadeMs : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
  }, [up, reduceMotion])
  const translateY = up.interpolate({
    inputRange: [0, 1],
    outputRange: [quietMotion.enterRise, 0],
  })
  return (
    <Animated.View
      style={{
        opacity: up,
        transform: reduceMotion ? [] : [{ translateY }],
      }}
    >
      {children}
    </Animated.View>
  )
}

/** Tells the page how much of its foot is covered. */
function useCoveredHeight(onHeight: (height: number) => void) {
  const part = useRef<ViewInstance>(null)
  // After every draw: what is chosen changes its height.
  useLayoutEffect(() => {
    const node = part.current as unknown as HTMLElement | null
    if (node) onHeight(node.offsetHeight)
  })
  return part
}

/**
 * The panel at the foot of the page, over the photos, which stay in reach. Pulled down it folds to
 * one line. On the iPhone Duo opened like a book it is laid as the right page.
 */
export function PanelFrame({
  onFold,
  onHeight,
  children,
}: {
  /** Folds it. Without it there is nothing to pull. */
  readonly onFold?: () => void
  readonly onHeight: (height: number) => void
  readonly children: ReactNode
}) {
  const screen = useScreen()
  const { colors } = useTheme()
  const book = bookPages(screen)
  const pull = usePull(() => {
    pull.y.setValue(0)
    onFold?.()
  })
  const part = useCoveredHeight(onHeight)
  const content = (
    <ScrollView
      style={{ flexGrow: 0, flexShrink: 1 }}
      showsVerticalScrollIndicator={false}
    >
      <Appear>{children}</Appear>
    </ScrollView>
  )
  if (book)
    return (
      <View
        style={{
          position: 'absolute',
          top: screen.top + space.space4,
          bottom: screen.bottom,
          left: book.right.left,
          width: book.right.width,
          paddingHorizontal: screenMargin,
          zIndex: 25,
        }}
      >
        {content}
      </View>
    )
  // A phone with a home button has square corners, and no safe area under the panel.
  const corner = screen.bottom ? floating.radius : floating.radiusSquare
  return (
    <View
      ref={part}
      pointerEvents="box-none"
      style={{
        position: 'absolute',
        bottom: 0,
        left: 0,
        width: contentWidth(screen),
        paddingHorizontal: floating.inset,
        paddingBottom: floating.inset,
        alignItems: 'center',
        zIndex: 30,
      }}
    >
      <Animated.View
        style={{
          width: '100%',
          maxWidth: controlMaxWidth,
          maxHeight: screen.height * panelShare,
          borderRadius: corner,
          borderWidth: line.hairline,
          borderColor: colors.rule,
          backgroundColor: colors.paper,
          paddingTop: onFold ? 0 : space.space4,
          paddingHorizontal: space.space4,
          paddingBottom: Math.max(screen.bottom - floating.inset, space.space3),
          boxShadow: '0 -2px 24px rgba(0, 0, 0, 0.14)',
          transform: [{ translateY: pull.y }],
        }}
      >
        {onFold ? (
          <View
            {...pull.handlers}
            style={[
              {
                height: grabberRow,
                alignItems: 'center',
                paddingTop: space.space2,
              },
              { touchAction: 'none', cursor: 'grab' } as object,
            ]}
          >
            <View
              style={{
                width: 36,
                height: 5,
                borderRadius: 3,
                backgroundColor: colors.inkPlaceholder,
                opacity: 0.6,
              }}
            />
          </View>
        ) : null}
        {content}
      </Animated.View>
    </View>
  )
}

/** The second photo of a dish of several, and how many more there are, over its print. */
export function MorePhotos({ dish }: { readonly dish: Dish }) {
  const { colors } = useTheme()
  const [, second, ...rest] = photosOf(dish)
  if (!second) return null
  return (
    <View
      pointerEvents="none"
      style={{
        position: 'absolute',
        left: space.space1,
        bottom: space.space1,
        borderRadius: radius.radiusPhoto,
        borderWidth: line.noteRule,
        borderColor: colors.paper,
      }}
    >
      <Print photo={second.photo} size={prints.line} />
      {rest.length ? (
        <View
          style={{
            position: 'absolute',
            inset: 0,
            alignItems: 'center',
            justifyContent: 'center',
            backgroundColor: 'rgba(0, 0, 0, 0.45)',
          }}
        >
          <Text
            variant="caption"
            maxScale={1.2}
            style={{ color: '#FFFFFF', fontWeight: '600' }}
          >
            {`+${rest.length}`}
          </Text>
        </View>
      ) : null}
    </View>
  )
}
