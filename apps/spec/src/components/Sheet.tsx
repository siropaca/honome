import { copy } from '@honome/copy'
import { screenMargin } from '@honome/design'
import type { ReactNode } from 'react'
import { ScrollView, View } from 'react-native'
import { contentWidth, useScreen } from '../frame/screen'
import { useSpace, useTheme } from '../theme/theme'
import { useFocusOnOpen } from './Behind'
import { useReadableWidth } from './measure'
import { BandButtons, navInset, navRowHeight } from './NavButtons'
import { PaperGrain } from './PaperGrain'
import { RoundButton } from './RoundButton'

/** How far below the top safe area a sheet starts, as iOS leaves the page behind peeking out. */
const sheetGap = 10

/** Corner of a sheet, as iOS 26 rounds it. */
const sheetRadius = 34

/**
 * A card that rises from the bottom over the page (下から上がるカード), with × at its top right
 * (patterns.md "戻る・閉じる"). It is paper, with the page dimmed behind it. On the iPhone Duo
 * opened like a book it is not floated: it is laid as the right page, and × stands at the top
 * of the side band (layouts.md "本の形"); closed, × also moves to the band. It is a modal
 * dialog: focus goes into it as it opens, and the page under it is kept out of reach by the
 * screen that opens it (Behind).
 */
export function CardSheet({
  label,
  closeLabel = copy.nav.close,
  onClose,
  children,
}: {
  /** What the card is, as read out (its title). */
  readonly label?: string
  readonly closeLabel?: string
  readonly onClose?: () => void
  readonly children: ReactNode
}) {
  const sheet = useFocusOnOpen()
  const screen = useScreen()
  const { colors } = useTheme()
  const s = useSpace()
  const readable = useReadableWidth()
  const book = screen.fold?.axis === 'vertical'
  const content = contentWidth(screen)
  const close = (
    <RoundButton icon="close" label={closeLabel} onPress={onClose} />
  )
  const frame = book
    ? {
        top: 0,
        bottom: 0,
        left: (screen.fold?.start ?? 0) + (screen.fold?.width ?? 0),
        width: content - (screen.fold?.start ?? 0) - (screen.fold?.width ?? 0),
        borderRadius: 0,
      }
    : {
        top: screen.top + sheetGap,
        bottom: 0,
        left: 0,
        width: content,
        borderRadius: sheetRadius,
      }
  const topRoom = screen.band ? screen.top + s('space4') : navRowHeight + 8
  return (
    <>
      {book ? null : (
        <View
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            width: screen.width,
            height: screen.height,
            backgroundColor: 'rgba(0, 0, 0, 0.22)',
            zIndex: 30,
          }}
        />
      )}
      <View
        ref={sheet}
        accessibilityViewIsModal
        role="dialog"
        aria-modal
        aria-label={label}
        tabIndex={-1}
        style={{
          position: 'absolute',
          outlineWidth: 0,
          ...frame,
          borderBottomLeftRadius: 0,
          borderBottomRightRadius: 0,
          overflow: 'hidden',
          backgroundColor: colors.paper,
          boxShadow: book ? undefined : '0 -2px 18px rgba(0, 0, 0, 0.10)',
          zIndex: 31,
        }}
      >
        <PaperGrain />
        <ScrollView
          style={{ flex: 1 }}
          contentContainerStyle={{
            paddingTop: topRoom,
            paddingHorizontal: screenMargin,
            paddingBottom: Math.max(screen.bottom, 12) + s('space8'),
            alignItems: 'center',
          }}
          showsVerticalScrollIndicator={false}
        >
          <View style={{ width: '100%', maxWidth: readable }}>{children}</View>
        </ScrollView>
        {screen.band ? null : (
          <View
            style={{
              position: 'absolute',
              top: (navRowHeight - 44) / 2 + 4,
              right: navInset,
            }}
          >
            {close}
          </View>
        )}
      </View>
      {screen.band ? (
        <View
          pointerEvents="box-none"
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            width: screen.width,
            height: screen.height,
            zIndex: 32,
          }}
        >
          <BandButtons>{close}</BandButtons>
        </View>
      ) : null}
    </>
  )
}
