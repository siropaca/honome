import { useLocalSearchParams } from 'expo-router'
import {
  isSceneOf,
  mealScenes,
  useScene,
} from '../../../../../mock/recordScenes'
import { TabHomeScreen } from '../../../../../screens/TabHomeScreen'

/**
 * 日々 with the sheet of the meal open, or 場所を変更 of the meal (/meal/<state>), as stage 2 has it:
 * without the names and the 好み of stage 3 (/dish/<state>).
 */
export default function MealStateRoute() {
  const { state } = useLocalSearchParams<{ state: string }>()
  const scene = mealScenes[isSceneOf(mealScenes, state) ? state : 'two']
  useScene({
    ...scene,
    naming: false,
    open: state === 'place' ? 'mealPlace' : 'meal',
  })
  return <TabHomeScreen tab="days" />
}
