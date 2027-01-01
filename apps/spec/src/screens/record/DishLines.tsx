import { copy } from '@honome/copy'
import { daysText, space, textStyles } from '@honome/design'
import { feelingLabel } from '@honome/domain'
import { useRef } from 'react'
import { Pressable, View, type ViewInstance } from 'react-native'
import type { FeelingAnswer } from '../../components/FeelingStamps'
import { Icon } from '../../components/Icon'
import { Menu, type MenuItem } from '../../components/Menu'
import { OsAlert } from '../../components/OsAlert'
import { Overlay } from '../../components/Overlay'
import { roundButtonSize } from '../../components/RoundButton'
import { Text } from '../../components/Text'
import { bookPages } from '../../frame/pages'
import { contentWidth, useScreen } from '../../frame/screen'
import { isJoined, takeApartInPlace } from '../../mock/arrange'
import { dishPhotos } from '../../mock/dishEdit'
import {
  closeFeeling,
  type Dish,
  type Meal,
  mealKey,
  removeDish,
  sendWritten,
  updateRecords,
  useRecords,
  writeDish,
} from '../../mock/records'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'
import { FeelingPanel } from './FeelingPanel'

/** How long a chosen word is seen filled before the panel closes by itself. */
const chosenMs = 260

/** Opens the shared editing card, optionally with its name field focused. */
export function editDish(id: string, writing?: 'name'): void {
  updateRecords({
    dishMenu: null,
    feelingOpen: null,
    editing: id,
    cardStart: writing ? { writing } : undefined,
  })
}

/** The same OS confirmation over the meal's sheet or its review page. */
export function DishRemovalAlert({
  dish,
  meal,
  reviewing = false,
}: {
  readonly dish: Dish
  readonly meal: Meal
  readonly reviewing?: boolean
}) {
  const screen = useScreen()
  const page = bookPages(screen)?.right ?? {
    left: 0,
    width: contentWidth(screen),
  }
  const losesMealMemo = meal.dishes.length === 1 && Boolean(meal.memo)
  const photos = dishPhotos(dish).length
  const { meal: words } = copy
  const [note, memoNote] =
    photos === 0
      ? [words.removeNoteNoPhoto, words.removeMemoNoteNoPhoto]
      : dish.inRoll
        ? [words.removeNoteInRoll, words.removeMemoNoteInRoll]
        : [words.removeNote, words.removeMemoNote]
  const lost = losesMealMemo ? memoNote : note
  const parts = dish.pairing?.parts ?? []
  const message = parts.some(({ photo }) => !photo)
    ? `${words.removeJoinedBefore}${parts.length}${words.removeJoinedAfter}${lost}`
    : photos > 1
      ? `${copy.meal.removePhotosBefore}${photos}${copy.meal.removePhotosAfter}${lost}`
      : lost
  return (
    <OsAlert
      title={copy.meal.removeAsk}
      message={message}
      page={page}
      actions={[
        {
          label: copy.meal.removeNo,
          onPress: () => updateRecords({ removing: null }),
        },
        {
          label: copy.meal.removeYes,
          destructive: true,
          onPress: () => removeDish(dish.id, reviewing),
        },
      ]}
    />
  )
}

/** The menu aligned with the dish name, or with the timestamp in the stage 2 patterns. */
export function DishMenu({
  dish,
  removable = false,
  legacy = false,
  enabled = true,
  edge = false,
  drop = 0,
}: {
  readonly dish: Dish
  readonly removable?: boolean
  readonly legacy?: boolean
  readonly enabled?: boolean
  /** Puts the dots on the page margin. In two columns they stay inside, clear of the next name. */
  readonly edge?: boolean
  /** How far the first line of a larger name moves the dots down. */
  readonly drop?: number
}) {
  const { dishMenu, meal, past } = useRecords()
  const page = bookPages(useScreen())?.right
  const button = useRef<ViewInstance>(null)
  const items: MenuItem[] = []
  if (!legacy)
    items.push({
      label: copy.dish.edit,
      icon: 'edit',
      testID: 'menu-edit',
      onPress: () => editDish(dish.id),
    })
  const own = [meal, ...past].find((item) =>
    item?.dishes.some(({ id }) => id === dish.id),
  )
  if (!legacy && own && own.dishes.length > 1)
    items.push({
      label: copy.arrange.withOthers,
      icon: 'merge',
      testID: 'menu-with-others',
      onPress: () =>
        updateRecords({
          dishMenu: null,
          arranging: { mealId: mealKey(own), chosen: [dish.id] },
        }),
    })
  if (!legacy && own && isJoined(dish))
    items.push({
      label: copy.arrange.apart,
      icon: 'split',
      testID: 'menu-apart',
      onPress: () => {
        updateRecords({ dishMenu: null })
        takeApartInPlace(dish.id)
      },
    })
  if (removable)
    items.push({
      label: copy.meal.remove,
      icon: 'exclude',
      testID: 'menu-remove',
      destructive: true,
      onPress: () => updateRecords({ dishMenu: null, removing: dish.id }),
    })
  return (
    <>
      <Pressable
        role="button"
        ref={button}
        testID={`dish-menu-${dish.id}`}
        onPress={() => updateRecords({ dishMenu: dish.id })}
        style={({ pressed }) => ({
          width: roundButtonSize,
          height: roundButtonSize,
          marginRight: legacy ? -12 : undefined,
          marginTop: legacy ? -4 : drop,
          marginBottom: legacy ? -4 : undefined,
          alignItems: legacy ? 'center' : 'flex-end',
          justifyContent: 'center',
          opacity: pressed ? 0.6 : 1,
        })}
      >
        <View
          pointerEvents="none"
          style={{ marginRight: legacy ? 0 : edge ? -3 : space.space2 }}
        >
          <Icon name="more" size={20} color="inkSecondary" />
        </View>
      </Pressable>
      {enabled && dishMenu === dish.id ? (
        <Overlay>
          <Menu
            items={items}
            from={button}
            span={page}
            onClose={() => updateRecords({ dishMenu: null })}
          />
        </Overlay>
      ) : null}
    </>
  )
}

/** Shared name, menu and feeling under a photo on the meal sheet and its page, which adds the memo. */
export function DishLines({
  dish,
  reviewing = false,
  removable = false,
  named = false,
}: {
  readonly dish: Dish
  readonly reviewing?: boolean
  readonly removable?: boolean
  /** Its name is on the slip over this: what comes next takes the line of the name, beside 「…」. */
  readonly named?: boolean
}) {
  const { feelingOpen, open } = useRecords()
  const enabled = !reviewing || open === null
  const s = useSpace()
  const { textSize } = useTheme()
  const line = useRef<ViewInstance>(null)
  const nameInset = s('space5') / 2
  const nameStyle = reviewing ? daysText.dishTitle : textStyles.name
  const nameLine = nameStyle.lineHeight * tokenScale(nameStyle, textSize)
  const word = dish.feeling && feelingLabel[dish.feeling]
  /**
   * Keeps the choice and lets the filled words show for a beat. One taken away leaves the panel
   * open: what was there is seen to be gone, and a press puts it back.
   */
  function choose(answer: FeelingAnswer): void {
    writeDish(dish.id, answer)
    sendWritten(dish.id)
    if (answer.feeling || answer.declined)
      setTimeout(() => closeFeeling(dish.id), chosenMs)
  }
  const beside = !named ? 'name' : reviewing && dish.memo ? 'memo' : 'feeling'
  const memoInset = Math.max(
    0,
    (roundButtonSize -
      textStyles.subhead.lineHeight *
        tokenScale(textStyles.subhead, textSize)) /
      2,
  )
  const feelingLine = (
    <Pressable
      role="button"
      ref={line}
      // Only the words take the tap, not the whole line.
      {...({ dataSet: { feelingOf: dish.id } } as object)}
      onPress={() => updateRecords({ feelingOpen: dish.id })}
      style={({ pressed }) => ({
        minHeight: roundButtonSize,
        // Beside 「…」 it stands in the middle of the line, as the dots do.
        paddingTop: beside === 'feeling' ? 0 : s('space1'),
        flexDirection: 'row',
        alignSelf: 'flex-start',
        alignItems: beside === 'feeling' ? 'center' : 'flex-start',
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <View
        style={{
          // The same height for both words, so that they stand on one line side by side.
          height:
            textStyles.nameSmall.lineHeight *
            tokenScale(textStyles.nameSmall, textSize),
          flexDirection: 'row',
          alignItems: 'center',
          gap: 3,
        }}
      >
        <Text
          // 付けない is an answer too: in the words' own face, only lighter.
          variant={word || dish.declined ? 'nameSmall' : 'footnote'}
          color={word ? 'ink' : 'inkSecondary'}
        >
          {word ??
            (dish.declined ? copy.dish.feelingDecline : copy.dish.feelingAdd)}
        </Text>
        <Icon name="down" size={12} color="inkSecondary" />
      </View>
    </Pressable>
  )
  const nameLines = (
    <Pressable
      role="button"
      testID={`dish-name-${dish.id}`}
      // Only a dish without a name opens here. One with a name is edited from its menu.
      disabled={Boolean(dish.name)}
      onPress={() => editDish(dish.id, 'name')}
      style={({ pressed }) => ({
        // Only the words take the press, not the room beside them.
        alignSelf: 'flex-start',
        maxWidth: '100%',
        minHeight: roundButtonSize,
        justifyContent: 'flex-start',
        paddingVertical: nameInset,
        opacity: pressed ? 0.6 : 1,
      })}
    >
      <Text
        variant={reviewing ? daysText.dishTitle : 'name'}
        numberOfLines={reviewing ? undefined : 2}
        color={dish.name ? 'ink' : 'inkPlaceholder'}
        style={{ fontWeight: '600' }}
      >
        {dish.name || copy.dish.unnamed}
      </Text>
    </Pressable>
  )
  return (
    <>
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'flex-start',
          gap: s('space1'),
        }}
      >
        <View style={{ flex: 1, minWidth: 0 }}>
          {beside === 'name' ? nameLines : null}
          {beside === 'memo' ? (
            <Text
              variant="subhead"
              style={{
                paddingTop: memoInset,
                paddingBottom: s('space2'),
              }}
            >
              {dish.memo}
            </Text>
          ) : null}
          {beside === 'feeling' ? feelingLine : null}
        </View>
        {!reviewing && dish.sync === 'waiting' ? (
          <Text
            variant="caption2"
            color="inkSecondary"
            style={{ alignSelf: 'center' }}
          >
            {copy.meal.unsent}
          </Text>
        ) : null}
        <DishMenu
          dish={dish}
          removable={removable}
          enabled={enabled}
          edge={reviewing}
          drop={
            beside === 'name'
              ? Math.max(0, nameInset + nameLine / 2 - roundButtonSize / 2)
              : 0
          }
        />
      </View>
      {/* In the order of the card that edits them: the name, the memo, the 好み. */}
      {reviewing && dish.memo && beside !== 'memo' ? (
        <Text variant="subhead" style={{ marginBottom: s('space2') }}>
          {dish.memo}
        </Text>
      ) : null}
      {beside === 'feeling' ? null : feelingLine}
      {enabled && feelingOpen === dish.id ? (
        <Overlay>
          <FeelingPanel dish={dish} line={line} onChoose={choose} />
        </Overlay>
      ) : null}
    </>
  )
}
