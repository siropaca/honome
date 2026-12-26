import { useLocalSearchParams } from 'expo-router'
import {
  dishScenes,
  isSceneOf,
  useScene,
} from '../../../../../mock/recordScenes'
import { TabHomeScreen } from '../../../../../screens/TabHomeScreen'

/** 日々 with names and 好み on the sheet of the meal, or a dish's card over it (/dish/<state>). */
export default function DishStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = dishScenes[isSceneOf(dishScenes, state) ? state : 'mixed']
  useScene({ ...scene, open: state === 'place' ? 'mealPlace' : 'meal' })
  return <TabHomeScreen tab="days" />
}
