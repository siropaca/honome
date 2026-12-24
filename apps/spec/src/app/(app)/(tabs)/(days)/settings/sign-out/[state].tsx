import { useLocalSearchParams } from 'expo-router'
import {
  isSceneOf,
  signOutScenes,
  useScene,
} from '../../../../../../mock/recordScenes'
import { SettingsScreen } from '../../../../../../screens/settings/SettingsScreens'

/** 設定 with the alert of ログアウト up, some records not sent yet (/settings/sign-out/<state>). */
export default function SettingsSignOutStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  useScene(signOutScenes[isSceneOf(signOutScenes, state) ? state : 'unsent'])
  return <SettingsScreen asksSignOut />
}
