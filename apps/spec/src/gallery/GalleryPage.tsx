import { useRouter } from 'expo-router'
import { useMemo } from 'react'
import {
  Platform,
  Pressable,
  ScrollView,
  useWindowDimensions,
  View,
} from 'react-native'
import { devices } from '../frame/devices'
import { labels } from '../frame/labels'
import { settingsFromQuery } from '../frame/settings'
import { ToolText } from '../frame/ToolText'
import { useTheme } from '../theme/theme'
import { type Shot, stagePatterns } from './patterns'

/** Scale of the tiles on a wide window. */
const tileScale = 0.42

/** Gap between the tiles and around them. */
const gap = 16

/**
 * The URL a tile opens in its frame: the pattern's own, with the paper and the text size fixed
 * as the shooter takes them (the light paper and the default size unless the pattern says
 * otherwise), so a tile does not follow the OS of the browser it is looked at in.
 * @param shot - The pattern.
 * @returns The URL.
 */
function tileUrl(shot: Shot): string {
  const [pathname = '/', search = ''] = shot.path.split('?')
  const q = new URLSearchParams(search)
  if (!q.has('theme')) q.set('theme', shot.theme ?? 'light')
  if (!q.has('text')) q.set('text', 'l')
  return `${pathname}?${q.toString()}`
}

/**
 * Opens a pattern in place of the gallery, as a new page, so the mock reads its settings from
 * the pattern's URL.
 * @param path - The pattern's path.
 */
function openPattern(path: string): void {
  if (Platform.OS === 'web') window.location.assign(path)
}

/**
 * One pattern: the screen as the shooter takes it (the app in a frame of the device's size,
 * scaled down), its caption and its id. Pressing it opens the pattern.
 * @returns The tile.
 */
function Tile({
  shot,
  scale,
}: {
  readonly shot: Shot
  readonly scale: number
}) {
  const { colors } = useTheme()
  const model = devices[settingsFromQuery(shot.path.split('?')[1] ?? '').device]
  const width = model.width * scale
  const height = model.height * scale
  return (
    <Pressable onPress={() => openPattern(shot.path)} style={{ width, gap: 6 }}>
      <View
        style={{
          width,
          height,
          borderRadius: model.radius * scale,
          overflow: 'hidden',
          boxShadow:
            '0 0 0 1px rgba(22,19,15,0.12), 0 8px 20px rgba(22,19,15,0.12)',
        }}
      >
        <iframe
          title={shot.id}
          src={tileUrl(shot)}
          loading="lazy"
          tabIndex={-1}
          style={{
            // Out of the tile's flex column, which would squeeze it to the scaled height.
            position: 'absolute',
            left: 0,
            top: 0,
            width: model.width,
            height: model.height,
            border: 0,
            transform: `scale(${scale})`,
            transformOrigin: '0 0',
            pointerEvents: 'none',
          }}
        />
      </View>
      <ToolText color={colors.ink} size={12}>
        {shot.caption}
      </ToolText>
      <ToolText color={colors.inkSecondary} size={11}>
        {shot.tags.length > 0
          ? `${shot.id} · ${shot.tags.join(' · ')}`
          : shot.id}
      </ToolText>
    </Pressable>
  )
}

/**
 * The gallery: every pattern of every stage, from the stages' stage.json, the latest stage
 * first, in their groups. On web only (the tiles are frames of the mock's own pages).
 */
export function GalleryPage() {
  const { colors, appearance } = useTheme()
  const router = useRouter()
  const win = useWindowDimensions()
  const stages = useMemo(stagePatterns, [])
  // Two iPhone tiles side by side on a phone.
  const scale = Math.min(
    tileScale,
    (win.width - gap * 3) / 2 / devices.phone.width,
  )
  return (
    <ScrollView
      style={{
        flex: 1,
        backgroundColor: appearance === 'light' ? '#E4DED3' : '#0B0A08',
      }}
      contentContainerStyle={{ padding: gap, gap: 28 }}
    >
      <View
        style={{
          flexDirection: 'row',
          alignItems: 'baseline',
          gap: 16,
          flexWrap: 'wrap',
        }}
      >
        <ToolText color={colors.ink} size={20} weight="600">
          {labels.galleryTitle}
        </ToolText>
        <Pressable onPress={() => router.push('/')}>
          <ToolText color={colors.gold} weight="600">
            {labels.openMock}
          </ToolText>
        </Pressable>
      </View>
      {Platform.OS === 'web'
        ? stages.map((stage) => (
            <View key={stage.stage} style={{ gap: 20 }}>
              <ToolText color={colors.ink} size={17} weight="600">
                {labels.stage(stage.stage, stage.title)}
              </ToolText>
              {stage.groups.map((group) => (
                <View key={group.title} style={{ gap: 10 }}>
                  <ToolText color={colors.inkSecondary} size={13} weight="600">
                    {group.title}
                  </ToolText>
                  <View
                    style={{
                      flexDirection: 'row',
                      flexWrap: 'wrap',
                      alignItems: 'flex-start',
                      gap,
                    }}
                  >
                    {group.shots.map((shot) => (
                      <Tile key={shot.id} shot={shot} scale={scale} />
                    ))}
                  </View>
                </View>
              ))}
            </View>
          ))
        : null}
    </ScrollView>
  )
}
