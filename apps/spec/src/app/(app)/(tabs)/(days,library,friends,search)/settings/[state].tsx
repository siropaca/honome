import { useLocalSearchParams } from 'expo-router'
import { isSceneOf, useScene } from '../../../../../mock/recordScenes'
import { useSyncScene } from '../../../../../mock/sync'
import { syncSettingsScenes } from '../../../../../mock/syncScenes'
import { SettingsScreen } from '../../../../../screens/settings/SettingsScreens'

/** 設定 opened directly into one sync pattern. */
export default function SettingsStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene =
    syncSettingsScenes[
      isSceneOf(syncSettingsScenes, state) ? state : 'sync-done'
    ]
  useScene(scene.records)
  useSyncScene(scene.sync)
  return <SettingsScreen />
}
