import { copy } from '@honome/copy'
import {
  buttonStackGap,
  controlMaxWidth,
  daysLayout,
  line,
  printGap,
  radius,
  screenMargin,
  space,
} from '@honome/design'
import { useRef } from 'react'
import { Pressable, ScrollView, View } from 'react-native'
import { BottomSheet, type SheetHandle } from '../../components/BottomSheet'
import { buttonMinHeight, QuietButton } from '../../components/Buttons'
import { Print } from '../../components/Print'
import { Slip } from '../../components/Slip'
import { Text } from '../../components/Text'
import { WaitingPhoto } from '../../components/WaitingPhoto'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { dishPhotos } from '../../mock/dishEdit'
import type { Meal } from '../../mock/records'
import { useSync } from '../../mock/sync'
import { useSpace, useTheme } from '../../theme/theme'

/** A quiet, outlined action with the destructive color of the OS and menu actions. */
function RemoveButton({
  label,
  onPress,
}: {
  readonly label: string
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <Pressable
      role="button"
      onPress={onPress}
      style={({ pressed }) => ({
        minHeight: buttonMinHeight,
        borderRadius: buttonMinHeight / 2,
        borderWidth: line.hairline,
        borderColor: colors.shu,
        paddingHorizontal: s('space4'),
        paddingVertical: s('space3'),
        alignItems: 'center',
        justifyContent: 'center',
        backgroundColor: pressed ? colors.surface : 'transparent',
      })}
    >
      <Text
        variant="body"
        color="shu"
        align="center"
        style={{ fontWeight: '600' }}
      >
        {label}
      </Text>
    </Pressable>
  )
}

/** Confirms the whole meal and shows all its photos, in the order its page does. */
export function RemoveMealSheet({
  meal,
  received,
  settled,
  onClose,
  onRemove,
}: {
  readonly meal: Meal
  readonly received?: ReadonlySet<string>
  readonly settled?: boolean
  readonly onClose: () => void
  readonly onRemove: () => void
}) {
  const screen = useScreen()
  const s = useSpace()
  const { textSize } = useTheme()
  const sheet = useRef<SheetHandle>(null)
  const sync = useSync()
  const page = bookPages(screen)?.right.width ?? contentWidth(screen)
  const width = Math.min(page - screenMargin * 2, controlMaxWidth)
  const edgeInset = (page - width) / 2
  const columns = screen.fold?.axis === 'horizontal' ? 4 : 3
  const gap = space[printGap]
  const size = (width - gap * (columns - 1) - daysLayout.printReserve) / columns
  const count = meal.dishes.length
  const photographed = meal.dishes.filter((dish) => dish.photo)
  const inRoll = photographed.filter((dish) => dish.inRoll).length
  const someInRoll = inRoll > 0 && inRoll < photographed.length
  const message =
    inRoll === photographed.length
      ? copy.meal.removeMealNote
      : inRoll === 0
        ? copy.meal.removeMealNoteNotInRoll
        : copy.meal.removeMealNoteSomeInRoll
  const stacked = textSize === 'xxxl' || textSize.startsWith('ax')
  const action = {
    label:
      count === 1 ? copy.meal.removeYes : `${count}${copy.meal.removeMealYes}`,
    onPress: () => sheet.current?.leave(onRemove),
  }
  const cancel = {
    label: copy.meal.removeNo,
    onPress: () => sheet.current?.leave(),
  }

  return (
    <BottomSheet
      handle={sheet}
      onClose={onClose}
      settled={settled}
      modal
      footer={
        <View
          style={{
            flexDirection: stacked ? 'column-reverse' : 'row',
            gap: s(buttonStackGap),
          }}
        >
          <View style={stacked ? undefined : { flex: 1 }}>
            <QuietButton {...cancel} />
          </View>
          <View style={stacked ? undefined : { flex: 1 }}>
            <RemoveButton {...action} />
          </View>
        </View>
      }
    >
      <View style={{ gap: s('space4') }}>
        <Text variant="title">{copy.meal.removeMealAsk}</Text>
        <ScrollView
          horizontal
          testID="remove-meal-photos"
          showsHorizontalScrollIndicator={false}
          style={{ flexGrow: 0, marginRight: -edgeInset }}
          contentContainerStyle={{ gap, paddingRight: edgeInset }}
        >
          {[...meal.dishes].reverse().map((dish) => {
            const wait =
              sync.photos?.get(dish.id) ??
              (received && !received.has(dish.id) ? 'loading' : undefined)
            if (!dish.photo)
              return <Slip key={dish.id} name={dish.name} width={size} />
            return dishPhotos(dish).map((photo, index) => (
              <View
                key={`${dish.id}-${index}`}
                style={{ width: size, gap: s('space1') }}
              >
                {wait ? (
                  <WaitingPhoto
                    short={size}
                    reason={wait}
                    name={dish.name}
                    style={{
                      width: size,
                      height: size,
                      borderRadius: radius.radiusPhoto,
                    }}
                  />
                ) : (
                  <Print photo={photo} size={size} />
                )}
                {someInRoll && !dish.inRoll ? (
                  <Text variant="caption" align="center">
                    {copy.meal.removeMealPhotoGoes}
                  </Text>
                ) : null}
              </View>
            ))
          })}
        </ScrollView>
        <View style={{ gap: s('space1') }}>
          <Text variant="subhead">{message}</Text>
          {inRoll ? (
            <Text variant="subhead">{copy.meal.removeMealInRoll}</Text>
          ) : null}
        </View>
      </View>
    </BottomSheet>
  )
}
