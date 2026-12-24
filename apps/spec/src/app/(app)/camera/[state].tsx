import { useLocalSearchParams } from 'expo-router'
import { cameraScenes, isSceneOf, useScene } from '../../../mock/recordScenes'
import { CaptureScreen } from '../../../screens/record/CaptureScreen'

/** One look of the camera (/camera/<state>). */
export default function CameraStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  useScene(cameraScenes[isSceneOf(cameraScenes, state) ? state : 'fresh'])
  return <CaptureScreen start={{ place: state === 'place' }} />
}
