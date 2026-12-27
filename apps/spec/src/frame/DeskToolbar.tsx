import { useRouter } from 'expo-router'
import { Pressable, ScrollView, View } from 'react-native'
import { useTheme } from '../theme/theme'
import { type DeviceKey, deviceKeys } from './devices'
import { labels, offeredTextSizes } from './labels'
import { type TextChoice, type ThemeChoice, useMockSettings } from './settings'
import { ToolText } from './ToolText'

/** One switch: a chip, filled with ink when chosen (patterns.md: 押す = 墨). */
function Chip({
  label,
  on,
  onPress,
}: {
  readonly label: string
  readonly on: boolean
  readonly onPress: () => void
}) {
  const { colors } = useTheme()
  return (
    <Pressable
      role="button"
      onPress={onPress}
      style={{
        paddingHorizontal: 10,
        paddingVertical: 5,
        borderRadius: 999,
        borderWidth: 1,
        borderColor: on ? colors.ink : colors.rule,
        backgroundColor: on ? colors.ink : 'transparent',
      }}
    >
      <ToolText color={on ? colors.paper : colors.ink}>{label}</ToolText>
    </Pressable>
  )
}

/** A named row of chips. */
function Group({
  title,
  children,
}: {
  readonly title: string
  readonly children: React.ReactNode
}) {
  const { colors } = useTheme()
  return (
    <View style={{ gap: 6 }}>
      <ToolText color={colors.inkSecondary} size={11}>
        {title}
      </ToolText>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
        {children}
      </View>
    </View>
  )
}

/** Props of DeskToolbar. */
export interface DeskToolbarProps {
  /** A column at the left of a wide window, or rows across the top of a narrow one. */
  readonly side: boolean
}

/**
 * The switches of the desk view: the device, the paper, the text size and the paper's grain,
 * and the way to the gallery. Every switch is also a URL parameter (frame/settings.tsx).
 */
export function DeskToolbar({ side }: DeskToolbarProps) {
  const { colors } = useTheme()
  const { settings, update } = useMockSettings()
  const router = useRouter()
  const themes: readonly ThemeChoice[] = ['auto', 'light', 'dark']
  return (
    <ScrollView
      style={side ? { width: 248, flexGrow: 0 } : { flexGrow: 0 }}
      contentContainerStyle={{
        padding: 16,
        gap: 14,
        flexDirection: side ? 'column' : 'row',
        flexWrap: side ? 'nowrap' : 'wrap',
      }}
    >
      <Group title={labels.device}>
        {deviceKeys.map((k: DeviceKey) => (
          <Chip
            key={k}
            label={labels.devices[k]}
            on={settings.device === k}
            onPress={() => update({ device: k })}
          />
        ))}
      </Group>
      <Group title={labels.theme}>
        {themes.map((t) => (
          <Chip
            key={t}
            label={labels.themes[t]}
            on={settings.theme === t}
            onPress={() => update({ theme: t })}
          />
        ))}
      </Group>
      <Group title={labels.text}>
        {offeredTextSizes.map((t: TextChoice) => (
          <Chip
            key={t}
            label={labels.textSizes[t]}
            on={settings.text === t}
            onPress={() => update({ text: t })}
          />
        ))}
      </Group>
      <Group title={labels.grain}>
        <Chip
          label={labels.grains.on}
          on={settings.grain}
          onPress={() => update({ grain: true })}
        />
        <Chip
          label={labels.grains.off}
          on={!settings.grain}
          onPress={() => update({ grain: false })}
        />
      </Group>
      <View style={{ justifyContent: 'flex-end' }}>
        <Pressable
          onPress={() => router.push('/gallery')}
          style={{ paddingVertical: 5 }}
        >
          <ToolText color={colors.gold} weight="600">
            {labels.gallery}
          </ToolText>
        </Pressable>
      </View>
    </ScrollView>
  )
}
