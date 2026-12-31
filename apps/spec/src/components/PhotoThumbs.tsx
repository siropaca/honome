import { radius } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { Pressable, View } from 'react-native'
import { useTheme } from '../theme/theme'
import { PhotoFill } from './Print'
import { Text } from './Text'

/** Side of a small photo, which is also the place that takes a press (HIG: 44pt). */
export const thumbSize = 44

/** Between small photos, room for the frame of the one shown. */
export const thumbGap = 7

/** At most this many stand in the row; the last of them then tells how many more there are. */
const mostThumbs = 4

/** The frame around the photo shown, over a photo and on the paper. */
const frameOnPhoto = '0 0 0 2.5px #FFFFFF, 0 0 0 4px rgba(22, 19, 15, 0.55)'
const edgeOnPhoto = '0 0 0 1px rgba(255, 255, 255, 0.65)'

/**
 * The photos of a dish of two or more, small and in a row: pressed, a photo takes the place of the
 * large one. Nothing is swiped here, since a swipe over the photo goes back a page (作り手の指摘、
 * 2026-12-30). Those that do not fit are counted on the last one (+6), which opens the large view
 * with all of them.
 */
export function PhotoThumbs({
  photos,
  shown,
  onPhoto = false,
  all = false,
  onChoose,
  onMore,
}: {
  readonly photos: readonly SamplePhoto[]
  /** Which one is shown large, counted from 0. */
  readonly shown: number
  /** They stand over a photo, not on the paper. */
  readonly onPhoto?: boolean
  /** Every one of them, however many there are. */
  readonly all?: boolean
  readonly onChoose: (index: number) => void
  /** Opens the large view at the first of those that do not fit. */
  readonly onMore?: (index: number) => void
}) {
  const { colors } = useTheme()
  const cut = !all && photos.length > mostThumbs
  const seen = cut ? mostThumbs - 1 : photos.length
  const frame = onPhoto
    ? frameOnPhoto
    : `0 0 0 1.5px ${colors.paper}, 0 0 0 3.5px ${colors.ink}`
  const look = (chosen: boolean) => ({
    width: thumbSize,
    height: thumbSize,
    borderRadius: radius.radiusPhoto,
    boxShadow: chosen ? frame : onPhoto ? edgeOnPhoto : undefined,
  })
  // Seen in the large view, one of those that do not fit stands in the last place.
  const last = Math.max(seen, shown)
  return (
    <View style={{ flexDirection: 'row', gap: thumbGap }}>
      {photos.slice(0, seen).map((photo, index) => (
        <Pressable
          // The same photo may be there twice, and its place is what is pressed.
          key={index}
          testID={`photo-thumb-${index + 1}`}
          onPress={() => onChoose(index)}
          style={look(index === shown)}
        >
          <PhotoFill
            photo={photo}
            cut="print"
            style={{ flex: 1, borderRadius: radius.radiusPhoto }}
          />
        </Pressable>
      ))}
      {cut ? (
        <Pressable
          testID="photo-thumb-more"
          onPress={() => onMore?.(last)}
          style={look(shown >= seen)}
        >
          <PhotoFill
            photo={photos[last] as SamplePhoto}
            cut="print"
            style={{ flex: 1, borderRadius: radius.radiusPhoto }}
          />
          <View
            pointerEvents="none"
            style={{
              position: 'absolute',
              inset: 0,
              borderRadius: radius.radiusPhoto,
              alignItems: 'center',
              justifyContent: 'center',
              backgroundColor: 'rgba(0, 0, 0, 0.52)',
            }}
          >
            <Text
              variant="subhead"
              maxScale={1.2}
              style={{ color: '#FFFFFF', fontWeight: '600' }}
            >
              {`+${photos.length - seen}`}
            </Text>
          </View>
        </Pressable>
      ) : null}
    </View>
  )
}
