import { copy } from '@honome/copy'
import {
  dishCardMotion,
  line,
  photo as photoRatio,
  screenMargin,
  space,
  textStyles,
  withAlpha,
} from '@honome/design'
import { finalizeMemo } from '@honome/domain'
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
import { PhotoThumbs } from '../../components/PhotoThumbs'
import { PhotoViewer } from '../../components/PhotoViewer'
import { PhotoFill } from '../../components/Print'
import { useSheetMotion } from '../../components/sheetMotion'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { ZoomMark } from '../../components/ZoomMark'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, type Span, useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import { dishPhotos, nameToKeep } from '../../mock/dishEdit'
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
import { WritingField } from './WritingField'

/** Between the photo and the name. */
const overName = 20

/** Between the name, its line, and the memo. */
export const underName = 8
export const overMemo = 9

/** Between the memo and the line over the 好み. */
const overFeeling = 14

/** Between the 好み and the end of the screen, over the home indicator. */
const footGap = 8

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

/**
 * How tall the parts of the card are at a text size, and from them how much of the screen is
 * left to the photo: a line of the name, two of the memo and the 好み always
 * show (recording.md "編集するカード").
 */
function useCardLayout(
  writing: boolean,
  tall: { readonly name: number; readonly memo: number },
  /** From the end of the photo to the name. */
  toName: number,
  aspectRatio = photoRatio.photoCapture,
  /** No photo gives way to the words: the memo is as tall before the keyboard comes as over it. */
  roomy = false,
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
    : book || roomy
      ? memoLinesWriting
      : memoLines
  const foot = stamps + Math.max(screen.bottom, footGap) + footGap
  const keyboard = writing ? keyboardHeight(screen) : 0
  const words =
    toName + name + underName + overMemo + memo * lines + overFeeling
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
    foot,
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
 * ✓ keeps what was changed; × closes it without, and asks first when something was
 * changed (作り手の指摘、2026-12-27). Longer words draw the paper up over the photo. On the iPhone
 * Duo opened like a book, the photo is the left page and the paper the right one. Without a photo
 * the same fields begin right under the buttons: nothing stands for the photo, and the name is only
 * in its field. On the book they take both pages, the words on the left and the 好み on the right.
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
  const unavailable = useSync().photos?.get(dish.id)
  const photos = dishPhotos(dish)
  const [shown, setShown] = useState(0)
  const photoShown = photos[shown] ?? dish.photo
  const { aspectRatio } = dish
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
  const plain = !photoShown
  const layout = useCardLayout(writing, tall, overName, aspectRatio, plain)
  const { screen, book, photoPage, foot, keyboard } = layout
  // The words on the left page and the 好み on the right one.
  const spread = plain && book
  const page: Span = spread
    ? { left: 0, width: layout.page.left + layout.page.width }
    : layout.page
  // Words drawn up under the buttons at the top would lie half behind them.
  const topRow = screen.top + navRowHeight
  // Without a photo only the row of the buttons is over the name.
  const photo = plain ? (screen.band ? screen.top : topRow) : layout.photo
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
    screen.band || covered || unavailable || plain || photo <= screen.top
      ? 'auto'
      : photoStatus,
    'auto',
  )
  const scroll = useRef(new Animated.Value(0)).current
  const paper = useRef<ScrollViewInstance>(null)
  const { up, travel, leave } = useSheetMotion(closeCard, dishCardMotion)
  useEffect(() => {
    if (start.scrolled) paper.current?.scrollToEnd({ animated: false })
  }, [start.scrolled])
  const changedOtherFields =
    (dish.name ?? '') !== (opened.name ?? '') ||
    dish.feeling !== opened.feeling ||
    dish.declined !== opened.declined
  const changed =
    changedOtherFields || (dish.memo ?? '') !== (opened.memo ?? '')
  const keep = () => {
    const memo = finalizeMemo(dish.memo ?? '', opened.memo ?? null)
    if (memo.kind === 'tooLong' || memo.kind === 'invalidText') {
      setMemoIssue(memo.kind)
      return
    }
    const saved =
      memo.kind === 'changed' ? (memo.value ?? undefined) : opened.memo
    if (dish.memo !== saved) writeDish(dish.id, { memo: saved })
    if (changed) sendWritten(dish.id)
    leave()
  }
  const drop = () => {
    dropWritten(dish.id, opened)
    leave()
  }
  // The small photos stand on the large one, as they do on the page of the meal.
  const thumbs =
    photos.length > 1 && !unavailable ? (
      <View
        style={{
          position: 'absolute',
          left: screenMargin,
          bottom: space.space4,
        }}
      >
        <PhotoThumbs
          photos={photos}
          shown={shown}
          onChoose={setShown}
          onMore={(index) => {
            setShown(index)
            setLarge(true)
          }}
        />
      </View>
    ) : null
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
  const topFrom = Math.max(0, photo - topRow)
  const close = <CloseMark onPress={cancel} />
  // Without a photo and a name nothing would tell which dish it is.
  const nameless = !dish.photo && !nameToKeep(dish.name)
  const done = <DoneMark onPress={keep} changed={changed} disabled={nameless} />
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
        {plain ? null : unavailable ? (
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
      {book && !plain && !unavailable ? (
        <View
          style={{
            position: 'absolute',
            left: photoPage.left,
            top: 0,
            width: photoPage.width,
            // What stands on it stays clear of the home indicator.
            height: photo - screen.bottom,
          }}
        >
          <Pressable onPress={() => setLarge(true)} style={{ flex: 1 }}>
            <ZoomMark />
          </Pressable>
          {thumbs}
        </View>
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
                {unavailable || plain ? (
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
                {writing ? null : thumbs}
              </View>
            )}
            <View
              style={{
                flexGrow: 1,
                alignItems: 'center',
                paddingHorizontal: spread ? 0 : margin,
                backgroundColor: book ? undefined : colors.paper,
              }}
            >
              {book ? null : <PaperGrain />}
              <View
                style={{
                  width: '100%',
                  maxWidth: spread ? undefined : controlMaxWidth,
                  flexDirection: spread ? 'row' : 'column',
                  flexGrow: 1,
                  paddingTop: overName,
                }}
              >
                <View
                  style={
                    spread
                      ? {
                          width: layout.page.left,
                          paddingHorizontal: margin,
                        }
                      : undefined
                  }
                >
                  <Words
                    dish={dish}
                    memoHeight={layout.memoHeight}
                    writing={start.writing}
                    onWriting={setWriting}
                    onHeight={(field, height) =>
                      setTall((now) => ({ ...now, [field]: height }))
                    }
                    toEnd={toWordsEnd}
                  />
                </View>
                <View
                  // A press on a word does not take the keyboard away.
                  {...({
                    onMouseDown: (e: Event) => e.preventDefault(),
                  } as object)}
                  style={{
                    height: foot,
                    ...(spread
                      ? { flex: 1, paddingHorizontal: margin }
                      : {
                          marginTop: overFeeling,
                          borderTopWidth: line.hairline,
                          borderTopColor: colors.rule,
                        }),
                  }}
                >
                  <FeelingStamps
                    feeling={dish.feeling}
                    declined={dish.declined}
                    onChoose={(answer) => writeDish(dish.id, answer)}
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
      {large && !plain && !unavailable ? (
        <PhotoViewer
          photo={photoShown}
          aspectRatio={aspectRatio}
          among={{ photos, shown, onChoose: setShown }}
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
      {memoIssue ? (
        <MemoCompletionAlert
          issue={memoIssue}
          text={dish.memo ?? ''}
          onClose={() => setMemoIssue(undefined)}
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
