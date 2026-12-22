import type { MockAccount } from '@honome/fixtures'
import { Pressable, ScrollView, View } from 'react-native'
import Svg, { Path } from 'react-native-svg'
import { useFocusOnOpen } from '../components/Behind'
import { GoogleMark } from '../components/Google'
import { OsAlert } from '../components/OsAlert'
import { Text } from '../components/Text'
import { useTheme } from '../theme/theme'
import { osWords } from './osWords'
import { contentWidth, useScreen } from './screen'

/**
 * The alert iOS raises before the sign-in page opens (ASWebAuthenticationSession): its words
 * are the OS's.
 */
export function SignInAlertStandIn({
  onCancel,
  onContinue,
}: {
  readonly onCancel?: () => void
  readonly onContinue?: () => void
}) {
  const w = osWords.signInAlert
  return (
    <OsAlert
      title={w.title}
      message={w.message}
      actions={[
        { label: w.cancel, onPress: onCancel },
        { label: w.continue, preferred: true, onPress: onContinue },
      ]}
    />
  )
}

/** Google's page colors, light and dark (its own, not the paper's). */
const googlePage = {
  light: {
    ground: '#FFFFFF',
    text: '#1F1F1F',
    sub: '#444746',
    line: '#E3E3E3',
    bar: '#F2F2F7',
    link: '#0B57D0',
  },
  dark: {
    ground: '#131314',
    text: '#E3E3E3',
    sub: '#C4C7C5',
    line: '#444746',
    bar: '#1C1C1E',
    link: '#A8C7FA',
  },
} as const

/** Width of the browser sheet on a screen wider than any iPhone (a form sheet). */
const formSheetWidth = 420

/**
 * The circle Google draws for an account with no photo: its first letter on a color.
 * @returns Avatar.
 */
function Avatar({ account }: { readonly account: MockAccount }) {
  return (
    <View
      style={{
        width: 32,
        height: 32,
        borderRadius: 16,
        backgroundColor: account.tint,
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <Text
        variant="footnote"
        maxScale={1}
        style={{ color: '#FFFFFF', fontWeight: '600' }}
      >
        {account.name.slice(0, 1)}
      </Text>
    </View>
  )
}

/** A small lock beside the address, as the browser draws it. */
function Lock({ color }: { readonly color: string }) {
  return (
    <Svg width={10} height={12} viewBox="0 0 10 12" aria-hidden>
      <Path
        d="M2 5V3.5a3 3 0 0 1 6 0V5h.5A1.5 1.5 0 0 1 10 6.5v4A1.5 1.5 0 0 1 8.5 12h-7A1.5 1.5 0 0 1 0 10.5v-4A1.5 1.5 0 0 1 1.5 5zm1.3 0h3.4V3.5a1.7 1.7 0 0 0-3.4 0z"
        fill={color}
      />
    </Svg>
  )
}

/**
 * Google's account chooser, in the browser sheet iOS opens for signing in: キャンセル and the
 * address at the top, then Google's page listing the accounts on the phone. It is Google's page,
 * drawn here only to show the flow; its words are Google's (osWords), and the mock does not
 * follow its look closely. The OS's sheet is modal: focus goes into it as it opens.
 */
export function GooglePageStandIn({
  accounts,
  onChoose,
  onCancel,
}: {
  readonly accounts: readonly MockAccount[]
  readonly onChoose?: (account: MockAccount) => void
  readonly onCancel?: () => void
}) {
  const sheet = useFocusOnOpen()
  const screen = useScreen()
  const { appearance } = useTheme()
  const g = googlePage[appearance]
  const w = osWords.google
  const content = contentWidth(screen)
  const wide = screen.fold !== undefined
  const width = wide ? Math.min(formSheetWidth, content - 40) : content
  const top = wide ? 40 : screen.top + 10
  return (
    <>
      <View
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          width: screen.width,
          height: screen.height,
          backgroundColor: 'rgba(0, 0, 0, 0.3)',
          zIndex: 40,
        }}
      />
      <View
        ref={sheet}
        role="dialog"
        aria-modal
        aria-label={w.title}
        tabIndex={-1}
        style={{
          position: 'absolute',
          outlineWidth: 0,
          top,
          left: (content - width) / 2,
          width,
          bottom: wide ? 40 : 0,
          borderRadius: 34,
          borderBottomLeftRadius: wide ? 34 : 0,
          borderBottomRightRadius: wide ? 34 : 0,
          overflow: 'hidden',
          backgroundColor: g.ground,
          zIndex: 41,
        }}
      >
        <View
          style={{
            height: 52,
            paddingHorizontal: 16,
            flexDirection: 'row',
            alignItems: 'center',
            backgroundColor: g.bar,
            borderBottomWidth: 0.5,
            borderBottomColor: g.line,
          }}
        >
          <Pressable onPress={onCancel} accessibilityRole="button">
            <Text variant="body" maxScale={1.3} style={{ color: g.link }}>
              {osWords.browser.cancel}
            </Text>
          </Pressable>
          <View
            style={{
              flex: 1,
              flexDirection: 'row',
              alignItems: 'center',
              justifyContent: 'center',
              gap: 4,
              marginRight: 56,
            }}
          >
            <Lock color={g.sub} />
            <Text variant="footnote" maxScale={1.3} style={{ color: g.sub }}>
              {osWords.browser.host}
            </Text>
          </View>
        </View>
        <ScrollView
          contentContainerStyle={{ padding: 24, gap: 20 }}
          showsVerticalScrollIndicator={false}
        >
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
            <GoogleMark size={18} />
            <Text variant="footnote" style={{ color: g.sub }}>
              {w.brand}
            </Text>
          </View>
          <View style={{ gap: 6 }}>
            <Text variant="title" style={{ color: g.text }}>
              {w.title}
            </Text>
            <Text variant="subhead" style={{ color: g.sub }}>
              {w.to}
            </Text>
          </View>
          <View>
            {accounts.map((a) => (
              <Pressable
                key={a.email}
                onPress={() => onChoose?.(a)}
                accessibilityRole="button"
                style={{
                  flexDirection: 'row',
                  alignItems: 'center',
                  gap: 14,
                  paddingVertical: 14,
                  borderBottomWidth: 1,
                  borderBottomColor: g.line,
                }}
              >
                <Avatar account={a} />
                <View style={{ flex: 1, gap: 2 }}>
                  <Text variant="subhead" style={{ color: g.text }}>
                    {a.name}
                  </Text>
                  <Text variant="footnote" style={{ color: g.sub }}>
                    {a.email}
                  </Text>
                </View>
              </Pressable>
            ))}
            <View
              style={{
                flexDirection: 'row',
                alignItems: 'center',
                gap: 14,
                paddingVertical: 14,
                borderBottomWidth: 1,
                borderBottomColor: g.line,
              }}
            >
              <View
                style={{
                  width: 32,
                  height: 32,
                  borderRadius: 16,
                  borderWidth: 1,
                  borderColor: g.line,
                }}
              />
              <Text variant="subhead" style={{ color: g.text }}>
                {w.other}
              </Text>
            </View>
          </View>
          <Text variant="footnote" style={{ color: g.sub }}>
            {w.share}
          </Text>
          <View style={{ flexDirection: 'row', gap: 20 }}>
            {[w.help, w.privacy, w.terms].map((label) => (
              <Text key={label} variant="caption" style={{ color: g.sub }}>
                {label}
              </Text>
            ))}
          </View>
        </ScrollView>
      </View>
    </>
  )
}
