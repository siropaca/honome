import { useLocalSearchParams } from 'expo-router'
import { daysScenes } from '../../../../../mock/dayScenes'
import { isSceneOf, useScene } from '../../../../../mock/recordScenes'
import { TabHomeScreen } from '../../../../../screens/TabHomeScreen'

/** One separately openable view of 日々 and the meal page. */
export default function DaysStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = daysScenes[isSceneOf(daysScenes, state) ? state : 'list']
  useScene(scene.records)
  return (
    <TabHomeScreen
      tab="days"
      review
      start={'start' in scene ? scene.start : undefined}
    />
  )
}
