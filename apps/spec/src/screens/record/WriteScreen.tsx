import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  emWidth,
  screenMargin,
  space,
  textStyles,
} from '@honome/design'
import { useRouter } from 'expo-router'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  ScrollView,
  type TextInputInstance,
  View,
  type ViewInstance,
} from 'react-native'
import { boxWithin } from '../../components/anchor'
import { inertProps } from '../../components/Behind'
import { buttonMinHeight, PrimaryButton } from '../../components/Buttons'
import { fadeHeight, MoreBelow, useMoreBelow } from '../../components/MoreBelow'
import { BandButtons, navInset } from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { RoundButton, roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { fadeWords, underClockWords } from '../../components/underClock'
import { KeyboardStandIn } from '../../frame/KeyboardStandIn'
import { type Span, useScreen } from '../../frame/screen'
import { nameToKeep } from '../../mock/dishEdit'
import {
  type Box,
  closeWriting,
  joinedMeal,
  keepWriting,
  type Meal,
  openMeal,
  setAlone,
  shotPlace,
  updateRecords,
  useRecords,
  writtenTo,
} from '../../mock/records'
import { stripPrintBox } from '../../shell/StripMeal'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { MealPill, MealSwitch } from './captureParts'
import { writeAtEnd } from './DishCard'
import { PlaceSheet } from './PlaceSheet'
import { mealPlaceName, recordMealDay } from './placeWords'
import { column, writeLayout } from './writeLayout'
import {
  DishEntry,
  DishRow,
  NameEntry,
  NameSlot,
  PlaceLine,
  useStacked,
} from './writeParts'

/** What a pattern opens the page with. */
export interface WriteStart {
  /** The keyboard is put away: the name is seen as it will be on its slip. */
  readonly settled?: boolean
  /** 場所を変更 is open. */
  readonly place?: boolean
  /** What is typed in it, the keyboard up. */
  readonly typed?: string
  /** × was pressed with a name written. */
  readonly discarding?: boolean
  /** 保存 could not be written on the iPhone. */
  readonly failed?: boolean
}

/** Between the head of the meal and its first dish. */
const underHead = space.space5

/** Between the end of what scrolls and the foot. */
const overFootGap = space.space1

/** Between what is missing and 保存 under it. */
const underNote = space.space2

/** A longer name is not offered whole by the keyboard. */
const candidateMost = 12

/**
 * Copies the name.
 * @param name - The name.
 * @returns Whether it was copied.
 */
async function copyName(name: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(name)
    return true
  } catch {
    return false
  }
}

/**
 * Scrolls the page no further than to have the whole field over its end.
 * @param input - The field.
 * @param clear - How much of the end to keep clear of.
 */
function showField(input: TextInputInstance | null, clear: number): void {
  const shown = input as unknown as HTMLElement | null
  if (!shown) return
  shown.style.scrollMarginBottom = `${clear}px`
  shown.scrollIntoView({ block: 'nearest' })
}

/** Keeps the keyboard up while a button beside the field is pressed. */
const keepFocus = {
  onMouseDown: (event: Event) => event.preventDefault(),
} as object

/**
 * Which meal a dish is added to, where the switch of the meal is otherwise.
 * @param meal - The meal.
 * @returns いまの食事, or the day of an earlier one (昨日の食事に足す).
 */
function addedTo(meal: Meal): string {
  return meal.now ? copy.meal.now : `${recordMealDay(meal)}${copy.write.addTo}`
}

/** Where a page's contents lie, from the top of the screen to over the foot or the keyboard. */
function pageStyle(page: Span, bottom: number) {
  return {
    position: 'absolute',
    top: 0,
    bottom,
    left: page.left,
    width: page.width,
  } as const
}

/**
 * The record form (recording.md "記録の入力"), here with a dish recorded by its name alone: which
 * meal it goes into and ×, its place, the dish, and 保存 at the foot, over the keyboard, which is up
 * as it opens. 品を足す opens the same page with that meal told in place of the switch, and only the
 * name of its place. 保存 goes back to the strip, as after a shot, or to the page of the meal at the
 * dish added. Photos (stage 8), the kind (stage 9) and 前にも (stage 16) join it where they will be.
 */
export function WriteScreen({ start = {} }: { readonly start?: WriteStart }) {
  const router = useRouter()
  const screen = useScreen()
  const { colors, textSize } = useTheme()
  const state = useRecords()
  const name = state.writing?.name ?? ''
  const added = writtenTo(state)
  const [choosing, setChoosing] = useState(start.place ?? false)
  const [writing, setWriting] = useState(!start.settled && !start.place)
  const [asking, setAsking] = useState(start.discarding ?? false)
  const [failed, setFailed] = useState(start.failed ?? false)
  const field = useRef<TextInputInstance>(null)
  const whole = useRef<ViewInstance>(null)
  const slot = useRef<ViewInstance>(null)
  const below = useMoreBelow()
  const stacked = useStacked()
  const [footHeight, setFootHeight] = useState(buttonMinHeight)
  // Under 場所を変更 nothing moves.
  const layout = writeLayout(screen, writing || choosing)
  const { page, facing, foot, footBottom, keyboard } = layout
  const write = () => writeAtEnd(field.current)
  // As it opens, and again once iOS's question about the position is answered.
  const questioned = state.asking !== null
  useEffect(() => {
    if (!start.settled && !start.place) write()
  }, [questioned])

  const leave = () => {
    if (router.canGoBack()) router.back()
    else router.replace('/')
  }
  const drop = () => {
    closeWriting()
    leave()
  }
  const keep = () => {
    const from: Box | null = boxWithin(
      slot.current,
      whole.current,
      screen.width,
    )
    keepWriting(
      added || !from
        ? null
        : { name: name.trim(), from, image: from, to: stripPrintBox(screen) },
    )
    // The page of the meal is in 日々, whichever tab its sheet was opened over.
    if (added) router.dismissTo('/')
    else leave()
  }
  const save = () => {
    if (state.storageFull) setFailed(true)
    else keep()
  }
  const close = (
    <RoundButton
      icon="close"
      testID="write-close"
      onPress={() => {
        if (name.trim()) setAsking(true)
        else drop()
      }}
    />
  )
  const ready = Boolean(nameToKeep(name))
  const overFoot = footBottom + footHeight
  // Large text leaves little over the keyboard: the line written on is kept out of the fade too.
  const large = tokenScale(textStyles.nameField, textSize) > 1
  const follow = () => showField(field.current, large ? fadeHeight : 0)
  useLayoutEffect(follow, [overFoot])
  const scrolling = {
    keyboardShouldPersistTaps: 'handled',
    showsVerticalScrollIndicator: false,
  } as const
  const dish = (
    <DishEntry
      slot={<NameSlot name={name} />}
      slotRef={slot}
      stacked={stacked || facing !== undefined}
      onPress={write}
    >
      <NameEntry
        name={name}
        writing={writing}
        field={field}
        onWriting={setWriting}
        // What is being written stays over the foot.
        onHeight={follow}
      />
    </DishEntry>
  )
  const mealHead = (
    <View {...keepFocus} {...underClockWords} pointerEvents="box-none">
      {added ? (
        <PlaceLine
          name={mealPlaceName(added)}
          place={added.place}
          position={state.position}
        />
      ) : (
        <PlaceLine
          place={shotPlace(state)}
          position={state.position}
          onChange={() => {
            field.current?.blur()
            setChoosing(true)
          }}
        />
      )}
    </View>
  )
  const inner = (span: Span, top: number) => ({
    paddingTop: top,
    paddingBottom: overFootGap,
    paddingHorizontal: column(span).left - span.left,
    gap: underHead,
  })
  return (
    <View ref={whole} style={{ flex: 1, backgroundColor: colors.paper }}>
      <PaperGrain />
      <View style={{ flex: 1 }} {...inertProps(choosing)}>
        {facing ? (
          <ScrollView
            style={pageStyle(page, keyboard)}
            contentContainerStyle={inner(page, layout.pageTop)}
            {...scrolling}
          >
            {mealHead}
            <DishRow name={name} chosen />
          </ScrollView>
        ) : null}
        <View style={pageStyle(foot, overFoot)}>
          <ScrollView
            style={{ flex: 1 }}
            contentContainerStyle={inner(
              foot,
              facing ? layout.facingTop : layout.pageTop,
            )}
            scrollEventThrottle={16}
            {...scrolling}
            {...below.watch}
            onScroll={(event) => {
              below.watch.onScroll(event)
              fadeWords(
                whole.current as unknown as HTMLElement | null,
                facing ? 0 : layout.pageTop,
              )
            }}
          >
            {facing ? null : mealHead}
            {dish}
          </ScrollView>
          {below.more ? <MoreBelow /> : null}
        </View>
        <View
          {...keepFocus}
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            left: page.left,
            width: page.width,
            top: screen.top,
            minHeight: 52,
            paddingHorizontal: navInset,
            flexDirection: 'row',
            alignItems: 'center',
          }}
        >
          {/* As wide as the ×, for the switch to stay in the middle. */}
          {screen.band ? null : <View style={{ width: roundButtonSize }} />}
          <View
            pointerEvents="box-none"
            style={{ flex: 1, paddingHorizontal: 8, alignItems: 'center' }}
          >
            {added ? (
              <MealPill label={addedTo(added)} onPaper />
            ) : (
              <MealSwitch
                meal={openMeal(state)}
                joined={joinedMeal(state) !== null}
                onPaper
                onChange={setAlone}
              />
            )}
          </View>
          {screen.band ? null : close}
        </View>
        <View
          {...keepFocus}
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            left: foot.left,
            width: foot.width,
            bottom: footBottom,
            paddingHorizontal: screenMargin,
            alignItems: 'center',
            gap: underNote,
          }}
          onLayout={(event) => setFootHeight(event.nativeEvent.layout.height)}
        >
          {ready ? null : (
            <Text
              variant="caption"
              color="inkSecondary"
              align="center"
              // Larger text grows only as far as it stays on one line.
              maxScale={
                column(foot).width /
                (emWidth(copy.write.need) * textStyles.caption.size)
              }
            >
              {copy.write.need}
            </Text>
          )}
          <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
            <PrimaryButton
              label={copy.preview.save}
              testID="write-save"
              disabled={!ready}
              onPress={save}
            />
          </View>
        </View>
        {choosing ? null : <BandButtons>{close}</BandButtons>}
      </View>
      {writing ? (
        <KeyboardStandIn
          across
          done
          words={name.trim() && name.length <= candidateMost ? [name] : []}
        />
      ) : null}
      {choosing ? (
        <PlaceSheet
          dim
          tall
          typed={start.typed}
          onClose={() => {
            setChoosing(false)
            setTimeout(write, 0)
          }}
        />
      ) : null}
      {asking ? (
        <OsAlert
          title={copy.write.discardAsk}
          message={copy.dish.discardNote}
          actions={[
            {
              label: copy.write.discardNo,
              onPress: () => {
                setAsking(false)
                setTimeout(write, 0)
              },
            },
            {
              label: copy.dish.discardYes,
              destructive: true,
              onPress: drop,
            },
          ]}
        />
      ) : null}
      {failed ? (
        <OsAlert
          title={copy.dish.failed}
          message={copy.dish.failedNote}
          actions={[
            {
              label: copy.dish.failedAgain,
              preferred: true,
              // With room made meanwhile, in the mock.
              onPress: () => {
                updateRecords({ storageFull: false })
                keep()
              },
            },
            {
              label: copy.dish.failedCopy,
              onPress: () => {
                // Not copied, the name must not go: it stays on the page.
                copyName(name).then((copied) => {
                  if (copied) {
                    drop()
                    return
                  }
                  setFailed(false)
                  setTimeout(write, 0)
                })
              },
            },
            {
              label: copy.dish.failedClose,
              destructive: true,
              onPress: drop,
            },
          ]}
        />
      ) : null}
    </View>
  )
}
