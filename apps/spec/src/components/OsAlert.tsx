import { Pressable, ScrollView, View } from 'react-native'
import { useScreen } from '../frame/screen'
import { useTheme } from '../theme/theme'
import { useFocusOnOpen } from './Behind'
import { Glass } from './Glass'
import { Overlay } from './Overlay'
import { Text } from './Text'

/** One button of an alert. */
export interface AlertAction {
  readonly label: string
  /** The answer the alert leans to: filled, as iOS fills the default button. */
  readonly preferred?: boolean
  /** What the alert warns of (iOS's destructive role): its words in red, not filled. */
  readonly destructive?: boolean
  readonly onPress?: () => void
}

/**
 * How near the top a button goes when the buttons stack.
 * @param action - The button.
 * @returns Higher for the one the alert leans to, then for the one that carries it out.
 */
function rank(action: AlertAction): number {
  return action.preferred ? 2 : action.destructive ? 1 : 0
}

/** Width of the alert, as iOS 26 draws it. */
const alertWidth = 300

/** Letters of a button that stay on one line while two stand side by side. */
const besideLetters = 6

/** Height of one button of the alert. */
const actionHeight = 48

/**
 * A stand-in for the OS's alert (UIAlertController): a glass card in the middle of the screen
 * over a dimmed page, its title, its message and its buttons. The OS draws it in the iOS app;
 * the words are the app's, but for alerts the OS raises on its own (the sign-in alert). It is
 * drawn over everything, the bars too (Overlay). Two
 * buttons stand side by side, the preferred or destructive one at the right; with more, with
 * words too long for half the card, or with large text, they stack, that one on top. When the words do not fit on the screen with the
 * buttons (the largest text on the SE), they scroll and the buttons stay, so both can always
 * be reached. It is a modal dialog: focus goes into it as it opens.
 */
export function OsAlert({
  title,
  message,
  actions,
}: {
  readonly title: string
  readonly message?: string
  readonly actions: readonly AlertAction[]
}) {
  const alert = useFocusOnOpen()
  const screen = useScreen()
  const { colors, textSize } = useTheme()
  const large = !['xs', 's', 'm', 'l', 'xl'].includes(textSize)
  const stacked =
    actions.length > 2 ||
    large ||
    (actions.length > 1 && actions.some((a) => a.label.length > besideLetters))
  // Three stand in the order they are given.
  const ordered =
    stacked && actions.length < 3
      ? [...actions].sort((a, b) => rank(b) - rank(a))
      : actions
  return (
    <Overlay>
      <View
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          width: screen.width,
          height: screen.height,
          backgroundColor: 'rgba(0, 0, 0, 0.22)',
          alignItems: 'center',
          justifyContent: 'center',
          padding: 24,
          zIndex: 50,
        }}
      >
        <Glass
          ref={alert}
          role="alertdialog"
          aria-modal
          aria-label={title}
          tabIndex={-1}
          style={{
            width: alertWidth,
            maxWidth: '100%',
            maxHeight: screen.height - screen.top - screen.bottom - 24,
            borderRadius: 32,
            paddingTop: 22,
            paddingHorizontal: 18,
            paddingBottom: 16,
            gap: 18,
            outlineWidth: 0,
          }}
        >
          <ScrollView
            style={{ flexGrow: 0, flexShrink: 1 }}
            contentContainerStyle={{ gap: 6, paddingHorizontal: 4 }}
          >
            <Text
              variant="body"
              align="center"
              style={{ fontWeight: '600' }}
              accessibilityRole="header"
            >
              {title}
            </Text>
            {message ? (
              <Text variant="footnote" align="center">
                {message}
              </Text>
            ) : null}
          </ScrollView>
          <View style={{ flexDirection: stacked ? 'column' : 'row', gap: 8 }}>
            {ordered.map((a) => (
              <Pressable
                key={a.label}
                onPress={a.onPress}
                accessibilityRole="button"
                style={({ pressed }) => ({
                  flex: stacked ? undefined : 1,
                  minHeight: actionHeight,
                  borderRadius: actionHeight / 2,
                  paddingHorizontal: 12,
                  paddingVertical: 8,
                  alignItems: 'center',
                  justifyContent: 'center',
                  backgroundColor: a.preferred
                    ? colors.gold
                    : 'rgba(128, 128, 128, 0.16)',
                  opacity: pressed ? 0.8 : 1,
                })}
              >
                <Text
                  variant="body"
                  color={a.destructive ? 'shu' : a.preferred ? 'onGold' : 'ink'}
                  align="center"
                  style={{ fontWeight: a.preferred ? '600' : '400' }}
                >
                  {a.label}
                </Text>
              </Pressable>
            ))}
          </View>
        </Glass>
      </View>
    </Overlay>
  )
}
