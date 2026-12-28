import { useScene } from '../../../../../mock/recordScenes'
import { SettingsScreen } from '../../../../../screens/settings/SettingsScreens'

/** What 設定 opens with: 好みを聞く turned off. */
const askOff = { askFeeling: false }

/** 設定 with 好みを聞く off (/settings/ask-off). */
export default function SettingsAskOffRoute() {
  useScene(askOff)
  return <SettingsScreen />
}
