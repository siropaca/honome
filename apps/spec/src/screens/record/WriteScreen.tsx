import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  line,
  radius,
  screenMargin,
  space,
  textStyles,
} from '@honome/design'
import { useRouter } from 'expo-router'
import { useEffect, useRef, useState } from 'react'
import {
  Pressable,
  ScrollView,
  type ScrollViewInstance,
  type TextInputInstance,
  View,
} from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { inertProps } from '../../components/Behind'
import { PrimaryButton } from '../../components/Buttons'
import { SymbolMark } from '../../components/Logo'
import { BandButtons, navInset } from '../../components/NavButtons'
import { OsAlert } from '../../components/OsAlert'
import { PaperGrain } from '../../components/PaperGrain'
import { cornersPath } from '../../components/PhotoCorners'
import { RoundButton, roundButtonSize } from '../../components/RoundButton'
import { Slip } from '../../components/Slip'
import { Text } from '../../components/Text'
import { KeyboardStandIn } from '../../frame/KeyboardStandIn'
import { useScreen } from '../../frame/screen'
import {
  type Box,
  closeWriting,
  joinedMeal,
  keepWriting,
  type Meal,
  mealKey,
  openMeal,
  setAlone,
  shotPlace,
  updateRecords,
  useRecords,
  writeName,
} from '../../mock/records'
import { stripPrintBox } from '../../shell/StripMeal'
import { tokenScale } from '../../theme/textSize'
import { useTheme } from '../../theme/theme'
import { MealSwitch, PlaceButton } from './captureParts'
import { writeAtEnd } from './DishCard'
import { PlaceSheet } from './PlaceSheet'
import { mealPlaceName, recordMealDay } from './placeWords'
import { WritingField } from './WritingField'
import { writeLayout } from './writeLayout'

/** What a pattern opens the page with. */
export interface WriteStart {
  /** The keyboard is put away: the name is seen as it will be on its slip. */
  readonly settled?: boolean
  /** 場所を変更 is open. */
  readonly place?: boolean
  /** × was pressed with a name written. */
  readonly discarding?: boolean
  /** 保存 could not be written on the iPhone. */
  readonly failed?: boolean
}

/** Paper between the edge of the slip and the name. */
const slipPad = space.space4

/**
 * The symbol in an empty place for a photo, against its shorter side, and the shortest side it is
 * drawn in (direction.md).
 */
const markShare = 0.4
const markLeast = 48

/** Between the line the name is written on and the example under it. */
const underLine = space.space1

/** A longer name is not offered whole by the keyboard. */
const candidateMost = 12

/** What the empty field asks, with a little room for the caret before it. */
const asked = `\u2009${copy.write.ask}`

/** Keeps the keyboard up while a button beside the field is pressed. */
const keepFocus = {
  onMouseDown: (event: Event) => event.preventDefault(),
} as object

/**
 * The place of the photo before a name is written: held by photo corners, the symbol in the middle
 * as a watermark (作り手の指摘、2026-12-10). The field asks what to write across it, with an example
 * under that line, both in ink to be read over the symbol's lines.
 */
function EmptySlip({ box }: { readonly box: Box }) {
  const { colors, textSize } = useTheme()
  const { width, height } = box
  const lineOf = (name: 'footnote' | 'nameField') =>
    textStyles[name].lineHeight * tokenScale(textStyles[name], textSize)
  const top = (height + lineOf('nameField')) / 2 + underLine
  const side = Math.min(width, height)
  // In a low slip it stays at its own size, on one line, rather than run out of it.
  const maxScale = height - top < lineOf('footnote') * 2 ? 1 : undefined
  return (
    <View pointerEvents="none" style={{ position: 'absolute', width, height }}>
      <Svg width={width} height={height} style={{ position: 'absolute' }}>
        <Path
          d={cornersPath(width, height, 28, { top: 1, side: 1 })}
          stroke={colors.inkPlaceholder}
          strokeWidth={1.25}
          fill="none"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </Svg>
      {side < markLeast ? null : (
        <View
          style={{
            position: 'absolute',
            width,
            height,
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <SymbolMark size={Math.round(side * markShare)} color="rule" />
        </View>
      )}
      <View
        style={{ position: 'absolute', top, left: slipPad, right: slipPad }}
      >
        <Text variant="footnote" color="ink" align="center" maxScale={maxScale}>
          {copy.write.example}
        </Text>
      </View>
    </View>
  )
}

/**
 * The slip the name is written on, in the OS's face as every field is. The name stands there once
 * only: with the keyboard away it is set in mincho on the same slip, as it will be everywhere.
 */
function NameSlip({
  box,
  name,
  writing,
  onWriting,
  onPress,
  field,
}: {
  readonly box: Box
  readonly name: string
  readonly writing: boolean
  readonly onWriting: (writing: boolean) => void
  /** Pressed beside the words: goes on writing. */
  readonly onPress: () => void
  readonly field: React.RefObject<TextInputInstance | null>
}) {
  const { colors } = useTheme()
  const words = useRef<ScrollViewInstance>(null)
  const written = name.trim() !== ''
  const set = !writing && written
  return (
    <Pressable
      testID="write-slip"
      onPress={onPress}
      style={{ position: 'absolute', ...box }}
    >
      {written ? null : <EmptySlip box={box} />}
      {set ? (
        <Slip name={name.trim()} width={box.width} height={box.height} />
      ) : null}
      <View
        style={{
          position: 'absolute',
          width: box.width,
          height: box.height,
          opacity: set ? 0 : 1,
          borderRadius: radius.radiusPhoto,
          borderWidth: written ? line.hairline : 0,
          borderColor: colors.rule,
          backgroundColor: written ? colors.surface : 'transparent',
          overflow: 'hidden',
        }}
      >
        <ScrollView
          ref={words}
          contentContainerStyle={{
            flexGrow: 1,
            justifyContent: 'center',
            paddingHorizontal: slipPad,
            paddingVertical: space.space2,
          }}
          keyboardShouldPersistTaps="handled"
          showsVerticalScrollIndicator={false}
        >
          {/* Empty, the field is as wide as what it asks: the caret stands before the words, in the
              middle of the slip, and not across them. */}
          <View style={{ alignSelf: name ? 'stretch' : 'center' }}>
            <View style={{ height: 0, overflow: 'hidden' }}>
              {name ? null : (
                <Text variant="nameField" style={{ paddingRight: 2 }}>
                  {asked}
                </Text>
              )}
            </View>
            <WritingField
              ref={field}
              variant="nameField"
              align={name ? 'center' : 'left'}
              value={name}
              placeholder={asked}
              placeholderColor="ink"
              onHeight={() => words.current?.scrollToEnd({ animated: false })}
              onChangeText={(text) => {
                writeName(text.replaceAll('\n', ''))
                // 完了 on the keyboard.
                if (text.endsWith('\n')) field.current?.blur()
              }}
              onFocus={() => onWriting(true)}
              onBlur={() => onWriting(false)}
            />
          </View>
        </ScrollView>
      </View>
    </Pressable>
  )
}

/** Which earlier meal the dish is added to, where the switch of the meal is otherwise. */
function AddedTo({ meal }: { readonly meal: Meal }) {
  return (
    <View style={{ maxWidth: '100%', alignItems: 'center' }}>
      <Text
        variant="name"
        maxScale={1.35}
        numberOfLines={1}
        style={{ fontWeight: '600' }}
      >
        {`${recordMealDay(meal)}${copy.write.addTo}`}
      </Text>
      <Text
        variant="caption"
        color="inkSecondary"
        maxScale={1.35}
        numberOfLines={1}
      >
        {mealPlaceName(meal)}
      </Text>
    </View>
  )
}

/**
 * 写真なしで記録: a dish recorded by its name alone, laid as the camera is, on the paper: which meal
 * it goes into at the top, its slip where the photo would be, the place, and 保存, all over the
 * keyboard, which is up as it opens. 品を足す of an earlier meal opens the same page with that meal
 * told in place of the switch, and without the place, which is the meal's. 保存 goes back to the
 * strip, as after a shot, or to the page of the meal at the dish added.
 */
export function WriteScreen({ start = {} }: { readonly start?: WriteStart }) {
  const router = useRouter()
  const screen = useScreen()
  const { colors } = useTheme()
  const state = useRecords()
  const name = state.writing?.name ?? ''
  const mealId = state.writing?.mealId
  const added =
    mealId === undefined
      ? undefined
      : [state.meal, ...state.past].find(
          (meal) => meal && mealKey(meal) === mealId,
        )
  const [choosing, setChoosing] = useState(start.place ?? false)
  const [writing, setWriting] = useState(!start.settled && !start.place)
  const [asking, setAsking] = useState(start.discarding ?? false)
  const [failed, setFailed] = useState(start.failed ?? false)
  const field = useRef<TextInputInstance>(null)
  // Under 場所を変更 nothing moves: the name stays in sight over it.
  const layout = writeLayout(screen, writing || choosing, !added)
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
    keepWriting(
      added
        ? null
        : {
            name: name.trim(),
            from: layout.slip,
            image: layout.slip,
            to: stripPrintBox(screen),
          },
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
  const { bar, answers } = layout
  return (
    <View style={{ flex: 1, backgroundColor: colors.paper }}>
      <PaperGrain />
      <View style={{ flex: 1 }} {...inertProps(choosing)}>
        <NameSlip
          box={layout.slip}
          name={name}
          writing={writing}
          onWriting={setWriting}
          onPress={write}
          field={field}
        />
        <View
          {...keepFocus}
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            ...bar,
            minHeight: 52,
            paddingHorizontal: navInset,
            flexDirection: 'row',
            alignItems: 'center',
          }}
        >
          {screen.band ? null : close}
          <View
            pointerEvents="box-none"
            style={{ flex: 1, paddingHorizontal: 8, alignItems: 'center' }}
          >
            {added ? (
              <AddedTo meal={added} />
            ) : (
              <MealSwitch
                meal={openMeal(state)}
                joined={joinedMeal(state) !== null}
                onPaper
                onChange={setAlone}
              />
            )}
          </View>
          {/* As wide as the ×, for the switch to stay in the middle. */}
          {screen.band ? null : <View style={{ width: roundButtonSize }} />}
        </View>
        {added ? null : (
          <View
            {...keepFocus}
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              ...answers,
              bottom: layout.placeFoot,
              paddingHorizontal: screenMargin,
              alignItems: 'center',
            }}
          >
            <PlaceButton
              place={shotPlace(state)}
              position={state.position}
              onPaper
              onPress={() => {
                field.current?.blur()
                setChoosing(true)
              }}
            />
          </View>
        )}
        <View
          {...keepFocus}
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            ...answers,
            bottom: layout.saveFoot,
            paddingHorizontal: screenMargin,
            alignItems: 'center',
          }}
        >
          <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
            <PrimaryButton
              label={copy.preview.save}
              testID="write-save"
              disabled={!name.trim()}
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
                navigator.clipboard?.writeText(name).catch(() => undefined)
                drop()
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
