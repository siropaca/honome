import { useLocalSearchParams } from 'expo-router'
import { isSceneOf, useScene } from '../../../../../mock/recordScenes'
import { slipSettingsScenes } from '../../../../../mock/slipScenes'
import { useSyncScene } from '../../../../../mock/sync'
import { syncSettingsScenes } from '../../../../../mock/syncScenes'
import { SettingsScreen } from '../../../../../screens/settings/SettingsScreens'

const scenes = { ...syncSettingsScenes, ...slipSettingsScenes }

/** 設定 opened directly into one sync pattern. */
export default function SettingsStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = scenes[isSceneOf(scenes, state) ? state : 'sync-done']
  useScene(scene.records)
  useSyncScene(scene.sync)
  return <SettingsScreen />
}
