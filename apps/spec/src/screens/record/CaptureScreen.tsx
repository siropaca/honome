import { copy } from '@honome/copy'
import {
  controlMaxWidth,
  pressGap,
  quietMotion,
  screenMargin,
  space,
} from '@honome/design'
import { useRouter } from 'expo-router'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Animated, Easing, PanResponder, View } from 'react-native'
import { inertProps } from '../../components/Behind'
import { PrimaryButton } from '../../components/Buttons'
import { Menu } from '../../components/Menu'
import { navInset } from '../../components/NavButtons'
import { PhotoFill } from '../../components/Print'
import { RoundButton } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { TextButton } from '../../components/TextButton'
import { useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  type Box,
  changesWhole,
  closeCamera,
  download,
  downloadAgain,
  isPlaceUnasked,
  joinedMeal,
  keep,
  type Place,
  type Position,
  photoInSight,
  type Records,
  retake,
  setAlone,
  shoot,
  shotPlace,
  updateRecords,
  useRecords,
  writeAgain,
} from '../../mock/records'
import { stripPrintBox } from '../../shell/StripMeal'
import { OnPaper, useTheme } from '../../theme/theme'
import { captureLayout, saveHalf, shutterSize } from './captureLayout'
import {
  FinderCorners,
  FinderMessage,
  MealPill,
  PhotoNotice,
  Shutter,
  TroubleNote,
} from './captureParts'
import { MealPage } from './MealPage'
import { PlaceLine } from './PlaceLine'
import { PlaceSheet } from './PlaceSheet'
import { dayWord } from './placeWords'

/** After the preview comes, no button takes a press for this long (押し違い). */
const guardMs = 300

/** The photo let go this far down is thrown away, as × does. */
const throwDistance = 100

/** What a pattern opens the screen with. */
export interface CaptureStart {
  readonly menu?: boolean
  /** 場所を変更 is open. */
  readonly place?: boolean
  /** The name typed in it. */
  readonly typed?: string
}

/**
 * Throwing the photo away by pulling it down: it follows the finger, and comes back when let go
 * short of the way.
 * @param onThrow - Goes back to the camera.
 * @returns How far it is pulled, and the handlers of the photo.
 */
function useThrow(onThrow: () => void) {
  const y = useRef(new Animated.Value(0)).current
  const thrown = useRef(onThrow)
  thrown.current = onThrow
  const handlers = useMemo(() => {
    const comeBack = () =>
      Animated.timing(y, {
        toValue: 0,
        duration: quietMotion.enterMs,
        easing: Easing.out(Easing.cubic),
        useNativeDriver: false,
      }).start()
    return PanResponder.create({
      onMoveShouldSetPanResponder: (_, g) =>
        g.dy > 8 && g.dy > Math.abs(g.dx) * 1.5,
      onPanResponderMove: (_, g) => y.setValue(Math.max(0, g.dy)),
      onPanResponderRelease: (_, g) => {
        if (g.dy <= throwDistance) {
          comeBack()
          return
        }
        y.setValue(0)
        thrown.current()
      },
      onPanResponderTerminate: comeBack,
    }).panHandlers
  }, [y])
  return { y, handlers }
}

/** The frame going dark for an instant as the shutter opens. */
function Blink() {
  const { reduceMotion } = useTheme()
  const v = useRef(new Animated.Value(reduceMotion ? 0 : 0.9)).current
  useEffect(() => {
    if (reduceMotion) return
    Animated.timing(v, {
      toValue: 0,
      duration: 180,
      easing: Easing.out(Easing.quad),
      useNativeDriver: false,
    }).start()
  }, [v, reduceMotion])
  return (
    <Animated.View
      pointerEvents="none"
      style={{
        position: 'absolute',
        top: 0,
        right: 0,
        bottom: 0,
        left: 0,
        backgroundColor: '#000000',
        opacity: v,
      }}
    />
  )
}

/**
 * What the pill at the top says: which meal the shot goes into, the same before and after the
 * shutter. The place is on its own line under the photo.
 * @param state - The state.
 * @returns Its words.
 */
function pillWords(state: Records): {
  readonly label: string
  readonly detail?: string
} {
  const meal = joinedMeal(state)
  if (!meal) return { label: copy.meal.fresh }
  return {
    label: meal.now ? copy.meal.join : copy.meal.joinEarlier,
    detail: `${meal.dishes.length + 1}${copy.meal.dishOrder}`,
  }
}

/**
 * Whether the shot is parted from the meal by hand (この品だけにする).
 * @param state - The state.
 * @returns True when it is.
 */
function isAlone(state: Records): boolean {
  return (state.draft ?? state.carried)?.alone ?? false
}

/**
 * What the shop chosen does to the dishes kept before, under its name, before 保存 does it.
 * @param state - The state.
 * @returns The words, or nothing when it does nothing to them.
 */
function wholeNote(state: Records): string | undefined {
  if (!changesWhole(state) || !state.meal) return undefined
  return isAlone(state)
    ? copy.place.aloneNote
    : `${state.meal.dishes.length + 1}${copy.place.wholeAfter}`
}

/**
 * Where the line for the place will stand, before iOS has been asked for the position (はじめての
 * 1 枚): an invitation, and what allowing it is for, as it is asked right after the shot.
 */
function FirstShotNote({ fresh }: { readonly fresh: boolean }) {
  return (
    <View style={{ alignItems: 'center', gap: space.space1 }}>
      {fresh ? (
        <Text variant="name" style={{ textAlign: 'center' }}>
          {copy.camera.first}
        </Text>
      ) : null}
      <Text
        variant="caption"
        color="inkSecondary"
        style={{ textAlign: 'center' }}
      >
        {copy.camera.firstNote}
      </Text>
    </View>
  )
}

/**
 * The line for the place, and 保存 under it. The camera has the same line at the same height, so
 * that nothing moves as the shutter is pressed: there 保存 only keeps its room, the shutter over it.
 */
function PlaceAndSave({
  place,
  position,
  state,
  taken,
  measured = false,
  stacked,
  onPlace,
  onKeep,
  onHeight,
}: {
  readonly place: Place
  readonly position: Position
  readonly state: Records
  /** Whether the photo is taken: before it, 保存 is not seen. */
  readonly taken: boolean
  /** Only measured, unseen: the line as it will be once the place is asked for. */
  readonly measured?: boolean
  readonly stacked: boolean
  readonly onPlace?: () => void
  readonly onKeep?: () => void
  readonly onHeight: (height: number) => void
}) {
  const unwritten = state.trouble === 'unwritten'
  const note = wholeNote(state)
  const alone = isAlone(state)
  return (
    <View
      pointerEvents="box-none"
      onLayout={(e) => onHeight(e.nativeEvent.layout.height)}
      style={{ width: '100%', maxWidth: controlMaxWidth, gap: space[pressGap] }}
    >
      {isPlaceUnasked(state) && !measured ? (
        <FirstShotNote fresh={!state.meal && state.past.length === 0} />
      ) : (
        <PlaceLine
          place={place}
          position={position}
          taken={taken}
          stacked={stacked}
          note={note}
          noteAction={
            note
              ? {
                  label: alone ? copy.place.all : copy.place.onlyThis,
                  onPress: () => setAlone(!alone),
                }
              : undefined
          }
          onChange={onPlace}
        />
      )}
      <View
        aria-hidden={!taken}
        {...inertProps(!taken)}
        style={{ opacity: taken ? 1 : 0 }}
      >
        <PrimaryButton
          label={unwritten ? copy.preview.retry : copy.preview.save}
          onPress={unwritten ? writeAgain : onKeep}
        />
      </View>
    </View>
  )
}

/**
 * The preview's answers measured before the shutter, unseen: large text makes them taller than
 * the room under the photo, and the frame must not change size as the shot is taken.
 */
function AnswersToCome({
  state,
  locating,
  width,
  onHeight,
}: {
  readonly state: Records
  /** Measure the line while the place is being found, or the one with its name. */
  readonly locating: boolean
  readonly width: number
  readonly onHeight: (height: number) => void
}) {
  const denied = state.permissions.location === 'denied'
  const found: Place =
    denied || locating ? { type: 'none' } : { type: 'area', name: state.area }
  return (
    <View
      pointerEvents="none"
      aria-hidden
      {...inertProps(true)}
      style={{
        position: 'absolute',
        width,
        paddingHorizontal: screenMargin,
        alignItems: 'center',
        opacity: 0,
      }}
    >
      <PlaceAndSave
        taken={false}
        measured
        place={state.carried?.place ?? joinedMeal(state)?.place ?? found}
        position={denied ? 'denied' : locating ? 'locating' : 'known'}
        state={state}
        stacked
        onHeight={onHeight}
      />
    </View>
  )
}

/** The camera and the preview, drawn on the dark paper. */
function Capture({ start }: { readonly start: CaptureStart }) {
  const router = useRouter()
  const screen = useScreen()
  const { colors, textSize } = useTheme()
  const state = useRecords()
  const { draft, permissions, storageFull, trouble, asking, photoSaid } = state
  const large = !['xs', 's', 'm', 'l', 'xl', 'xxl', 'xxxl'].includes(textSize)
  const [foundHeight, setFoundHeight] = useState(0)
  const [locatingHeight, setLocatingHeight] = useState(0)
  const [need, setNeed] = useState(0)
  const [noteHeight, setNoteHeight] = useState(0)
  const denied = permissions.camera === 'denied'
  const blocked = denied || storageFull
  // The place, or before the first shot the note in its stead, is there from before the shutter.
  const placed = draft !== null || !blocked
  const unasked = isPlaceUnasked(state)
  const toCome = Math.max(foundHeight, locatingHeight, noteHeight)
  // Nothing can be shot: the words why take the room kept for the answers.
  const layout = captureLayout(
    screen,
    Math.max(blocked && !draft ? 0 : toCome, placed ? need : 0),
  )
  const [flash, setFlash] = useState(false)
  const [menu, setMenu] = useState(start.menu ?? false)
  const [choosing, setChoosing] = useState(start.place ?? false)
  const nextCell = useRef<Box | null>(null)
  const shownAt = useRef(0)
  const shot = draft?.photo.key
  // biome-ignore lint/correctness/useExhaustiveDependencies: guards each new preview
  useEffect(() => {
    if (shot) shownAt.current = Date.now()
  }, [shot, state.taken])

  /** Runs a press unless the preview has only just come. */
  const guarded = (action: () => void) => () => {
    if (Date.now() - shownAt.current >= guardMs) action()
  }
  const leave = () => {
    if (router.canGoBack()) router.back()
    else router.replace('/')
  }
  const back = () => {
    setMenu(false)
    retake()
  }
  const { y, handlers } = useThrow(back)
  const save = () => {
    if (!draft) return
    const to = layout.spread ? nextCell.current : stripPrintBox(screen)
    keep(
      to && {
        photo: draft.photo,
        from: layout.finder,
        to,
        ground: !layout.spread,
      },
    )
    if (!layout.spread) leave()
  }
  const ready = permissions.camera === 'allowed'
  const pill = pillWords(state)
  const notice = photoSaid
    ? copy.preview[photoSaid]
    : draft?.resumed
      ? copy.preview.resumed
      : undefined
  // Which meal it was: the photo of a morning may come back at noon.
  const takenAt =
    draft?.resumed && !photoSaid
      ? `${dayWord(draft.day)} ${draft.time} ${copy.preview.takenAt}`
      : undefined
  // On the Duo opened as a book the photo runs to the bottom edge.
  const troubleFoot =
    layout.finder.height === screen.height ? layout.thumb - 40 : 12
  const over = choosing || asking !== null
  // Across the fold the photo stays in full view beside the sheet: no button on it takes a press.
  const bare = choosing && layout.spread

  return (
    <View style={{ flex: 1, backgroundColor: colors.paper }}>
      <View style={{ flex: 1 }} aria-hidden={over} {...inertProps(over)}>
        <Animated.View
          {...(draft ? handlers : {})}
          accessible
          accessibilityRole="image"
          accessibilityLabel={draft ? copy.preview.photo : copy.camera.finder}
          style={[
            {
              position: 'absolute',
              ...layout.finder,
              overflow: 'hidden',
              backgroundColor: colors.surface,
              transform: [{ translateY: y }],
            },
            { userSelect: 'none', touchAction: 'none' } as object,
          ]}
        >
          {draft || (ready && !storageFull) ? (
            <PhotoFill
              photo={draft?.photo ?? photoInSight(state)}
              style={{ width: '100%', height: '100%' }}
            />
          ) : null}
          {draft ? <Blink key={state.taken} /> : null}
          {draft || blocked ? null : <FinderCorners layout={layout} />}
        </Animated.View>
        {!draft && blocked ? (
          <View
            pointerEvents="box-none"
            style={{ position: 'absolute', ...layout.finder }}
          >
            <FinderMessage
              layout={layout}
              title={denied ? copy.camera.denied : copy.camera.full}
              note={denied ? copy.camera.deniedNote : copy.camera.fullNote}
              action={denied ? copy.camera.openSettings : copy.camera.retry}
              onAction={() =>
                denied
                  ? updateRecords({
                      permissions: { ...permissions, camera: 'allowed' },
                    })
                  : updateRecords({ storageFull: false })
              }
            />
          </View>
        ) : null}

        <View
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            top: layout.bar.top,
            left: layout.bar.left,
            width: layout.bar.width,
            paddingHorizontal: navInset,
            gap: 12,
          }}
        >
          <View
            pointerEvents="box-none"
            style={{
              minHeight: 52,
              flexDirection: 'row',
              alignItems: 'center',
            }}
          >
            {bare ? null : (
              <RoundButton
                icon="close"
                label={draft ? copy.preview.retake : copy.nav.close}
                onPress={
                  draft
                    ? guarded(back)
                    : () => {
                        closeCamera()
                        leave()
                      }
                }
              />
            )}
            <View
              pointerEvents="none"
              style={{ flex: 1, paddingHorizontal: 8, alignItems: 'center' }}
            >
              <MealPill label={pill.label} detail={pill.detail} />
            </View>
            {bare ? null : draft ? (
              <RoundButton
                icon="more"
                label={copy.preview.more}
                onPress={guarded(() => setMenu(true))}
              />
            ) : (
              <RoundButton
                icon={flash ? 'flash' : 'flashOff'}
                label={copy.camera.flash}
                on={flash}
                onPress={() => setFlash((v) => !v)}
              />
            )}
          </View>
          {draft && notice ? (
            <View pointerEvents="box-none" style={{ alignItems: 'center' }}>
              <PhotoNotice
                text={notice}
                note={takenAt}
                action={
                  photoSaid === 'downloadDenied' ? (
                    <TextButton
                      label={copy.camera.openSettings}
                      onPress={() => {
                        updateRecords({
                          permissions: { ...permissions, photos: 'allowed' },
                          photoSaid: null,
                        })
                      }}
                    />
                  ) : photoSaid === 'downloadFailed' ? (
                    <TextButton
                      label={copy.preview.retry}
                      onPress={downloadAgain}
                    />
                  ) : undefined
                }
              />
            </View>
          ) : null}
        </View>

        {draft && trouble ? (
          <View
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              left: layout.bar.left,
              width: layout.bar.width,
              bottom: screen.height - layout.finder.top - layout.finder.height,
              padding: 12,
              paddingBottom: troubleFoot,
              alignItems: 'center',
            }}
          >
            <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
              <TroubleNote
                title={copy.preview[trouble]}
                note={copy.preview[`${trouble}Note`]}
                maxHeight={
                  layout.finder.top +
                  layout.finder.height -
                  troubleFoot -
                  layout.cornerTop
                }
              />
            </View>
          </View>
        ) : null}

        {layout.spread ? (
          <MealPage
            layout={layout}
            foot={placed ? Math.max(need, 112) : shutterSize}
            nextCell={nextCell}
          />
        ) : null}
        <View
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            left: layout.answers.left,
            width: layout.answers.width,
            bottom: 0,
            paddingHorizontal: screenMargin,
            paddingBottom: layout.thumb - saveHalf,
            alignItems: 'center',
          }}
        >
          {placed ? (
            <PlaceAndSave
              taken={draft !== null}
              place={shotPlace(state)}
              position={state.position}
              state={state}
              stacked={large}
              onPlace={guarded(() => setChoosing(true))}
              onKeep={guarded(save)}
              onHeight={(height) => {
                setNeed(height)
                if (unasked) setNoteHeight(height)
              }}
            />
          ) : null}
        </View>
        {draft ? null : (
          <View
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              left: layout.answers.left,
              width: layout.answers.width,
              bottom: layout.thumb - shutterSize / 2,
              alignItems: 'center',
            }}
          >
            <Shutter disabled={!ready || storageFull} onPress={shoot} />
          </View>
        )}
        {large && !draft ? (
          <>
            <AnswersToCome
              state={state}
              locating={false}
              width={layout.answers.width}
              onHeight={setFoundHeight}
            />
            <AnswersToCome
              state={state}
              locating
              width={layout.answers.width}
              onHeight={setLocatingHeight}
            />
          </>
        ) : null}
      </View>
      {menu && draft ? (
        <Menu
          items={[
            {
              label: copy.preview.download,
              icon: 'download',
              onPress: () => {
                setMenu(false)
                download()
              },
            },
          ]}
          at={{
            top: layout.bar.top + 56,
            right: screen.width - layout.bar.left - layout.bar.width + navInset,
          }}
          closeLabel={copy.nav.close}
          onClose={() => setMenu(false)}
        />
      ) : null}
      {choosing ? (
        <PlaceSheet typed={start.typed} onClose={() => setChoosing(false)} />
      ) : null}
    </View>
  )
}

/**
 * The camera, and after the shutter the preview (recording.md): one screen on the dark paper on
 * either paper, the photo in one frame throughout. 保存 keeps the dish and goes back to where the
 * camera was opened, the shot flying to the strip; on the iPhone Duo opened it goes onto the
 * meal's page facing it, and the camera takes the next one.
 */
export function CaptureScreen({
  start = {},
}: {
  readonly start?: CaptureStart
}) {
  useStatusBarStyle('lightContent')
  return (
    <OnPaper appearance="dark">
      <Capture start={start} />
    </OnPaper>
  )
}
