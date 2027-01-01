import { useLocalSearchParams } from 'expo-router'
import { arrangeScenes } from '../../../../../mock/arrangeScenes'
import { dishEditScenes } from '../../../../../mock/dishEditScenes'
import { isSceneOf, useScene } from '../../../../../mock/recordScenes'
import { daysScenes } from '../../../../../mock/removeScenes'
import { slipScenes } from '../../../../../mock/slipScenes'
import { writeDaysScenes } from '../../../../../mock/writeScenes'
import { TabHomeScreen } from '../../../../../screens/TabHomeScreen'

const scenes = {
  ...daysScenes,
  ...arrangeScenes,
  ...dishEditScenes,
  ...slipScenes,
  ...writeDaysScenes,
}

/** One separately openable view of 日々 and the meal page. */
export default function DaysStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = scenes[isSceneOf(scenes, state) ? state : 'list']
  useScene(scene.records)
  return (
    <TabHomeScreen
      tab="days"
      review
      start={'start' in scene ? scene.start : undefined}
    />
  )
}
