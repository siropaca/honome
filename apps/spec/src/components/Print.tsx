import { radius } from '@honome/design'
import { type SamplePhoto, samplePhotoUri } from '@honome/fixtures'
import { Image, type StyleProp, View, type ViewStyle } from 'react-native'
import { useTheme } from '../theme/theme'

/**
 * A photo filling its frame, cut at the edges where the frame is of another shape. It is
 * decoration: what holds it carries the words read out.
 */
export function PhotoFill({
  photo,
  cut = 'whole',
  style,
}: {
  readonly photo: SamplePhoto
  readonly cut?: 'whole' | 'print'
  readonly style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  return (
    <View
      style={[{ overflow: 'hidden', backgroundColor: colors.surface }, style]}
    >
      <Image
        source={{ uri: samplePhotoUri(photo, cut) }}
        resizeMode="cover"
        aria-hidden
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
