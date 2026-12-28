import { useRouter } from 'expo-router'
import { Overlay } from '../components/Overlay'
import { openCamera, updateRecords, useRecords } from '../mock/records'
import { MealSheet } from '../screens/record/MealSheet'
import { PlaceSheet } from '../screens/record/PlaceSheet'
import { AddMenu } from './AddMenu'

/**
 * What いまの食事の帯 opens over the tabs and the bars: the menu of the ＋, the sheet of the
 * meal, and 場所を変更 of the meal, which goes back to its sheet, or to the card of the dish it was
 * opened from.
 */
export function RecordLayers({
  onReviewMeal,
}: {
  readonly onReviewMeal?: () => void
}) {
  const router = useRouter()
  const { open } = useRecords()
  if (open === 'meal' || open === 'mealPlace')
    return (
      <>
        {open === 'meal' ? (
          <Overlay key="meal">
            <MealSheet onReviewMeal={onReviewMeal} />
          </Overlay>
        ) : null}
        {open === 'mealPlace' ? (
          <Overlay key="place">
            <PlaceSheet
              of="meal"
              onClose={() => updateRecords({ open: 'meal' })}
            />
          </Overlay>
        ) : null}
      </>
    )
  if (open === 'menu')
    return (
      <Overlay>
        <AddMenu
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
