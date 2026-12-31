import { copy } from '@honome/copy'
import {
  dishCardMotion,
  line,
  photo as photoRatio,
  radius,
  screenMargin,
  space,
  textStyles,
  withAlpha,
} from '@honome/design'
import { finalizeMemo } from '@honome/domain'
import type { SamplePhoto } from '@honome/fixtures'
import { useEffect, useRef, useState } from 'react'
import {
  Animated,
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  type TextInputInstance,
  View,
} from 'react-native'
import { usePull } from '../../components/BottomSheet'
import { controlMaxWidth } from '../../components/Buttons'
import { CloseMark, DoneMark } from '../../components/CardButtons'
import { FeelingStamps, stampsHeight } from '../../components/FeelingStamps'
import { MoreBelow, useMoreBelow } from '../../components/MoreBelow'
import {
  BandButtons,
  navRowHeight,
  TopButtons,
} from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoThumbs, thumbSize } from '../../components/PhotoThumbs'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { useSheetMotion } from '../../components/sheetMotion'
import { TextButton } from '../../components/TextButton'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type Span, useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  changeDishTime,
  dishLatestTime,
  dishPhotos,
  replacePhotos,
  timeMove,
} from '../../mock/dishEdit'
import {
  type Dish,
  dropWritten,
  type Records,
  removeDish,
  sendWritten,
  updateRecords,
  useRecords,
  type Written,
  writeDish,
} from '../../mock/records'
import { useSync } from '../../mock/sync'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { usePhotoStatus } from './photoStatus'
import { RetakeCamera } from './RetakeCamera'
import { TimeField } from './TimeField'
import { WritingField } from './WritingField'

/**
 * Around the row between the photo and the name: 撮り直す, with the small photos of a dish of two or
 * more before it, whose frames need more room than the words.
 */
const photoRow = {
  one: { over: 4, under: 0 },
  more: { over: 14, under: 14 },
} as const

/**
 * The row of 撮り直す once a photo was taken again, with the one it had: its small photo and the way
 * back to it. For a dish of two or more it is a row of its own, under the small photos.
 */
const backRow = { over: 8, under: 6, photo: 36 } as const

/** Between the name, its line, and the memo. */
export const underName = 8
export const overMemo = 9

/** Between the memo and the line over the 好み. */
const overFeeling = 14

/** Between the last field and the end of the screen, over the home indicator. */
const footGap = 8

/** Under the 好み at least this much is left, for the head of the time to be seen under it. */
const timeSeen = 34

/** Between the 好み and the line over the time, whose row begins at the end of the screen. */
const overTime = 14

/** Lines of the memo that always show, without the keyboard and over it. */
const memoLines = 2
const memoLinesWriting = 3
const memoLinesTight = 2

/** Lines over those that the photo still gives way to. */
const squeezeLines = 2.5

/** A screen lower than this shows fewer lines of the memo while the words are large. */
const lowScreen = 700

/** How long the paper takes to grow before it is sent up to its end. */
const footSettleMs = 60

/** Over how much of the way the top fills with the paper, and how it ends under the buttons. */
const topFill = 16
const topFade = 14

/**
 * How tall the parts of the card are at a text size, and from them how much of the screen is
 * left to the photo: a line of the name, two of the memo and the 好み always
 * show (recording.md "編集するカード").
 */
function useCardLayout(
  writing: boolean,
  tall: { readonly name: number; readonly memo: number },
  overName: number,
  aspectRatio = photoRatio.photoCapture,
) {
  const screen = useScreen()
  const { textSize } = useTheme()
  const book = bookPages(screen)
  const scale = (name: 'nameField' | 'body' | 'nameSmall') =>
    tokenScale(textStyles[name], textSize)
  const name = textStyles.nameField.lineHeight * scale('nameField')
  const memo = textStyles.body.lineHeight * scale('body')
  const stamps = stampsHeight(scale('nameSmall'))
  const tight = screen.height < lowScreen && scale('body') > 1.2
  const lines = writing
    ? tight
      ? memoLinesTight
      : memoLinesWriting
    : book
      ? memoLinesWriting
      : memoLines
  const foot = stamps + Math.max(screen.bottom, timeSeen) + footGap
  const keyboard = writing ? keyboardHeight(screen) : 0
  const words =
    overName + name + underName + overMemo + memo * lines + overFeeling
  const page: Span = book?.right ?? { left: 0, width: contentWidth(screen) }
  const photoPage: Span = book?.left ?? page
  const whole = photoPage.width / aspectRatio
  // Over the keyboard, the name and the memo; without it, the 好み too.
  const rest = screen.height - words - (writing ? keyboard : foot)
  const over =
    Math.max(0, tall.name - name) + Math.max(0, tall.memo - memo * lines)
  // A line or two more take their room from the photo, so that the 好み still shows; longer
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
    stamps,
    keyboard,
    memoHeight: memo * lines,
  }
}

export type MemoCompletionIssue = 'tooLong' | 'invalidText'

/** Keeps rejected text available for copying or further editing. */
export function MemoCompletionAlert({
  issue,
  text,
  onClose,
}: {
  readonly issue: MemoCompletionIssue
  readonly text: string
  readonly onClose: () => void
}) {
  return (
    <OsAlert
      title={issue === 'tooLong' ? copy.dish.textTooLong : copy.dish.failed}
      actions={[
        {
          label: copy.dish.copyAll,
          onPress: () => {
            navigator.clipboard?.writeText(text).catch(() => undefined)
            onClose()
          },
        },
        { label: copy.dish.discardNo, preferred: true, onPress: onClose },
      ]}
    />
  )
}

/** Takes the card away. */
function closeCard(): void {
  updateRecords({ editing: null, cardStart: undefined, cardTrouble: null })
}

/** The photos with one of them taken again. */
function withPhoto(
  photos: readonly [SamplePhoto, ...SamplePhoto[]],
  index: number,
  shot: SamplePhoto,
): readonly [SamplePhoto, ...SamplePhoto[]] {
  const [first, ...more] = photos
  return index === 0
    ? [shot, ...more]
    : [first, ...more.map((photo, i) => (i === index - 1 ? shot : photo))]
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
export function writeAtEnd(field: TextInputInstance | null): void {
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
  /** Shows the end of the memo, where its next line is written, given how far down it is. */
  readonly toEnd: (end: number) => void
  /** Told how tall each field is with what is written in it. */
  readonly onHeight: (field: 'name' | 'memo', height: number) => void
}) {
  const { colors } = useTheme()
  const name = useRef<TextInputInstance>(null)
  const memo = useRef<TextInputInstance>(null)
  const left = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const end = useRef(0)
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
      toEnd(end.current)
  }
  // Follows what is written.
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
    <View
      onLayout={({ nativeEvent: { layout } }) => {
        end.current = layout.y + layout.height
        // A new line makes the fields taller only after it was written.
        followEnd()
      }}
    >
      <View
        style={{
          paddingBottom: underName,
          borderBottomWidth: line.hairline,
          borderBottomColor: colors.inkPlaceholder,
        }}
      >
        <WritingField
          ref={name}
          variant="nameField"
          value={dish.name ?? ''}
          placeholder={copy.dish.nameAdd}
          placeholderColor="inkPlaceholder"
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
    </View>
  )
}

/**
 * The card of one dish (編集する): its photo over the width of the screen and, under it, the
 * paper with its name over a line, the memo, and its 好み, all scrolling as one.
 * Under the 好み, below the end of the screen, is its time. ✓ keeps what was changed, its photos and
 * its time too; × closes it without, and asks first when something was changed (作り手の指摘、
 * 2026-12-27). Longer words draw the paper up over the photo. On the iPhone Duo opened like a book, the photo is the
 * left page and the paper the right one.
 */
export function DishCard({
  dish,
  start = {},
}: {
  readonly dish: Dish
  /** What it opens with (the patterns). */
  readonly start?: Records['cardStart']
}) {
  const { colors, reduceMotion } = useTheme()
  const records = useRecords()
  const waiting = useSync().photos?.get(dish.id)
  const before = dishPhotos(dish)
  const [photos, setPhotos] = useState(start.photos ?? before)
  const [shown, setShown] = useState(start.shown ?? 0)
  const photoShown = photos[shown] ?? photos[0]
  const retaken = photoShown.key !== before[shown]?.key
  const replaced = photos.some(({ key }, index) => key !== before[index]?.key)
  const unavailable = retaken ? undefined : waiting
  const aspectRatio = retaken ? undefined : dish.aspectRatio
  const [time, setTime] = useState(start.time ?? dish.time)
  const [wheel, setWheel] = useState(start.wheel ?? false)
  const [retaking, setRetaking] = useState(false)
  // After the card itself, whose look of the clock it takes over.
  useEffect(() => {
    if (start.retaking) setRetaking(true)
  }, [start.retaking])
  const [replacing, setReplacing] = useState(start.replacing ?? false)
  const move = timeMove(records, dish.id, time)
  const [writing, setWriting] = useState(start.writing !== undefined)
  const [opened] = useState<Written>(
    start.before ?? {
      name: dish.name,
      memo: dish.memo,
      feeling: dish.feeling,
      declined: dish.declined,
    },
  )
  const [asking, setAsking] = useState(start.discarding ?? false)
  const [memoIssue, setMemoIssue] = useState<MemoCompletionIssue>()
  const [large, setLarge] = useState(false)
  const below = useMoreBelow()
  const [tall, setTall] = useState({ name: 0, memo: 0 })
  // The photo taken again that is shown, or else the first of those that were: the row stays while
  // the small photos are pressed, and so they do not move under the finger.
  const again = retaken
    ? shown
    : photos.findIndex(({ key }, index) => key !== before[index]?.key)
  const photoBefore = again < 0 ? undefined : before[again]
  const thumbs = photos.length > 1
  const row = thumbs ? photoRow.more : photoRow.one
  const rowHeight =
    thumbs || !photoBefore ? row.over + thumbSize + row.under : 0
  const backHeight = photoBefore
    ? (thumbs ? 0 : backRow.over) + thumbSize + backRow.under
    : 0
  const layout = useCardLayout(
    writing,
    tall,
    rowHeight + backHeight,
    aspectRatio,
  )
  const { screen, book, page, photoPage, photo, stamps, keyboard } = layout
  // On the side band the clock stands on the paper, and so it does once the paper is drawn up
  // over the photo's top.
  const [covered, setCovered] = useState(false)
  const photoStatus = usePhotoStatus(
    unavailable ? undefined : photoShown,
    photoPage.width,
    photo,
    screen.top,
    aspectRatio,
  )
  useStatusBarStyle(
    screen.band || covered || unavailable || photo <= screen.top
      ? 'auto'
      : photoStatus,
    'auto',
  )
  const scroll = useRef(new Animated.Value(0)).current
  const paper = useRef<ScrollViewInstance>(null)
  const {
    up,
    travel,
    leave: goDown,
  } = useSheetMotion(closeCard, dishCardMotion)
  useEffect(() => {
    if (start.scrolled) paper.current?.scrollToEnd({ animated: false })
  }, [start.scrolled])
  // What opens at the foot of the paper is brought into view: the wheels, then the two meals.
  const settled = useRef(false)
  const moves = move.kind !== 'same'
  useEffect(() => {
    if (!wheel && !moves) return
    const animated = settled.current && !reduceMotion
    const timer = setTimeout(
      () => paper.current?.scrollToEnd({ animated }),
      footSettleMs,
    )
    return () => clearTimeout(timer)
  }, [wheel, moves, reduceMotion])
  useEffect(() => {
    settled.current = true
  }, [])
  const changedOtherFields =
    (dish.name ?? '') !== (opened.name ?? '') ||
    dish.feeling !== opened.feeling ||
    dish.declined !== opened.declined
  const changed =
    changedOtherFields ||
    (dish.memo ?? '') !== (opened.memo ?? '') ||
    replaced ||
    time !== dish.time
  const leave = () => goDown()
  /** Keeps it all, once giving up a photo that is nowhere else was agreed to. */
  const keep = (agreed: boolean) => {
    const memo = finalizeMemo(dish.memo ?? '', opened.memo ?? null)
    if (memo.kind === 'tooLong' || memo.kind === 'invalidText') {
      setMemoIssue(memo.kind)
      return
    }
    const saved =
      memo.kind === 'changed' ? (memo.value ?? undefined) : opened.memo
    if (replaced && !dish.inRoll && !agreed) {
      setReplacing(true)
      return
    }
    if (dish.memo !== saved) writeDish(dish.id, { memo: saved })
    if (replaced) replacePhotos(dish.id, photos)
    if (changed) sendWritten(dish.id)
    if (time === dish.time) {
      leave()
      return
    }
    // Only once the card is down: the dish can leave the meal the card stands over.
    goDown(() => {
      closeCard()
      changeDishTime(dish.id, time)
    })
  }
  const drop = () => {
    dropWritten(dish.id, opened)
    leave()
  }
  const cancel = () => {
    if (changed) setAsking(true)
    else leave()
  }
  // Pulled down, the keyboard goes first, and then the card, as with ×.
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
  // The end of the words stays over the keyboard; the 好み goes under it.
  const toWordsEnd = (end: number) => {
    const top = book ? screen.top : photo
    const over = top + end + overFeeling - (screen.height - keyboard)
    paper.current?.scrollTo({ y: Math.max(0, over), animated: false })
  }
  // Words drawn up under the buttons at the top would lie half behind them.
  const topRow = screen.top + navRowHeight
  const topFrom = Math.max(0, photo - topRow)
  const close = <CloseMark onPress={cancel} />
  const retake = (
    <TextButton
      label={copy.preview.retake}
      icon="camera"
      onPress={() => setRetaking(true)}
    />
  )
  const done = <DoneMark onPress={() => keep(false)} changed={changed} />
  const margin = book ? 24 : screenMargin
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
        outlineWidth: 0,
        opacity: travel ? 1 : up,
        transform: [{ translateY: pull.y }, ...(travel ? [travel] : [])],
      }}
    >
      <PaperGrain />
      <Animated.View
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
        {unavailable ? (
          <WaitingPhoto
            reason={unavailable}
            short={Math.min(photoPage.width, photo)}
            large={!writing}
            style={{ width: photoPage.width, height: photo }}
          />
        ) : (
          <PhotoFill
            photo={photoShown}
            aspectRatio={aspectRatio}
            style={{ width: photoPage.width, height: photo }}
          />
        )}
      </Animated.View>
      {book && !unavailable ? (
        <Pressable
          onPress={() => setLarge(true)}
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
        <View style={{ flex: 1 }}>
          <ScrollView
            ref={paper}
            {...below.watch}
            style={{ flex: 1 }}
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
                {unavailable ? (
                  <View style={{ height: photo }} />
                ) : (
                  <Pressable
                    // While writing, the photo is too thin for a second button.
                    onPress={() => {
                      // Let go after a pull is not a press.
                      if (!writing && Date.now() - pulledAt.current > 300)
                        setLarge(true)
                    }}
                    style={{ height: photo }}
                  >
                    {writing ? null : <ZoomMark />}
                  </Pressable>
                )}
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
                {rowHeight > 0 ? (
                  <View
                    style={{
                      height: rowHeight,
                      paddingTop: row.over,
                      paddingBottom: row.under,
                      flexDirection: 'row',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                    }}
                  >
                    <View>
                      {thumbs && !waiting ? (
                        <PhotoThumbs
                          photos={photos}
                          shown={shown}
                          onChoose={setShown}
                          onMore={(index) => {
                            setShown(index)
                            setLarge(true)
                          }}
                        />
                      ) : null}
                    </View>
                    {retake}
                  </View>
                ) : null}
                {photoBefore ? (
                  <View
                    style={{
                      height: backHeight,
                      paddingTop: thumbs ? 0 : backRow.over,
                      paddingBottom: backRow.under,
                      flexDirection: 'row',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                    }}
                  >
                    <View
                      style={{
                        flexDirection: 'row',
                        alignItems: 'center',
                        gap: space.space2,
                      }}
                    >
                      {waiting ? null : (
                        <PhotoFill
                          photo={photoBefore}
                          cut="print"
                          style={{
                            width: backRow.photo,
                            height: backRow.photo,
                            borderRadius: radius.radiusPhoto,
                          }}
                        />
                      )}
                      <TextButton
                        label={copy.dish.photoBack}
                        onPress={() => {
                          setPhotos(withPhoto(photos, again, photoBefore))
                          setShown(again)
                        }}
                      />
                    </View>
                    {thumbs ? null : retake}
                  </View>
                ) : null}
                <Words
                  dish={dish}
                  memoHeight={layout.memoHeight}
                  writing={start.writing}
                  onWriting={(now) => {
                    setWriting(now)
                    // The keyboard and the wheels take the same place.
                    if (now) setWheel(false)
                  }}
                  onHeight={(field, height) =>
                    setTall((now) => ({ ...now, [field]: height }))
                  }
                  toEnd={toWordsEnd}
                />
                <View
                  // A press on a word does not take the keyboard away.
                  {...({
                    onMouseDown: (e: Event) => e.preventDefault(),
                  } as object)}
                  style={{
                    height: stamps,
                    marginTop: overFeeling,
                    borderTopWidth: line.hairline,
                    borderTopColor: colors.rule,
                  }}
                >
                  <FeelingStamps
                    feeling={dish.feeling}
                    declined={dish.declined}
                    onChoose={(answer) => writeDish(dish.id, answer)}
                  />
                </View>
                <View
                  style={{
                    paddingTop: overTime,
                    paddingBottom: Math.max(screen.bottom, footGap) + footGap,
                  }}
                >
                  <TimeField
                    dishId={dish.id}
                    photo={photos[0]}
                    before={dish.time}
                    time={time}
                    latest={dishLatestTime(records, dish.id)}
                    move={move}
                    open={wheel}
                    onOpen={setWheel}
                    onChange={setTime}
                  />
                </View>
              </View>
            </View>
          </ScrollView>
          {below.more ? <MoreBelow /> : null}
        </View>
      </View>
      {screen.band ? null : (
        <Animated.View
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
        <BandButtons>
          {close}
          {done}
        </BandButtons>
      ) : (
        <TopButtons left={close} right={done} />
      )}
      {writing ? <KeyboardStandIn across /> : null}
      {large && !unavailable ? (
        <PhotoViewer
          photo={photoShown}
          aspectRatio={aspectRatio}
          among={{ photos, shown, onChoose: setShown }}
          onClose={() => setLarge(false)}
        />
      ) : null}
      {retaking ? (
        <RetakeCamera
          onShot={(shot) => setPhotos(withPhoto(photos, shown, shot))}
          onClose={() => setRetaking(false)}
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
      {memoIssue ? (
        <MemoCompletionAlert
          issue={memoIssue}
          text={dish.memo ?? ''}
          onClose={() => setMemoIssue(undefined)}
        />
      ) : null}
      {replacing ? (
        <OsAlert
          title={copy.dish.replaceAsk}
          message={copy.dish.replaceNote}
          actions={[
            { label: copy.dish.replaceNo, onPress: () => setReplacing(false) },
            {
              label: copy.dish.replaceYes,
              destructive: true,
              onPress: () => {
                setReplacing(false)
                keep(true)
              },
            },
          ]}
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
              onPress: drop,
            },
          ]}
        />
      ) : null}
    </Animated.View>
  )
}
