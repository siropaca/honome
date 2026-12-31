import {
  detail,
  endedLunch,
  history,
  list,
  long,
  noodles,
  select,
  tavern,
} from './dayScenes'
import { type Meal, mealKey, type Records } from './records'
import { daysScenes as previousDays } from './syncScenes'

const fiveDishes = { ...tavern, dishes: tavern.dishes.slice(-5) }
const lastDish = { ...noodles, memo: tavern.memo }

/** Opens the whole meal menu or the confirmation, already in place. */
function wholeMeal(meal: Meal, layer: 'menu' | 'confirm' = 'confirm') {
  return detail(meal, {
    mealRemoval: { mealId: mealKey(meal), layer, settled: true },
  })
}

/** Uses the same page and dish for the menu and its confirmation. */
function reviewedDish(meal: Meal, layer: 'dishMenu' | 'removing') {
  const selection = select(meal, 3, true)
  return detail(meal, {
    mealSelection: selection,
    [layer]: selection?.dishId,
  })
}

/** Opens the sheet of the ended meal the strip points to. */
function earlierDish(layer: 'dishMenu' | 'removing') {
  return list({
    meal: endedLunch,
    open: 'meal',
    mealSheetSettled: true,
    [layer]: endedLunch.dishes[0]?.id,
  })
}

/** Which of the meal's photos are also in the camera roll. */
function withCameraRoll(count: number): Meal {
  return {
    ...fiveDishes,
    dishes: fiveDishes.dishes.map((dish, index) => ({
      ...dish,
      inRoll: index < count,
    })),
  }
}

/** Removal patterns alongside the other direct entries to 日々. */
export const daysScenes = {
  ...previousDays,
  'detail-menu': wholeMeal(fiveDishes, 'menu'),
  'remove-meal': wholeMeal(fiveDishes),
  'remove-meal-one': wholeMeal(noodles),
  'remove-meal-many': wholeMeal({ ...tavern, place: long.place }),
  'remove-meal-not-in-roll': wholeMeal(withCameraRoll(0)),
  'remove-meal-some-in-roll': wholeMeal(withCameraRoll(2)),
  'remove-meal-no-place': wholeMeal({ ...fiveDishes, place: { type: 'none' } }),
  'removed-meal': list({
    past: history.filter((meal) => mealKey(meal) !== mealKey(fiveDishes)),
    said: 'removed',
  }),
  'removed-all': list({ meal: null, past: [], hasRecorded: true }),
  'dish-remove-menu': reviewedDish(fiveDishes, 'dishMenu'),
  'dish-remove-ask': reviewedDish(fiveDishes, 'removing'),
  'dish-remove-last': detail(lastDish, { removing: lastDish.dishes[0]?.id }),
  'earlier-remove-menu': earlierDish('dishMenu'),
  'earlier-remove-ask': earlierDish('removing'),
} satisfies Record<string, { readonly records: Partial<Records> }>
