import { useRouter } from 'expo-router'
import { View } from 'react-native'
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
  compact = false,
}: {
  readonly onReviewMeal?: () => void
  readonly compact?: boolean
}) {
  const router = useRouter()
  const { open, editing } = useRecords()
  if (open === 'meal' || open === 'mealPlace')
    return (
      <>
        {open === 'meal' || editing ? (
          <Overlay key="meal">
            <MealSheet onReviewMeal={onReviewMeal} />
          </Overlay>
        ) : null}
        {open === 'mealPlace' ? (
          <Overlay key="place">
            {/* Over the card of a dish (its zIndex), which it is opened from too. */}
            <View
              pointerEvents="box-none"
              style={{
                position: 'absolute',
                top: 0,
                right: 0,
                bottom: 0,
                left: 0,
                zIndex: 44,
              }}
            >
              <PlaceSheet
                of="meal"
                onClose={() => updateRecords({ open: 'meal' })}
              />
            </View>
          </Overlay>
        ) : null}
      </>
    )
  if (open === 'menu')
    return (
      <Overlay>
        <AddMenu
          compact={compact}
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
