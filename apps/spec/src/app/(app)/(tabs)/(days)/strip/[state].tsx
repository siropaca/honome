import { useLocalSearchParams } from 'expo-router'
import {
  isSceneOf,
  stripScenes,
  useScene,
} from '../../../../../mock/recordScenes'
import { TabHomeScreen } from '../../../../../screens/TabHomeScreen'

/** 日々 with one look of いまの食事の帯 (/strip/<state>). */
export default function StripStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  useScene(stripScenes[isSceneOf(stripScenes, state) ? state : 'now'])
  return <TabHomeScreen tab="days" />
}
