import { useLocalSearchParams } from 'expo-router'
import { isSceneOf, previewScenes, useScene } from '../../../mock/recordScenes'
import {
  CaptureScreen,
  type CaptureStart,
} from '../../../screens/record/CaptureScreen'

/** What stands over the preview in its looks. */
const starts: Readonly<Record<string, CaptureStart>> = {
  menu: { menu: true },
}

/** One look of the preview (/preview/<state>). */
export default function PreviewStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  useScene(previewScenes[isSceneOf(previewScenes, state) ? state : 'fresh'])
  return <CaptureScreen start={starts[state]} />
}
