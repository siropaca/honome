import { copy } from '@honome/copy'
import { Fragment } from 'react'
import {
  Image,
  type ImageSourcePropType,
  Text as RNText,
  View,
} from 'react-native'
import Svg, {
  Defs,
  FeColorMatrix,
  Filter,
  LinearGradient,
  Rect,
  Stop,
  Image as SvgImage,
} from 'react-native-svg'
import { labels } from '../frame/labels'
import { useScreen } from '../frame/screen'
import { useStatusBarStyle } from '../frame/statusBar'
import { fontOf, useTheme } from '../theme/theme'

/** The icon, from the logo's own files (docs/design/logo): the full-color one. */
const iconDefault: ImageSourcePropType = require('../../../../docs/design/logo/app-icon.svg')

/** The gray one, whose symbol the OS colors for the tinted look and whitens for the clear one. */
const iconTinted: ImageSourcePropType = require('../../../../docs/design/logo/app-icon-tinted.svg')

/** One of iOS 26's looks of the home screen's icons. */
type IconLook = keyof typeof labels.iconLooks

/** The looks, top to bottom. */
const looks: readonly IconLook[] = ['default', 'dark', 'tinted', 'clear']

/**
 * The home screen behind each look: a wallpaper (top and bottom of a gradient), and the
 * neighboring icons, which stand for other apps in the same look.
 */
const lookGround: Record<
  IconLook,
  { readonly top: string; readonly bottom: string; readonly neighbor: string }
> = {
  default: {
    top: '#4E6E92',
    bottom: '#C98E62',
    neighbor: 'rgba(255, 255, 255, 0.55)',
  },
  dark: {
    top: '#16202C',
    bottom: '#3B2A1F',
    neighbor: 'rgba(38, 38, 42, 0.95)',
  },
  tinted: {
    top: '#0E141C',
    bottom: '#1A2533',
    neighbor: 'rgba(16, 24, 36, 0.95)',
  },
  clear: {
    top: '#6C8FB5',
    bottom: '#E0A274',
    neighbor: 'rgba(255, 255, 255, 0.2)',
  },
}

/**
 * The color the OS gives the tinted look (the person chooses it; any color will do here), as
 * 0–1 red, green and blue, and the dark ground it sets the symbol on.
 */
const lookTint = [0.61, 0.76, 0.96] as const
const tintedGround = '#0B1018'

/** Size of an icon on the home screen of a 6.1" iPhone. */
const iconSize = 62

/** Corner radius of an icon (the OS rounds it; the file is square). */
const iconRadius = Math.round(iconSize * 0.2237)

/** From the screen's sides to the first and last column of icons. */
const gridInset = 27

/** The four places in a row of an iPhone's home screen: the app's, and three neighbors. */
const slots = ['app', 'left', 'middle', 'right'] as const

/** Icons in a row on an iPhone's home screen. */
const columns = slots.length

/** A glass square, as the clear look draws an icon's ground (web only: blur behind it). */
const glass = {
  backgroundColor: 'rgba(255, 255, 255, 0.18)',
  backdropFilter: 'blur(12px) saturate(1.4)',
  boxShadow: 'inset 0 0 0 1px rgba(255, 255, 255, 0.45)',
} as const

/**
 * The gray file's light parts in one color: the color comes from the matrix, the opacity from
 * the file's lightness, so its black ground drops away and its gray symbol is left.
 * @param id - The filter's id in the page.
 * @param color - The color as 0–1 red, green and blue.
 * @param strength - How opaque the symbol's gray becomes (1: as light as it is, about 0.6).
 * @returns The filter, and the file drawn through it, at the icon's size.
 */
function GlyphOf({
  id,
  color,
  strength,
}: {
  readonly id: string
  readonly color: readonly [number, number, number]
  readonly strength: number
}) {
  const [r, g, b] = color
  // The alpha row: the file's luminance (Rec. 709), scaled by the strength.
  const alpha = `${0.2126 * strength} ${0.7152 * strength} ${0.0722 * strength} 0 0`
  return (
    <Svg
      width={iconSize}
      height={iconSize}
      viewBox="0 0 1024 1024"
      style={{ position: 'absolute', top: 0, left: 0 }}
    >
      <Defs>
        <Filter
          id={id}
          x="0"
          y="0"
          width="1024"
          height="1024"
          filterUnits="userSpaceOnUse"
        >
          <FeColorMatrix
            type="matrix"
            values={`0 0 0 0 ${r} 0 0 0 0 ${g} 0 0 0 0 ${b} ${alpha}`}
          />
        </Filter>
      </Defs>
      <SvgImage
        href={iconTinted}
        width={1024}
        height={1024}
        filter={`url(#${id})`}
      />
    </Svg>
  )
}

/**
 * The app's icon in one look, drawn from the logo's files as the OS would. Default and dark are
 * the same file (the ground is sumi already, logo/README.md). Tinted takes the gray file's
 * symbol in the person's color on a dark ground; clear takes it in white over glass.
 */
function AppIcon({ look }: { readonly look: IconLook }) {
  const box = {
    width: iconSize,
    height: iconSize,
    borderRadius: iconRadius,
    overflow: 'hidden' as const,
  }
  if (look === 'tinted')
    return (
      <View style={[box, { backgroundColor: tintedGround }]}>
        <GlyphOf id="icon-tinted" color={lookTint} strength={1.7} />
      </View>
    )
  if (look === 'clear')
    return (
      <View style={[box, glass]}>
        <GlyphOf id="icon-clear" color={[1, 1, 1]} strength={1.5} />
      </View>
    )
  return (
    <View style={box}>
      <Image
        source={iconDefault}
        style={{ width: iconSize, height: iconSize }}
      />
    </View>
  )
}

/** Words on the home screen, in the system font at the OS's fixed size, white with a shadow. */
function HomeText({
  children,
  size,
  dim = false,
}: {
  readonly children: string
  readonly size: number
  readonly dim?: boolean
}) {
  const { platform } = useTheme()
  return (
    <RNText
      allowFontScaling={false}
      numberOfLines={1}
      style={{
        ...fontOf('sans', platform),
        fontSize: size,
        lineHeight: Math.round(size * 1.3),
        color: dim ? 'rgba(255, 255, 255, 0.75)' : '#FFFFFF',
        textAlign: 'center',
        textShadowColor: 'rgba(0, 0, 0, 0.35)',
        textShadowRadius: 3,
        textShadowOffset: { width: 0, height: 1 },
      }}
    >
      {children}
    </RNText>
  )
}

/**
 * One row of the home screen in one look: the look's name, the app's icon with its name under
 * it, and the neighbors.
 */
function LookRow({
  look,
  gap,
}: {
  readonly look: IconLook
  readonly gap: number
}) {
  const ground = lookGround[look]
  return (
    <View style={{ gap: 10 }}>
      <View style={{ paddingLeft: gridInset, alignItems: 'flex-start' }}>
        <HomeText size={13} dim>
          {labels.iconLooks[look]}
        </HomeText>
      </View>
      <View style={{ flexDirection: 'row', paddingHorizontal: gridInset, gap }}>
        {slots.map((slot) => (
          <View
            key={slot}
            style={{ width: iconSize, alignItems: 'center', gap: 5 }}
          >
            {slot === 'app' ? (
              <Fragment>
                <AppIcon look={look} />
                <View style={{ width: iconSize + 16 }}>
                  <HomeText size={12}>{copy.appName}</HomeText>
                </View>
              </Fragment>
            ) : (
              <Fragment>
                <View
                  style={[
                    {
                      width: iconSize,
                      height: iconSize,
                      borderRadius: iconRadius,
                      backgroundColor: ground.neighbor,
                    },
                    look === 'clear' ? glass : null,
                  ]}
                />
                <View
                  style={{
                    width: 34,
                    height: 6,
                    marginVertical: 5,
                    borderRadius: 3,
                    backgroundColor: 'rgba(255, 255, 255, 0.45)',
                  }}
                />
              </Fragment>
            )}
          </View>
        ))}
      </View>
    </View>
  )
}

/** A wallpaper: a gradient from top to bottom. */
function Wallpaper({ look }: { readonly look: IconLook }) {
  const ground = lookGround[look]
  const id = `wall-${look}`
  return (
    <Svg style={{ position: 'absolute', inset: 0 }} width="100%" height="100%">
      <Defs>
        <LinearGradient id={id} x1="0" y1="0" x2="0" y2="1">
          <Stop offset="0" stopColor={ground.top} />
          <Stop offset="1" stopColor={ground.bottom} />
        </LinearGradient>
      </Defs>
      <Rect width="100%" height="100%" fill={`url(#${id})`} />
    </Svg>
  )
}

/**
 * A stand-in for the home screen, to see the app's icon and its name in iOS 26's four looks
 * (default, dark, tinted, clear) at once. On a phone only one look shows at a time, set for the
 * whole home screen; here each look has its row and its own wallpaper. The OS draws the status
 * bar in white over the wallpaper.
 */
export function AppIconScreen() {
  useStatusBarStyle('lightContent')
  const screen = useScreen()
  const gap = Math.max(
    0,
    (screen.width - gridInset * 2 - iconSize * columns) / (columns - 1),
  )
  return (
    <View style={{ flex: 1 }}>
      {looks.map((look, i) => (
        <View
          key={look}
          style={{
            flexGrow: 1,
            flexBasis: 0,
            paddingTop: i === 0 ? screen.top : 0,
            paddingBottom: i === looks.length - 1 ? screen.bottom : 0,
            justifyContent: 'center',
            overflow: 'hidden',
          }}
        >
          <Wallpaper look={look} />
          <LookRow look={look} gap={gap} />
        </View>
      ))}
    </View>
  )
}
