import { copy } from '@honome/copy'
import { controlMaxWidth, quietMotion, screenMargin } from '@honome/design'
import { useRouter } from 'expo-router'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Animated, Easing, PanResponder, View } from 'react-native'
import { inertProps } from '../../components/Behind'
import { PrimaryButton } from '../../components/Buttons'
import { Menu } from '../../components/Menu'
import { navInset } from '../../components/NavButtons'
import { PhotoFill } from '../../components/Print'
import { RoundButton } from '../../components/RoundButton'
import { TextButton } from '../../components/TextButton'
import { useScreen } from '../../frame/screen'
import { useStatusBarStyle } from '../../frame/statusBar'
import {
  type Box,
  closeCamera,
  download,
  downloadAgain,
  isPlaceUnasked,
  joinedMeal,
  keep,
  openMeal,
  photoInSight,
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
import { captureLayout, imageOver, placeHeight } from './captureLayout'
import {
  FinderMessage,
  FirstShotNote,
  MealSwitch,
  OutsideShade,
  PhotoNotice,
  PlaceButton,
  Shutter,
  TroubleNote,
} from './captureParts'
import { MealPage } from './MealPage'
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

/** The camera and the preview, drawn on the dark paper. */
function Capture({ start }: { readonly start: CaptureStart }) {
  const router = useRouter()
  const screen = useScreen()
  const { colors } = useTheme()
  const state = useRecords()
  const { draft, permissions, storageFull, trouble, asking, photoSaid } = state
  const denied = permissions.camera === 'denied'
  const blocked = denied || storageFull
  // The place, or before the first shot the note in its stead, is there from before the shutter.
  const placed = draft !== null || !blocked
  const unasked = isPlaceUnasked(state)
  const layout = captureLayout(screen)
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
        from: layout.frame,
        image: imageOver(layout.finder),
        to,
        ground: !layout.spread,
      },
    )
    if (!layout.spread) leave()
  }
  const ready = permissions.camera === 'allowed'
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
          {draft || !blocked ? <OutsideShade layout={layout} /> : null}
        </Animated.View>
        {!draft && blocked ? (
          <View
            pointerEvents="box-none"
            style={{ position: 'absolute', top: 0, right: 0, left: 0 }}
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
            // What is told under the buttons stands on the photo, off its edge.
            gap: 20,
          }}
        >
          <View
            pointerEvents="box-none"
            style={{
              minHeight: 52,
              paddingRight: layout.aside,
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
              pointerEvents="box-none"
              style={{ flex: 1, paddingHorizontal: 8, alignItems: 'center' }}
            >
              <MealSwitch
                meal={openMeal(state)}
                joined={joinedMeal(state) !== null}
                onChange={setAlone}
              />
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
              bottom: screen.height - layout.frame.top - layout.frame.height,
              padding: 12,
              alignItems: 'center',
            }}
          >
            <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
              <TroubleNote
                title={copy.preview[trouble]}
                note={copy.preview[`${trouble}Note`]}
                maxHeight={
                  layout.frame.top + layout.frame.height - 12 - layout.clearTop
                }
              />
            </View>
          </View>
        ) : null}

        {layout.spread ? (
          <MealPage
            layout={layout}
            foot={
              placed
                ? layout.placeFoot + placeHeight + (unasked ? 32 : 0)
                : layout.shutterFoot + layout.shutter
            }
            nextCell={nextCell}
          />
        ) : null}
        {placed ? (
          <View
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              left: layout.answers.left,
              width: layout.answers.width,
              // The note is taller than the button: it stands nearer the shutter.
              bottom: unasked
                ? layout.shutterFoot + layout.shutter + 10
                : layout.placeFoot,
              paddingHorizontal: unasked ? 12 : screenMargin,
              alignItems: 'center',
            }}
          >
            {unasked ? (
              <FirstShotNote fresh={!state.meal && state.past.length === 0} />
            ) : (
              <PlaceButton
                place={shotPlace(state)}
                position={state.position}
                onPress={guarded(() => setChoosing(true))}
              />
            )}
          </View>
        ) : null}
        <View
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            left: layout.answers.left,
            width: layout.answers.width,
            bottom: draft ? layout.saveFoot : layout.shutterFoot,
            paddingHorizontal: screenMargin,
            alignItems: 'center',
          }}
        >
          {draft ? (
            <View style={{ width: '100%', maxWidth: controlMaxWidth }}>
              <PrimaryButton
                label={
                  trouble === 'unwritten'
                    ? copy.preview.retry
                    : copy.preview.save
                }
                onPress={guarded(trouble === 'unwritten' ? writeAgain : save)}
              />
            </View>
          ) : (
            <Shutter
              size={layout.shutter}
              disabled={!ready || storageFull}
              onPress={shoot}
            />
          )}
        </View>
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
            right:
              screen.width -
              layout.bar.left -
              layout.bar.width +
              navInset +
              layout.aside,
          }}
          closeLabel={copy.nav.close}
          onClose={() => setMenu(false)}
        />
      ) : null}
      {choosing ? (
        <PlaceSheet
          typed={start.typed}
          over={layout.spread ? undefined : layout.finder}
          onClose={() => setChoosing(false)}
        />
      ) : null}
    </View>
  )
}

/**
 * The camera, and after the shutter the preview (recording.md): one screen on the dark paper on
 * either paper, the photo at one place throughout and everything floating on it. 保存 keeps the dish and goes back to where the
 * camera was opened, the shot flying to the strip; on the iPhone Duo opened it goes onto the
 * meal's page facing it, and the camera takes the next one.
 */
export function CaptureScreen({
  start = {},
}: {
  readonly start?: CaptureStart
}) {
  const { band, fold } = useScreen()
  // The photo comes under the clock on the closed Duo.
  useStatusBarStyle(band && !fold ? 'hidden' : 'lightContent')
  return (
    <OnPaper appearance="dark">
      <Capture start={start} />
    </OnPaper>
  )
}
