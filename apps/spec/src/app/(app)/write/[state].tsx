import { useLocalSearchParams } from 'expo-router'
import { isSceneOf, useScene } from '../../../mock/recordScenes'
import { writeScenes } from '../../../mock/writeScenes'
import { WriteScreen } from '../../../screens/record/WriteScreen'

/** One look of 写真なしで記録 (/write/<state>). */
export default function WriteStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = writeScenes[isSceneOf(writeScenes, state) ? state : 'empty']
  useScene(scene.records)
  return <WriteScreen start={'start' in scene ? scene.start : undefined} />
}
