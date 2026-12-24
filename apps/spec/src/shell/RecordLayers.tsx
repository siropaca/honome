import { useRouter } from 'expo-router'
import { Overlay } from '../components/Overlay'
import { openCamera, updateRecords, useRecords } from '../mock/records'
import { MealSheet } from '../screens/record/MealSheet'
import { PlaceSheet } from '../screens/record/PlaceSheet'
import { AddMenu } from './AddMenu'

/**
 * What いまの食事の帯 opens over the tabs and the bars: the menu of the ＋, the sheet of the
 * meal, and 場所を変更 of the meal, which goes back to its sheet.
 */
export function RecordLayers() {
  const router = useRouter()
  const { open, addWay } = useRecords()
  if (open === 'meal')
    return (
      <Overlay>
        <MealSheet />
      </Overlay>
    )
  if (open === 'mealPlace')
    return (
      <Overlay>
        <PlaceSheet of="meal" onClose={() => updateRecords({ open: 'meal' })} />
      </Overlay>
    )
  if (open === 'menu' && addWay !== 'direct')
    return (
      <Overlay>
        <AddMenu
          way={addWay}
          onShoot={() => {
            openCamera()
            router.push('/camera')
          }}
          onClose={() => updateRecords({ open: null })}
        />
      </Overlay>
    )
  return null
}
