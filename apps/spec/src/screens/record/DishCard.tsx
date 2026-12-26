import { copy } from '@honome/copy'
import {
  line,
  photo as photoRatio,
  quietMotion,
  screenMargin,
  textStyles,
  withAlpha,
} from '@honome/design'
import { useEffect, useRef, useState } from 'react'
import {
  Animated,
  Easing,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  type TextInputInstance,
  View,
} from 'react-native'
import { useFocusOnOpen } from '../../components/Behind'
import { usePull } from '../../components/BottomSheet'
import { controlMaxWidth } from '../../components/Buttons'
import {
  FeelingStamps,
  feelingHead,
  stampHeight,
} from '../../components/FeelingStamps'
import { Icon } from '../../components/Icon'
import { MoreBelow, useMoreBelow } from '../../components/MoreBelow'
import {
  BandButtons,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { RoundButton } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { ZoomMark } from '../../components/ZoomMark'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type Span, useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  type CardOpened,
  type Dish,
  dropWritten,
  type Meal,
  type Records,
  removeDish,
  samePlace,
  sendWritten,
  updateRecords,
  useRecords,
  writeDish,
} from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'
import { mealDay, mealPlaceName } from './placeWords'
import { WritingField } from './WritingField'

/** The line of when the photo was taken. */
const whenRow = 44

/** Between the name, its line, and the memo. */
const underName = 8
const overMemo = 9

/** Between the memo and the line of the place. */
const overPlace = 14

/** Between the 好み and the end of the screen, over the home indicator. */
const footGap = 8

/** Between the 好み and the keyboard: its candidates are pressed right under it. */
const keyboardGap = 16

/** Lines of the memo that always show, without the keyboard and over it. */
const memoLines = 2
const memoLinesWriting = 3
const memoLinesTight = 2

/** Lines over those that the photo still gives way to. */
const squeezeLines = 2.5

/** A screen lower than this shows fewer lines of the memo while the words are large. */
const lowScreen = 700

/** Over how much of the way the top fills with the paper, and how it ends under the buttons. */
const topFill = 16
const topFade = 14

/** Photos light at their top, where the clock then stands in black. */
const lightPhotos: ReadonlySet<string> = new Set(['toast'])

/**
 * How tall the parts of the card are at a text size, and from them how much of the screen is
 * left to the photo: when it was taken, a line of the name, two of the memo, the place and the
 * 好み always show (recording.md "編集するカード").
 */
function useCardLayout(
  writing: boolean,
  tall: { readonly name: number; readonly memo: number },
) {
  const screen = useScreen()
  const { textSize } = useTheme()
  const book = bookPages(screen)
  const scale = (name: 'title' | 'body' | 'nameSmall' | 'name') =>
    tokenScale(textStyles[name], textSize)
  const name = textStyles.title.lineHeight * scale('title')
  const memo = textStyles.body.lineHeight * scale('body')
  const place = Math.round(36 + 14 * scale('name'))
  const stamps = feelingHead + stampHeight(scale('nameSmall'))
  const tight = screen.height < lowScreen && scale('body') > 1.2
  const lines = writing
    ? tight
      ? memoLinesTight
      : memoLinesWriting
    : book
      ? memoLinesWriting
      : memoLines
  const foot = writing
    ? stamps + keyboardGap
    : stamps + Math.max(screen.bottom, footGap) + footGap
  const keyboard = writing ? keyboardHeight(screen) : 0
  const words =
    whenRow +
    name +
    underName +
    overMemo +
    memo * lines +
    (writing ? footGap : overPlace + place)
  const page: Span = book?.right ?? { left: 0, width: contentWidth(screen) }
  const photoPage: Span = book?.left ?? page
  const whole = photoPage.width / photoRatio.photoCapture
  const rest = screen.height - keyboard - foot - words
  const over =
    Math.max(0, tall.name - name) + Math.max(0, tall.memo - memo * lines)
  // A line or two more take their room from the photo, so that the place still shows; longer
  // words are drawn up over it.
  const spare = !writing && over <= memo * squeezeLines ? over : 0
  // One photo does not lie across the fold (layouts.md "机の形").
  const fold =
    screen.fold?.axis === 'horizontal' ? screen.fold.start : screen.height
  return {
    screen,
    book: book !== undefined,
    page,
    photoPage,
    /** Height of what is seen of the photo. */
    photo: Math.round(
      Math.max(0, book ? screen.height : Math.min(whole, rest - spare, fold)),
    ),
    foot,
    keyboard,
    memoHeight: memo * lines,
    place,
  }
}

/**
 * キャンセル or 完了, in glass tinted with the paper, so that the word reads the same over any
 * photo.
 */
function CardButton({
  label,
  strong = false,
  onPress,
}: {
  readonly label: string
  /** The one that keeps what was written. */
  readonly strong?: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="button"
      style={({ pressed }) => [
        {
          minHeight: 44,
          paddingHorizontal: 18,
          borderRadius: 22,
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: withAlpha(colors.paper, 0.93),
          boxShadow:
            'inset 0 0 0 0.75px rgba(255, 255, 255, 0.4), 0 3px 14px rgba(0, 0, 0, 0.22)',
          opacity: pressed ? 0.6 : 1,
        },
        { backdropFilter: 'blur(14px)' } as object,
      ]}
    >
      <Text
        variant="body"
        maxScale={1.25}
        numberOfLines={1}
        style={{ fontWeight: strong ? '600' : '400' }}
      >
        {label}
      </Text>
    </Pressable>
  )
}

/** The place of the whole meal, pressed to change it while the meal is いまの食事. */
function PlaceLine({
  meal,
  height,
}: {
  readonly meal: Meal
  readonly height: number
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <Pressable
      onPress={() => updateRecords({ open: 'mealPlace' })}
      disabled={!meal.now}
      accessibilityRole={meal.now ? 'button' : 'text'}
      accessibilityLabel={`${copy.dish.place}、${mealPlaceName(meal)}`}
      accessibilityHint={meal.now ? copy.place.change : undefined}
      style={({ pressed }) => ({
        height,
        marginTop: overPlace,
        flexDirection: 'row',
        alignItems: 'center',
        gap: s('space3'),
        borderTopWidth: line.hairline,
        borderTopColor: colors.rule,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <Text variant="footnote" color="inkSecondary">
        {copy.dish.place}
      </Text>
      <Text
        variant="name"
        color={meal.place.type === 'none' ? 'inkSecondary' : 'ink'}
        align="right"
        numberOfLines={1}
        style={{ flex: 1, minWidth: 0 }}
      >
        {mealPlaceName(meal)}
      </Text>
      {meal.now ? <Icon name="forward" size={14} color="inkSecondary" /> : null}
    </Pressable>
  )
}

/** What stands in the way of what was written, over the card. */
function CardAlert({
  dish,
  onClose,
  onDrop,
}: {
  readonly dish: Dish
  /** Closes the card of a dish that is gone. */
  readonly onClose: () => void
  /** Closes it without what was written. */
  readonly onDrop: () => void
}) {
  const { cardTrouble } = useRecords()
  const written = [dish.name, dish.memo].filter(Boolean).join('\n')
  const copyWords = () => {
    navigator.clipboard?.writeText(written).catch(() => undefined)
  }
  if (cardTrouble === 'failed')
    return (
      <OsAlert
        title={copy.dish.failed}
        message={written ? copy.dish.failedNote : copy.dish.failedNoteFeeling}
        actions={[
          {
            label: copy.dish.failedAgain,
            preferred: true,
            onPress: () => updateRecords({ cardTrouble: null }),
          },
          ...(written
            ? [
                {
                  label: copy.dish.failedCopy,
                  onPress: () => {
                    copyWords()
                    onDrop()
                  },
                },
              ]
            : []),
          {
            label: copy.dish.failedClose,
            destructive: true,
            onPress: onDrop,
          },
        ]}
      />
    )
  if (cardTrouble !== 'gone') return null
  return (
    <OsAlert
      title={copy.dish.gone}
      message={written ? copy.dish.goneNote : copy.dish.goneNoteFeeling}
      actions={[
        { label: copy.dish.goneClose, onPress: onClose },
        ...(written
          ? [
              {
                label: copy.dish.goneCopy,
                preferred: true,
                onPress: () => {
                  copyWords()
                  onClose()
                },
              },
            ]
          : []),
      ]}
    />
  )
}

/**
 * Goes on writing in a field, after what is in it already.
 * @param field - The field.
 */
function writeAtEnd(field: TextInputInstance | null): void {
  field?.focus()
  const area = field as unknown as HTMLTextAreaElement | null
  area?.setSelectionRange(area.value.length, area.value.length)
}

/** The name and the memo, a line between them: a return in the name goes on to the memo. */
function Words({
  dish,
  memoHeight,
  writing,
  onWriting,
  toEnd,
  onHeight,
}: {
  readonly dish: Dish
  readonly memoHeight: number
  /** The field to write in as it opens. */
  readonly writing?: 'name' | 'memo'
  /** Whether either field is being written in. */
  readonly onWriting: (writing: boolean) => void
  /** Shows the end of the memo, where its next line is written. */
  readonly toEnd: () => void
  /** Told how tall each field is with what is written in it. */
  readonly onHeight: (field: 'name' | 'memo', height: number) => void
}) {
  const { colors } = useTheme()
  const name = useRef<TextInputInstance>(null)
  const memo = useRef<TextInputInstance>(null)
  const left = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  useEffect(() => {
    if (writing) writeAtEnd(writing === 'name' ? name.current : memo.current)
    return () => clearTimeout(left.current)
  }, [writing])
  const followEnd = () => {
    const area = memo.current as unknown as HTMLTextAreaElement | null
    if (
      area &&
      document.activeElement === area &&
      area.selectionEnd === area.value.length
    )
      toEnd()
  }
  // biome-ignore lint/correctness/useExhaustiveDependencies: it follows what is written.
  useEffect(followEnd, [dish.memo])
  const focus = {
    onFocus: () => {
      clearTimeout(left.current)
      onWriting(true)
    },
    // Going from one field to the other does not put the keyboard away.
    onBlur: () => {
      left.current = setTimeout(() => onWriting(false), 60)
    },
  }
  return (
    <>
      <View
        style={{
          paddingBottom: underName,
          borderBottomWidth: line.hairline,
          borderBottomColor: colors.inkPlaceholder,
        }}
      >
        <WritingField
          ref={name}
          variant="title"
          value={dish.name ?? ''}
          placeholder={copy.dish.nameAdd}
          accessibilityLabel={copy.dish.name}
          onHeight={(height) => onHeight('name', height)}
          onChangeText={(text) => {
            const [first = '', ...rest] = text.split('\n')
            const after = [...rest, dish.memo ?? ''].filter(Boolean).join('\n')
            writeDish(dish.id, {
              name: first || undefined,
              memo: after || undefined,
            })
            if (rest.length > 0) writeAtEnd(memo.current)
          }}
          {...focus}
        />
      </View>
      <View style={{ flexGrow: 1, paddingTop: overMemo }}>
        <WritingField
          ref={memo}
          variant="body"
          value={dish.memo ?? ''}
          placeholder={copy.dish.memoAdd}
          accessibilityLabel={copy.dish.memo}
          minHeight={memoHeight}
          onHeight={(height) => onHeight('memo', height)}
          onChangeText={(text) =>
            writeDish(dish.id, { memo: text || undefined })
          }
          onKeyPress={(event) => {
            if (event.nativeEvent.key === 'Backspace' && !dish.memo)
              writeAtEnd(name.current)
          }}
          {...focus}
          onFocus={() => {
            focus.onFocus()
            // Once the keyboard is up and the photo is thinner.
            setTimeout(followEnd, 80)
          }}
        />
      </View>
    </>
  )
}

/**
 * The card of one dish (編集する): its photo over the width of the screen and, under it, the
 * paper with its name over a line, the memo, the meal's place, and its 好み always at the foot.
 * 完了 keeps what was written; キャンセル closes it without, and asks first when something was
 * changed (作り手の指摘、2026-12-27). Longer
 * words draw the paper up over the photo. On the iPhone Duo opened like a book, the photo is the
 * left page and the paper the right one.
 */
export function DishCard({
  dish,
  meal,
  start = {},
}: {
  readonly dish: Dish
  readonly meal: Meal
  /** What it opens with (the patterns). */
  readonly start?: Records['cardStart']
}) {
  const { colors, reduceMotion } = useTheme()
  const [writing, setWriting] = useState(start.writing !== undefined)
  const { shops, recentShops } = useRecords()
  const [opened] = useState<CardOpened>({
    written: start.before ?? {
      name: dish.name,
      memo: dish.memo,
      feeling: dish.feeling,
    },
    place: meal.place,
    shops,
    recentShops,
  })
  const [asking, setAsking] = useState(start.discarding ?? false)
  const [large, setLarge] = useState(false)
  const below = useMoreBelow()
  const [tall, setTall] = useState({ name: 0, memo: 0 })
  const card = useFocusOnOpen()
  const layout = useCardLayout(writing, tall)
  const { screen, book, page, photoPage, photo, foot, keyboard } = layout
  // On the side band the clock stands on the paper, and so it does once the paper is drawn up
  // over the photo's top.
  const [covered, setCovered] = useState(false)
  useStatusBarStyle(
    screen.band || covered
      ? 'auto'
      : lightPhotos.has(dish.photo.key)
        ? 'darkContent'
        : 'lightContent',
    'auto',
  )
  const scroll = useRef(new Animated.Value(0)).current
  const paper = useRef<ScrollViewInstance>(null)
  const rise = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current
  useEffect(() => {
    Animated.timing(rise, {
      toValue: 1,
      duration: reduceMotion ? 0 : quietMotion.enterMs,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: false,
    }).start()
    if (start.scrolled) paper.current?.scrollToEnd({ animated: false })
  }, [rise, reduceMotion, start.scrolled])
  const changed =
    (dish.name ?? '') !== (opened.written.name ?? '') ||
    (dish.memo ?? '') !== (opened.written.memo ?? '') ||
    dish.feeling !== opened.written.feeling ||
    !samePlace(meal.place, opened.place)
  const leave = () =>
    updateRecords({ editing: null, cardStart: undefined, cardTrouble: null })
  const keep = () => {
    if (changed) sendWritten(dish.id)
    leave()
  }
  const drop = () => {
    dropWritten(dish.id, opened)
    leave()
  }
  const cancel = () => {
    if (changed) setAsking(true)
    else leave()
  }
  // Pulled down, the keyboard goes first, and then the card, as with キャンセル.
  const pulledAt = useRef(0)
  const pull = usePull(() => {
    pulledAt.current = Date.now()
    if (writing || changed) pull.y.setValue(0)
    if (!writing) {
      cancel()
      return
    }
    const field = document.activeElement
    if (field instanceof HTMLElement) field.blur()
  })
  // Words drawn up under the buttons at the top would lie half behind キャンセル.
  const topRow = screen.top + navRowHeight
  const topFrom = Math.max(0, photo - topRow)
  const taken = `${mealDay(meal)} ${dish.time}${copy.meal.takenAt}`
  const done = <CardButton label={copy.dish.done} strong onPress={keep} />
  const margin = book ? 24 : screenMargin
  return (
    <Animated.View
      ref={card}
      role="dialog"
      aria-modal
      aria-label={copy.dish.edit}
      tabIndex={-1}
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: screen.width,
        height: screen.height,
        zIndex: 40,
        overflow: 'hidden',
        backgroundColor: colors.paper,
        outlineWidth: 0,
        opacity: rise,
        transform: [
          { translateY: pull.y },
          {
            translateY: rise.interpolate({
              inputRange: [0, 1],
              outputRange: [60, 0],
            }),
          },
        ],
      }}
    >
      <PaperGrain />
      <Animated.View
        aria-hidden
        style={{
          position: 'absolute',
          left: photoPage.left,
          top: 0,
          // The part of the photo left over the paper stays its middle.
          transform: [
            {
              translateY: book
                ? 0
                : Animated.multiply(scroll, reduceMotion ? -1 : -0.5),
            },
          ],
        }}
      >
        <PhotoFill
          photo={dish.photo}
          style={{ width: photoPage.width, height: photo }}
        />
      </Animated.View>
      {book ? (
        <Pressable
          onPress={() => setLarge(true)}
          accessibilityRole="imagebutton"
          accessibilityLabel={`${copy.meal.photo}、${taken}`}
          accessibilityHint={copy.meal.showHint}
          style={{
            position: 'absolute',
            left: photoPage.left,
            top: 0,
            width: photoPage.width,
            // Its icon stays clear of the home indicator.
            height: photo - screen.bottom,
          }}
        >
          <ZoomMark />
        </Pressable>
      ) : null}
      <View
        style={{
          position: 'absolute',
          left: page.left,
          width: page.width,
          top: 0,
          bottom: keyboard,
        }}
      >
        {/* Beside the photo, the 好み comes right under the words; under it, at the foot. */}
        <View style={{ flexGrow: book ? 0 : 1, flexShrink: 1 }}>
          <ScrollView
            ref={paper}
            {...below.watch}
            style={{ flexGrow: book ? 0 : 1, flexShrink: 1 }}
            contentContainerStyle={{ flexGrow: 1 }}
            scrollEventThrottle={16}
            onScroll={(event) => {
              below.watch.onScroll(event)
              const { y } = event.nativeEvent.contentOffset
              scroll.setValue(Math.max(0, y))
              setCovered(y > topFrom + topFill / 2)
            }}
            keyboardShouldPersistTaps="handled"
            showsVerticalScrollIndicator={false}
          >
            {book ? (
              <View style={{ height: screen.top }} />
            ) : (
              <View {...pull.handlers}>
                <Pressable
                  // While writing, the photo is too thin for a second button: a press puts the
                  // keyboard away and brings the photo back.
                  onPress={() => {
                    // Let go after a pull is not a press.
                    if (!writing && Date.now() - pulledAt.current > 300)
                      setLarge(true)
                  }}
                  accessibilityRole="imagebutton"
                  accessibilityLabel={`${copy.meal.photo}、${taken}`}
                  accessibilityHint={writing ? undefined : copy.meal.showHint}
                  style={{ height: photo }}
                >
                  {writing ? null : <ZoomMark />}
                </Pressable>
              </View>
            )}
            <View
              style={{
                flexGrow: 1,
                alignItems: 'center',
                paddingHorizontal: margin,
                backgroundColor: book ? undefined : colors.paper,
              }}
            >
              {book ? null : <PaperGrain />}
              <View
                style={{
                  width: '100%',
                  maxWidth: controlMaxWidth,
                  flexGrow: 1,
                }}
              >
                <View style={{ height: whenRow, justifyContent: 'center' }}>
                  <Text variant="footnote" color="inkSecondary">
                    {taken}
                  </Text>
                </View>
                <Words
                  dish={dish}
                  memoHeight={layout.memoHeight}
                  writing={start.writing}
                  onWriting={setWriting}
                  onHeight={(field, height) =>
                    setTall((now) => ({ ...now, [field]: height }))
                  }
                  toEnd={() => paper.current?.scrollToEnd({ animated: false })}
                />
                {writing ? (
                  <View style={{ height: footGap }} />
                ) : (
                  <PlaceLine meal={meal} height={layout.place} />
                )}
              </View>
            </View>
          </ScrollView>
          {below.more ? <MoreBelow /> : null}
        </View>
        <View
          // A press on a word does not take the keyboard away.
          {...({ onMouseDown: (e: Event) => e.preventDefault() } as object)}
          style={{
            height: foot,
            alignItems: 'center',
            paddingHorizontal: margin,
            backgroundColor: book ? undefined : colors.paper,
          }}
        >
          {book ? null : <PaperGrain />}
          <View
            style={{
              width: '100%',
              maxWidth: controlMaxWidth,
              borderTopWidth: line.hairline,
              borderTopColor: colors.rule,
            }}
          >
            <FeelingStamps
              feeling={dish.feeling}
              question={
                dish.feeling ? undefined : { ask: copy.dish.feelingAsk }
              }
              onChoose={(feeling) => {
                writeDish(dish.id, { feeling })
              }}
            />
          </View>
        </View>
      </View>
      {screen.band ? null : (
        <Animated.View
          aria-hidden
          pointerEvents="none"
          style={[
            {
              position: 'absolute',
              left: page.left,
              top: 0,
              width: page.width,
              height: topRow + topFade,
              opacity: scroll.interpolate({
                inputRange: [topFrom, topFrom + topFill],
                outputRange: [0, 1],
                extrapolate: 'clamp',
              }),
            },
            {
              backgroundImage: `linear-gradient(to bottom, ${colors.paper} ${topRow}px, ${withAlpha(colors.paper, 0)})`,
            } as object,
          ]}
        />
      )}
      {screen.band ? (
        // The band is too narrow for the word: × says it there, as the OS draws it.
        <BandButtons>
          <RoundButton icon="close" label={copy.dish.cancel} onPress={cancel} />
          {done}
        </BandButtons>
      ) : (
        <TopButtons
          left={<CardButton label={copy.dish.cancel} onPress={cancel} />}
          right={done}
        />
      )}
      {writing ? <KeyboardStandIn across /> : null}
      {large ? (
        <PhotoViewer
          photo={dish.photo}
          label={`${copy.meal.photo}、${taken}`}
          closeLabel={copy.nav.close}
          onClose={() => setLarge(false)}
        />
      ) : null}
      <CardAlert
        dish={dish}
        onClose={() => {
          leave()
          removeDish(dish.id)
          // It was not taken away here: nothing to tell.
          updateRecords({ said: null })
        }}
        onDrop={drop}
      />
      {asking ? (
        <OsAlert
          title={copy.dish.discardAsk}
          message={copy.dish.discardNote}
          actions={[
            { label: copy.dish.discardNo, onPress: () => setAsking(false) },
            {
              label: copy.dish.discardYes,
              destructive: true,
              onPress: drop,
            },
          ]}
        />
      ) : null}
    </Animated.View>
  )
}
