import { RoundButton } from './RoundButton'

/**
 * × at the top left of a card that is edited, which closes it without what was changed, or at the
 * right of a page with nothing to keep.
 */
export function CloseMark({
  onPress,
  keepFocus,
}: {
  readonly onPress: () => void
  /** A press does not take the focus from the field being written in. */
  readonly keepFocus?: boolean
}) {
  return (
    <RoundButton
      icon="close"
      testID="card-close"
      onPress={onPress}
      keepFocus={keepFocus}
    />
  )
}

/**
 * ✓ at the top right of a card or a page that is edited: keeps what was changed. It is glass until
 * something is changed, and then filled, as iOS's prominent button; pressed either way.
 */
export function DoneMark({
  onPress,
  changed,
  disabled,
}: {
  readonly onPress: () => void
  /** Something is there to keep. */
  readonly changed?: boolean
  /** What is written cannot be kept as it is. */
  readonly disabled?: boolean
}) {
  return (
    <RoundButton
      icon="check"
      testID="card-done"
      onPress={onPress}
      filled={changed && !disabled}
      disabled={disabled}
    />
  )
}
