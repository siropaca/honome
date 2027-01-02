import { samplePhotos as photos } from '@honome/fixtures'
import {
  detail,
  endedLunch,
  history,
  list,
  mealSample,
  select,
  shot,
} from './dayScenes.ts'
import type { Dish, Meal, Records } from './records.ts'
import { defaultSync, type SyncState } from './sync.ts'

/** The current meal shown behind the strip menu and the previous meal's detail. */
const morning = mealSample({
  id: 'write-morning',
  day: 'today',
  now: true,
  place: '喫茶 こはく',
  dishes: [
    { ...shot(photos.latte, '9:12'), name: '本日のブレンド', feeling: 'like' },
  ],
})

const evening = mealSample({
  id: 'write-evening',
  day: 'yesterday',
  place: '酒場 つきあかり',
  dishes: [
    {
      ...shot(photos.sashimi, '19:30'),
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    { ...shot(photos.redWine, '19:42'), name: '赤ワイン', feeling: 'like' },
    shot(photos.fruit, '19:50'),
  ],
})

const past = [evening, ...history.filter(({ day }) => day !== 'yesterday')]
const around = { meal: morning, past }
const lunch = { meal: endedLunch, past: [{ ...morning, now: false }, ...past] }

/** Adds a written dish in capture order, with the previous clock for an earlier meal. */
function withNamed(
  meal: Meal,
  name: string,
  sync: Dish['sync'] = 'sent',
): Meal {
  const time = meal.now ? '9:41' : (meal.dishes[0]?.time ?? '')
  const dish: Dish = {
    id: 'write-new',
    written: true,
    name,
    time,
    sync,
    inRoll: false,
  }
  return { ...meal, dishes: [dish, ...meal.dishes] }
}

/** Opens a saved addition at the written dish. */
function added(
  meal: Meal,
  name: string,
  records: { meal: Meal; past: Meal[] },
) {
  const saved = withNamed(meal, name)
  return {
    ...detail(saved, {
      meal: records.meal === meal ? saved : records.meal,
      past: records.past.map((item) => (item === meal ? saved : item)),
      mealSelection: select(saved, saved.dishes.length - 1),
    }),
    writeResult: 'added' as const,
  }
}

/** Shows the save confirmation for the presence or absence of a place and network. */
function kept(records: Partial<Records>, sync?: SyncState) {
  return { ...list(records), sync, writeResult: 'kept' as const }
}

const cake = 'レモンのパウンドケーキ'
const omelette = 'だし巻き'
const mealAfter = withNamed(morning, cake)
const newWithoutPlace = withNamed(
  { ...morning, id: 'write-first', dishes: [], place: { type: 'none' } },
  omelette,
)
const eveningAlone = mealSample({
  id: 'write-evening-alone',
  day: evening.day,
  place: evening.place,
  dishes: [{ written: true, name: omelette, time: '19:30' }],
})

/** The stage 7 patterns that use the live 日々, band, review and sheet components. */
export const writeDayScenes = {
  'write-from-days': list(around),
  'write-from-menu': list(around),
  'write-kept': kept({ ...around, meal: mealAfter }),
  'write-kept-offline': kept(
    { ...around, meal: withNamed(morning, cake, 'waiting') },
    { ...defaultSync, progress: { kind: 'waiting', cause: 'offline' } },
  ),
  'write-after': list({ ...around, meal: mealAfter }),
  'write-kept-no-place': kept({
    meal: newWithoutPlace,
    past: [{ ...morning, now: false }, ...past],
  }),
  'write-detail': detail(evening, around),
  'write-detail-menu': detail(evening, around),
  'write-detail-add': detail(evening, around),
  'write-now-add': detail(morning, around),
  'write-added': added(evening, omelette, around),
  'write-added-alone': {
    ...detail(eveningAlone, {
      meal: morning,
      past: [eveningAlone, ...past.slice(1)],
    }),
    writeResult: 'added' as const,
  },
  'write-from-strip': list(lunch),
  'write-from-sheet': list({ ...lunch, open: 'meal' }),
  'write-sheet-menu': list({ ...lunch, open: 'meal' }),
  'write-sheet-added': added(endedLunch, '半熟の味玉', lunch),
}
