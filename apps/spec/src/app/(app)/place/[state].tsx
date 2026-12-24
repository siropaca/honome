import { useLocalSearchParams } from 'expo-router'
import { isSceneOf, placeScenes, useScene } from '../../../mock/recordScenes'
import { CaptureScreen } from '../../../screens/record/CaptureScreen'

/** One look of 場所を変更 over the preview (/place/<state>). */
export default function PlaceStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  useScene(placeScenes[isSceneOf(placeScenes, state) ? state : 'first'])
  return (
    <CaptureScreen
      start={{
        place: true,
        typed: state === 'typing' ? 'おでん さざなみ' : undefined,
      }}
    />
  )
}
