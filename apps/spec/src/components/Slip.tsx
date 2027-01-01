import {
  breakName,
  emWidth,
  type FittedName,
  fitName,
  line,
  radius,
  screenMargin,
  space,
  textStyles,
} from '@honome/design'
import { Text as RNText, View } from 'react-native'
import { tokenScale } from '../theme/textSize'
import { fontOf, useTheme } from '../theme/theme'
import { NoKindMark } from './Icon'
import { Text } from './Text'

/** At this size and below, the mark stands for the name, which could not be read. */
const markSlipMax = 60

/** The mark of a small slip against its side, and the thickness of its frame. */
const framedMarkRatio = 0.62
const frameLine = 1

/** Width divided by height where a square slip fills the width of a page, to compare (?slip=both). */
export const slipPageRatio = 1

/** Leading of the name (direction.md "写真のない品の札"). */
const nameLeading = 1.42

/** The name never shrinks below this. */
const nameSmallest = 9

/** A slip lower than this has no room for a line of the name. */
const nameRoomLeast = 24

/**
 * The largest size at which a name fits, and its lines. Breaks between phrases come first, then
 * smaller letters, as fitName does in a box of any height.
 * @param name - The name.
 * @param room - Where it goes.
 * @param base - Preferred font size.
 * @param least - Smallest font size allowed.
 * @param most - Lines allowed.
 * @returns Lines and size, cut with an ellipsis when nothing fits.
 */
function fitRoom(
  name: string,
  room: { readonly width: number; readonly height: number },
  base: number,
  least: number,
  most: number,
): FittedName {
  const linesAt = (size: number) =>
    Math.max(1, Math.min(most, Math.floor(room.height / (size * nameLeading))))
  for (const strict of [true, false])
    for (let size = base; size >= least; size -= 0.5) {
      const lines = breakName(name, room.width / size, strict)
      if (lines && lines.length <= linesAt(size))
        return { lines, fontSize: size, truncated: false }
    }
  return fitName(name, room.width, least, least, linesAt(least))
}

/**
 * What stands in the place of the photo of a dish recorded by its name alone, in the very size of
 * the photo: the name in mincho in the middle, broken by Japanese rules and shrunk before it is
 * cut (direction.md "写真のない品の札"). Small ones show a dish under its lid in a thin frame, on
 * paper of their own, as they lie over photos in the strip.
 */
export function Slip({
  name,
  width,
  height = width,
  footed = 0,
  bleed = false,
  covered = false,
}: {
  readonly name?: string
  readonly width: number
  readonly height?: number
  /** How much of its foot something stands on: the name keeps clear of it. */
  readonly footed?: number
  /** It fills the page or meets the slips beside it: no rounded corners and no edge of its own. */
  readonly bleed?: boolean
  /** In a stack, under another: in ink its edge would read as a bracket, so it is in pencil. */
  readonly covered?: boolean
}) {
  const { colors, platform, textSize } = useTheme()
  const side = Math.min(width, height)
  const middle = {
    width,
    height,
    borderRadius: bleed ? 0 : radius.radiusPhoto,
    alignItems: 'center',
    justifyContent: 'center',
    overflow: 'hidden',
  } as const
  if (width <= markSlipMax)
    return (
      <View
        style={[
          middle,
          {
            borderWidth: covered ? line.hairline : frameLine,
            borderColor: covered ? colors.inkPlaceholder : colors.ink,
            backgroundColor: colors.paper,
          },
        ]}
      >
        {covered ? null : (
          <NoKindMark size={Math.round(side * framedMarkRatio)} />
        )}
      </View>
    )
  const pad = Math.max(space.space2, Math.round(side * 0.08))
  const foot = Math.max(pad, footed)
  const room = {
    width: width - Math.round(side * 0.1) * 2,
    height: height - pad - foot,
  }
  const face = [
    middle,
    {
      backgroundColor: colors.surface,
      borderWidth: bleed ? 0 : line.hairline,
      borderColor: colors.rule,
      paddingTop: pad,
      paddingBottom: foot,
    },
  ]
  if (!name || room.height < nameRoomLeast) return <View style={face} />
  // Up to the title of a page: larger, the slip reads as a signboard.
  const largest = textStyles.titleLarge.size
  const base = Math.min(
    largest,
    Math.max(nameSmallest, Math.round(side * 0.15)) *
      tokenScale(textStyles.name, textSize),
    room.height / nameLeading,
  )
  const least = Math.max(nameSmallest, Math.min(side * 0.082, base * 0.75))
  const fit = fitRoom(name, room, base, least, side < 100 ? 3 : 4)
  return (
    <View style={face}>
      <RNText
        allowFontScaling={false}
        style={{
          ...fontOf('mincho', platform),
          fontSize: fit.fontSize,
          lineHeight: fit.fontSize * nameLeading,
          color: colors.ink,
          textAlign: 'center',
        }}
      >
        {fit.lines.join('\n')}
      </RNText>
    </View>
  )
}

/** The name on a band: a step under the place of the meal, and over the name under a photo. */
const bandName = textStyles.title

/** Paper over and under the name on a band, at the least. */
const bandPad = space.space8

/**
 * How high a band is at the least: room for the mark of the kind behind the name (stage 9), at the
 * 80% of a slip's side it has on every other (direction.md "写真のない品の札"). Lower, the mark is
 * no larger than the name and its telling parts are lost behind the letters.
 */
const bandLeast = 180

/** A last line shorter than this, against the longest one, is a leftover. */
const leastLastLine = 0.4

/**
 * The lines of a name on a band: between phrases where they fit, and one line more rather than a
 * word left alone on the last.
 * @param name - The name.
 * @param perLine - Line width in em.
 * @returns Lines, top to bottom.
 */
function bandLines(name: string, perLine: number): readonly string[] {
  const strict = breakName(name, perLine, true) !== undefined
  const lines = breakName(name, perLine, strict) ?? [name]
  const even = (among: readonly string[]) =>
    emWidth(among.at(-1) ?? '') >=
    Math.max(...among.map(emWidth)) * leastLastLine
  if (lines.length < 2 || even(lines)) return lines
  for (let limit = perLine - 0.5; limit > perLine / 2; limit -= 0.5) {
    const more = breakName(name, limit, strict)
    if (!more || more.length > lines.length + 1) break
    if (even(more)) return more
  }
  return lines
}

/**
 * The slip of a page's own width, where its name is written nowhere else: as high as the mark of
 * the kind needs, and higher for a name of many lines, which is never cut nor shrunk here, since
 * this is where it can always be read whole.
 */
export function SlipBand({
  name,
  width,
}: {
  readonly name: string
  readonly width: number
}) {
  const { colors, textSize } = useTheme()
  const size = bandName.size * tokenScale(bandName, textSize)
  return (
    <View
      style={{
        width,
        minHeight: bandLeast,
        justifyContent: 'center',
        paddingHorizontal: screenMargin,
        paddingVertical: bandPad,
        backgroundColor: colors.surface,
      }}
    >
      <Text variant={bandName} align="center">
        {bandLines(name, (width - screenMargin * 2) / size).join('\n')}
      </Text>
    </View>
  )
}
