import { copy } from '@honome/copy'
import {
  daysLayout,
  dishCardMotion,
  line,
  screenMargin,
  space,
  textStyles,
  withAlpha,
} from '@honome/design'
import { finalizeMemo } from '@honome/domain'
import { useLayoutEffect, useRef, useState } from 'react'
import {
  Animated,
  ScrollView,
  type ScrollViewInstance,
  type TextInputInstance,
  View,
} from 'react-native'
import { usePull } from '../../components/BottomSheet'
import { CloseMark, DoneMark } from '../../components/CardButtons'
import { BandButtons, TopButtons } from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { PhotoFill } from '../../components/Print'
import { Slip } from '../../components/Slip'
import { useSheetMotion } from '../../components/sheetMotion'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { KeyboardStandIn, keyboardHeight } from '../../frame/KeyboardStandIn'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import type { DaysStart } from '../../mock/dayScenes'
import { type Meal, mealKey, writeMealMemo } from '../../mock/records'
import { useTheme } from '../../theme/theme'
import {
  MemoCompletionAlert,
  type MemoCompletionIssue,
  overMemo,
  underName,
  writeAtEnd,
} from '../record/DishCard'
import { mealPlaceName } from '../record/placeWords'
import { WritingField } from '../record/WritingField'
import { reviewWhen } from './dayGroups'

/** The line of when the meal was. */
const whenRow = 44

/** All of the meal's photos, in rows of equal prints. */
function MemoPhotos({
  meal,
  received,
  width,
}: {
  readonly width: number
  readonly meal: Meal
  readonly received?: ReadonlySet<string>
}) {
  const photos = [...meal.dishes].reverse()
  const rows = photos.length <= 3 ? 1 : photos.length <= 10 ? 2 : 3
  const columns = Math.ceil(photos.length / rows)
  const gap = daysLayout.memoPhotoGap
  const size = Math.min(
    (width - (columns - 1) * gap) / columns,
    (daysLayout.memoPhotos - (rows - 1) * gap) / rows,
  )
  return (
    <View
      style={
        {
          alignSelf: 'center',
          width: size * columns + (columns - 1) * gap,
          display: 'grid',
          gridTemplateColumns: `repeat(${columns}, ${size}px)`,
          gridTemplateRows: `repeat(${rows}, ${size}px)`,
          gap: daysLayout.memoPhotoGap,
        } as object
      }
    >
      {photos.map((dish) =>
        !dish.photo ? (
          <Slip key={dish.id} name={dish.name} width={size} bleed />
        ) : received && !received.has(dish.id) ? (
          <WaitingPhoto key={dish.id} short={size} />
        ) : (
          <PhotoFill
            key={dish.id}
            photo={dish.photo}
            cut="print"
            style={{ flex: 1 }}
          />
        ),
      )}
    </View>
  )
}

/** The meal's writing paper, with the same controls and discard confirmation as the dish card. */
export function MealMemoCard({
  meal,
  received,
  start,
  onClose,
}: {
  readonly meal: Meal
  readonly received?: ReadonlySet<string>
  readonly start?: DaysStart['memo']
  readonly onClose: () => void
}) {
  const screen = useScreen()
  const { colors, reduceMotion } = useTheme()
  const book = bookPages(screen)
  const page = book?.right ?? { left: 0, width: contentWidth(screen) }
  const [initial] = useState(meal.memo ?? '')
  const [memo, setMemo] = useState(() =>
    start === 'discarding' ? (initial.split('、')[0] ?? initial) : initial,
  )
  const [asking, setAsking] = useState(start === 'discarding')
  const [memoIssue, setMemoIssue] = useState<MemoCompletionIssue>()
  const [writing, setWriting] = useState(start === 'writing')
  const input = useRef<TextInputInstance>(null)
  const paper = useRef<ScrollViewInstance>(null)
  const { up, travel, leave } = useSheetMotion(onClose, dishCardMotion)
  const pull = usePull(pulled)

  /** Moves only as far as needed to keep the active line above the keyboard. */
  function revealEnd(): void {
    requestAnimationFrame(() => paper.current?.scrollToEnd({ animated: false }))
  }

  /** Turns the keyboard away on the first pull, like the dish card. */
  function pulled(): void {
    if (writing) {
      pull.y.setValue(0)
      input.current?.blur()
    } else {
      pull.y.setValue(0)
      cancel()
    }
  }

  /** Asks before closing a changed piece of writing. */
  function cancel(): void {
    if (memo !== initial) setAsking(true)
    else leave()
  }

  /** Saves the optional memo. */
  function keep(): void {
    const result = finalizeMemo(memo, initial)
    if (result.kind === 'tooLong' || result.kind === 'invalidText') {
      setMemoIssue(result.kind)
      return
    }
    if (result.kind === 'changed')
      writeMealMemo(mealKey(meal), result.value ?? undefined)
    leave()
  }

  /** Keeps the first and following lines in view as they are typed. */
  function write(text: string): void {
    setMemo(text)
    if (writing) revealEnd()
  }

  useLayoutEffect(() => {
    if (start === 'writing') writeAtEnd(input.current)
  }, [start])
  const done = <DoneMark onPress={keep} changed={memo !== initial} />
  const close = <CloseMark onPress={cancel} keepFocus />
  const keyboard = writing ? keyboardHeight(screen) : 0
  const top = screen.top + (screen.band ? 0 : daysLayout.mealNav)
  return (
    <View
      pointerEvents="box-none"
      style={{ position: 'absolute', inset: 0, zIndex: 43 }}
    >
      {book ? null : (
        <View
          style={{
            position: 'absolute',
            inset: 0,
            backgroundColor: withAlpha(colors.ink, 0.22),
          }}
        />
      )}
      <Animated.View
        style={{
          position: 'absolute',
          top: 0,
          bottom: 0,
          ...page,
          backgroundColor: colors.paper,
          opacity: travel && !book ? 1 : up,
          transform:
            reduceMotion || book || !travel
              ? []
              : [{ translateY: pull.y }, travel],
          overflow: 'hidden',
        }}
      >
        <PaperGrain />
        <ScrollView
          ref={paper}
          style={{
            position: 'absolute',
            top,
            bottom: keyboard,
            left: 0,
            right: 0,
          }}
          contentContainerStyle={{
            flexGrow: 1,
            paddingBottom: (writing ? 0 : screen.bottom) + space.space4,
          }}
          showsVerticalScrollIndicator={false}
          keyboardShouldPersistTaps="handled"
          onContentSizeChange={() => {
            if (writing) revealEnd()
          }}
        >
          <View {...pull.handlers}>
            <MemoPhotos meal={meal} received={received} width={page.width} />
          </View>
          <View
            style={{
              marginHorizontal: screenMargin,
              flexGrow: 1,
            }}
          >
            <View style={{ height: whenRow, justifyContent: 'center' }}>
              <Text variant="footnote" color="inkSecondary">
                {reviewWhen(meal)}
              </Text>
            </View>
            <Text
              variant="title"
              color={meal.place.type === 'none' ? 'inkPlaceholder' : 'ink'}
            >
              {mealPlaceName(meal)}
            </Text>
            <View
              style={{
                flexGrow: 1,
                marginTop: underName,
                paddingTop: overMemo,
                borderTopWidth: line.hairline,
                borderColor: colors.inkPlaceholder,
              }}
            >
              <WritingField
                ref={input}
                fill
                value={memo}
                placeholder={copy.days.memoAdd}
                variant="body"
                minHeight={textStyles.body.lineHeight + space.space3}
                onChangeText={write}
                onFocus={() => {
                  setWriting(true)
                  revealEnd()
                }}
                onBlur={() => {
                  if (!asking) setWriting(false)
                }}
              />
            </View>
          </View>
        </ScrollView>
      </Animated.View>
      {screen.band ? (
        <BandButtons>
          {close}
          {done}
        </BandButtons>
      ) : (
        <TopButtons left={close} right={done} />
      )}
      {writing ? <KeyboardStandIn across /> : null}
      {memoIssue ? (
        <MemoCompletionAlert
          issue={memoIssue}
          text={memo}
          onClose={() => setMemoIssue(undefined)}
        />
      ) : null}
      {asking ? (
        <OsAlert
          title={copy.dish.discardAsk}
          message={copy.dish.discardNote}
          actions={[
            {
              label: copy.dish.discardNo,
              onPress: () => {
                setAsking(false)
                if (writing) input.current?.focus()
              },
            },
            {
              label: copy.dish.discardYes,
              destructive: true,
              onPress: () => leave(),
            },
          ]}
        />
      ) : null}
    </View>
  )
}
