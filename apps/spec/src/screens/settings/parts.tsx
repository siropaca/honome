import { copy } from '@honome/copy'
import { line, screenMargin, textStyles } from '@honome/design'
import type { ReactNode } from 'react'
import { Pressable, ScrollView, View } from 'react-native'
import { EmailText } from '../../components/EmailText'
import { GoogleBadge } from '../../components/Google'
import { Icon } from '../../components/Icon'
import { useReadableWidth } from '../../components/measure'
import { navRowHeight } from '../../components/NavButtons'
import { SelectionRibbon } from '../../components/Ribbon'
import { SectionHeading } from '../../components/Rule'
import { Text } from '../../components/Text'
import { Toggle } from '../../components/Toggle'
import { type Span, useScreen } from '../../frame/screen'
import { tokenScale } from '../../theme/textSize'
import { useSpace, useTheme } from '../../theme/theme'

/** Least height of a row of 設定. */
const rowMinHeight = 52

/** From this text size on, a row's value goes under its name instead of beside it. */
const stackedScale = 1.3

/**
 * Whether the text is large enough that a row's value goes under its name.
 * @returns True at the larger text sizes.
 */
export function useStackedRows(): boolean {
  const { textSize } = useTheme()
  return tokenScale(textStyles.body, textSize) >= stackedScale
}

/**
 * A page of 設定: its large title and its sections, scrolling, on the given page of the screen.
 * The round buttons are placed by the screen (at the top, or in the side band).
 */
export function SettingsPage({
  span,
  title,
  topRow,
  bottomSpace,
  children,
}: {
  readonly span: Span
  readonly title: string
  /** Whether the row of round buttons is at the top of this page (not in the side band). */
  readonly topRow: boolean
  /** Room left at the bottom for the bars. */
  readonly bottomSpace: number
  readonly children: ReactNode
}) {
  const screen = useScreen()
  const s = useSpace()
  const readable = useReadableWidth()
  return (
    <ScrollView
      style={{
        position: 'absolute',
        top: 0,
        bottom: 0,
        left: span.left,
        width: span.width,
      }}
      contentContainerStyle={{
        paddingTop: screen.top + (topRow ? navRowHeight : 0) + s('space4'),
        paddingHorizontal: screenMargin,
        paddingBottom: bottomSpace,
        alignItems: 'center',
      }}
      showsVerticalScrollIndicator={false}
    >
      <View style={{ width: '100%', maxWidth: readable, gap: s('space6') }}>
        <Text variant="titleLarge">{title}</Text>
        {children}
      </View>
    </ScrollView>
  )
}

/** A section of 設定: its heading over the ink rule, and its rows. */
export function SettingsGroup({
  title,
  children,
}: {
  readonly title?: string
  readonly children: ReactNode
}) {
  return (
    <View>
      {title ? <SectionHeading title={title} /> : null}
      {children}
    </View>
  )
}

/**
 * An account: Google's G on its white disc, a caption (「Google でログイン中」) and the address,
 * written out in full so a wrong account is seen; a long one breaks before its @ first. At the
 * larger text sizes the G and the caption take the top row and the address the whole width
 * under them, so it does not break into a narrow column.
 */
export function AccountLine({
  email,
  caption = copy.account.google,
  part = false,
}: {
  readonly email: string
  /** Over the address: how it signs in, or whose account it is. */
  readonly caption?: string
  /** Part of a row that reads it out itself. */
  readonly part?: boolean
}) {
  const s = useSpace()
  const stacked = useStackedRows()
  const captionText = (
    <Text variant="footnote" color="inkSecondary">
      {caption}
    </Text>
  )
  const address = <EmailText variant="body" email={email} />
  return (
    <View
      style={
        stacked
          ? { flex: part ? 1 : undefined, gap: s('space2') }
          : {
              flex: part ? 1 : undefined,
              flexDirection: 'row',
              alignItems: 'center',
              gap: s('space3'),
            }
      }
    >
      {stacked ? (
        <>
          <View
            style={{
              flexDirection: 'row',
              alignItems: 'center',
              gap: s('space2'),
            }}
          >
            <GoogleBadge size={32} />
            <View style={{ flex: 1 }}>{captionText}</View>
          </View>
          {address}
        </>
      ) : (
        <>
          <GoogleBadge size={44} />
          <View style={{ flex: 1, gap: 2 }}>
            {captionText}
            {address}
          </View>
        </>
      )}
    </View>
  )
}

/** A row of 設定 that opens a page: its name and the chevron, or on a book the ribbon. */
export function PageRow({
  label,
  selected = false,
  onPress,
}: {
  readonly label: string
  readonly selected?: boolean
  readonly onPress?: () => void
}) {
  return (
    <OpeningRow selected={selected} onPress={onPress}>
      <Text variant="body" style={{ flex: 1 }}>
        {label}
      </Text>
    </OpeningRow>
  )
}

/** A row of 設定 that is on or off, pressed anywhere, with what it does under it. */
export function ToggleRow({
  label,
  note,
  value,
  onChange,
}: {
  readonly label: string
  readonly note: string
  readonly value: boolean
  readonly onChange: (value: boolean) => void
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <View style={{ gap: s('space3') }}>
      <Pressable
        role="switch"
        onPress={() => onChange(!value)}
        style={{
          minHeight: rowMinHeight,
          paddingVertical: s('space3'),
          flexDirection: 'row',
          alignItems: 'center',
          gap: s('space3'),
          borderBottomWidth: line.hairline,
          borderBottomColor: colors.rule,
        }}
      >
        <Text variant="body" style={{ flex: 1 }}>
          {label}
        </Text>
        <Toggle value={value} />
      </Pressable>
      <Text variant="footnote" color="inkSecondary">
        {note}
      </Text>
    </View>
  )
}

/** The hairline, the press and the chevron or the ribbon that rows of 設定 share. */
function OpeningRow({
  selected,
  onPress,
  children,
}: {
  readonly selected: boolean
  readonly onPress?: () => void
  readonly children: ReactNode
}) {
  const { colors } = useTheme()
  const s = useSpace()
  return (
    <View
      style={{
        borderBottomWidth: line.hairline,
        borderBottomColor: colors.rule,
      }}
    >
      <Pressable
        role="button"
        onPress={onPress}
        disabled={selected}
        style={({ pressed }) => ({
          minHeight: rowMinHeight,
          paddingVertical: s('space3'),
          flexDirection: 'row',
          alignItems: 'center',
          gap: s('space3'),
          opacity: pressed ? 0.6 : 1,
        })}
      >
        {children}
        {selected ? null : (
          <Icon name="forward" size={18} color="inkSecondary" />
        )}
      </Pressable>
      {selected ? <SelectionRibbon /> : null}
    </View>
  )
}

/**
 * The row of 設定 that opens アカウント: the account itself (Google's G, 「Google でログイン中」
 * and the address) with the chevron, as the account sits at the head of iOS's own settings. Its
 * title of the page it opens is アカウント. On the left page
 * of a book, where アカウント is already open on the right, it carries the ribbon and no
 * chevron, as a list beside its page does.
 */
export function AccountRow({
  email,
  selected = false,
  onPress,
}: {
  readonly email: string
  readonly selected?: boolean
  readonly onPress?: () => void
}) {
  return (
    <OpeningRow selected={selected} onPress={onPress}>
      <AccountLine email={email} part />
    </OpeningRow>
  )
}
