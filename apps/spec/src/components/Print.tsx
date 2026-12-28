import { photo as photoRatio, radius } from '@honome/design'
import { type SamplePhoto, samplePhotoUri } from '@honome/fixtures'
import { Image, type StyleProp, View, type ViewStyle } from 'react-native'
import { useTheme } from '../theme/theme'

/** Source matching the proportions of a photo in the mock. */
export function photoAddress(
  photo: SamplePhoto,
  cut: 'whole' | 'print',
  aspectRatio: number,
): string {
  const uri = samplePhotoUri(photo, cut)
  return cut === 'whole' && aspectRatio !== photoRatio.photoCapture
    ? uri.replace('h=1200', `h=${Math.round(900 / aspectRatio)}`)
    : uri
}

/**
 * A photo filling its frame, cut at the edges where the frame is of another shape. It is
 * decoration.
 */
export function PhotoFill({
  photo,
  cut = 'whole',
  aspectRatio = photoRatio.photoCapture,
  style,
}: {
  readonly photo: SamplePhoto
  readonly cut?: 'whole' | 'print'
  readonly aspectRatio?: number
  readonly style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  return (
    <View
      style={[{ overflow: 'hidden', backgroundColor: colors.surface }, style]}
    >
      <Image
        source={{ uri: photoAddress(photo, cut, aspectRatio) }}
        resizeMode="cover"
        style={{ width: '100%', height: '100%' }}
      />
    </View>
  )
}

/** A square print of a photo (the strip, the pages of a meal). */
export function Print({
  photo,
  size,
}: {
  readonly photo: SamplePhoto
  readonly size: number
}) {
  return (
    <PhotoFill
      photo={photo}
      cut="print"
      style={{ width: size, height: size, borderRadius: radius.radiusPhoto }}
    />
  )
}
