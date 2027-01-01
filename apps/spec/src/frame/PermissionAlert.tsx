import { copy } from '@honome/copy'
import { type AlertAction, OsAlert } from '../components/OsAlert'
import { answerPermission, useRecords } from '../mock/records'
import { osWords } from './osWords'

/**
 * A stand-in for iOS's own questions before the camera, the position and カメラロール are first
 * used, with the app's reason under the question. iOS leans to no answer, so no button is filled.
 */
export function PermissionAlert() {
  const { asking, writing } = useRecords()
  if (!asking) return null
  const words = osWords.permission
  const allow = () => answerPermission(true)
  const deny: AlertAction = {
    label: words.deny,
    onPress: () => answerPermission(false),
  }
  const actions: readonly AlertAction[] =
    asking === 'location'
      ? [
          { label: words.once, onPress: allow },
          { label: words.whileUsing, onPress: allow },
          deny,
        ]
      : [deny, { label: words.allow, onPress: allow }]
  return (
    <OsAlert
      key={asking}
      title={words[asking]}
      message={
        asking === 'location' && writing
          ? copy.write.location
          : copy.permission[asking]
      }
      actions={actions}
    />
  )
}
