import type { Feeling } from '@honome/domain'
import { samplePhotos as photos, type SamplePhoto } from '@honome/fixtures'
import { type DaysStart, detail, history, tavern } from './dayScenes.ts'
import { moveInTime } from './dishTime.ts'
import { type Dish, type Meal, mealKey, type Records } from './records.ts'

/*
 * The card of a dish with its time and 撮り直す, and dishes of two photos or more (stage 6): the
 * patterns by the last part of their path (/days/<state>).
 */

interface Sample extends Pick<Dish, 'photo' | 'time' | 'name' | 'memo'> {
  readonly feeling?: Feeling
  readonly morePhotos?: readonly SamplePhoto[]
  readonly inRoll?: boolean
}

/** A meal of yesterday, its dishes in the order they were taken. */
function yesterday(
  id: string,
  place: Meal['place'],
  dishes: readonly Sample[],
  memo?: string,
): Meal {
  return {
    id,
    now: false,
    day: 'yesterday',
    place,
    memo,
    dishes: dishes
      .map((dish, index) => ({
        inRoll: true,
        ...dish,
        id: `${id}-${index + 1}`,
        sync: 'sent' as const,
      }))
      .reverse(),
  }
}

const noon = yesterday('noon', { type: 'area', name: '水明町' }, [
  { photo: photos.ramen, time: '12:10' },
  { photo: photos.gyoza, time: '12:24' },
])

const evening = yesterday(
  'evening',
  { type: 'shop', name: '酒場 つきあかり' },
  [
    {
      photo: photos.sashimi,
      time: '19:30',
      name: 'お造りの盛り合わせ',
      feeling: 'love',
    },
    { photo: photos.yakitori, time: '19:42', name: '焼き鳥の盛り合わせ' },
    {
      photo: photos.redWine,
      morePhotos: [photos.wineByLamp],
      time: '19:50',
      name: '赤ワイン',
      feeling: 'like',
    },
    { photo: photos.fruit, time: '20:18' },
    {
      photo: photos.tea,
      time: '20:48',
      name: 'お茶',
      memo: '香ばしくて、食事の合間にちょうどよかった。',
      feeling: 'like',
    },
  ],
  tavern.memo,
)

const night = yesterday('night', { type: 'shop', name: 'バー ひともし' }, [
  { photo: photos.whisky, time: '21:50' },
  { photo: photos.herbCocktail, time: '22:15' },
  { photo: photos.sour, time: '22:40' },
])

/** One dish of a whole course: nine photos. */
const course = yesterday('course', { type: 'shop', name: '酒場 つきあかり' }, [
  { photo: photos.beer, time: '19:26', name: '生ビール' },
  {
    photo: photos.sashimi,
    morePhotos: [
      photos.izakaya,
      photos.gyoza,
      photos.yakitori,
      photos.udon,
      photos.homeBreakfast,
      photos.fruit,
      photos.tea,
      photos.whisky,
    ],
    time: '19:30',
    name: 'おまかせのコース',
    feeling: 'love',
  },
])

/** A coffee whose photo is in カメラロール, or only in HONOME. */
function coffee(inRoll: boolean): Meal {
  return yesterday('morning', { type: 'shop', name: '喫茶 こはく' }, [
    {
      photo: photos.coffee,
      time: '9:12',
      name: '本日のブレンド',
      feeling: 'like',
      inRoll,
    },
  ])
}

const tea = evening.dishes[0]?.id
const wine = evening.dishes[2]?.id
const earlierDays = history.filter(({ day }) => day !== 'yesterday')

/** Yesterday's page of a meal, with the other meals of that day around it. */
function page(
  meal: Meal,
  dishId?: string,
  records: Partial<Records> = {},
  start?: DaysStart,
) {
  return detail(
    meal,
    {
      past: [night, meal, noon, ...earlierDays],
      mealSelection: { mealId: mealKey(meal), dishId },
      ...records,
    },
    start,
  )
}

/** The card of the tea, its time changed or not. */
function teaCard(cardStart?: Records['cardStart']) {
  return page(evening, tea, { editing: tea, cardStart })
}

/** The page ✓ leaves behind: the meal the tea went into, at the tea. */
function teaMoved(time: string) {
  const move = moveInTime([night, evening, noon], tea ?? '', time)
  const to = move.kind === 'same' ? evening : move.to
  return page(to, tea, {
    past: [...move.meals, ...earlierDays],
    mealSelection: { mealId: mealKey(to), dishId: tea, moved: time },
  })
}

/** The card of a dish of today, whose time cannot be later than now. */
function todayCard(cardStart: Records['cardStart']) {
  const meal: Meal = { ...coffee(true), id: 'today', now: true, day: 'today' }
  const id = meal.dishes[0]?.id
  return page(meal, id, {
    meal,
    past: [night, evening, noon, ...earlierDays],
    editing: id,
    cardStart,
  })
}

/** The card of the coffee, which the camera then sees again. */
function coffeeCard(cardStart: Records['cardStart'], inRoll = true) {
  const meal = coffee(inRoll)
  const id = meal.dishes[0]?.id
  return page(meal, id, { editing: id, cardStart })
}

/** The patterns, beside the others of 日々. */
export const dishEditScenes = {
  'dish-edit-scrolled': teaCard({ scrolled: true }),
  'dish-edit-time': teaCard({ wheel: true }),
  'dish-edit-time-changed': teaCard({ wheel: true, time: '20:33' }),
  'dish-edit-time-next': teaCard({ wheel: true, time: '21:10' }),
  'dish-edit-time-previous': teaCard({ wheel: true, time: '12:40' }),
  'dish-edit-time-new': teaCard({ wheel: true, time: '16:00' }),
  'dish-edit-time-moved': teaMoved('21:10'),
  'dish-edit-time-today': todayCard({ wheel: true, time: '9:41' }),
  'dish-edit-retake-camera': coffeeCard({ retaking: true }),
  'dish-edit-retaken': coffeeCard({ photos: [photos.latte] }),
  'dish-edit-retaken-photos': page(evening, wine, {
    editing: wine,
    cardStart: { photos: [photos.redWine, photos.pouredWine], shown: 1 },
  }),
  'dish-edit-retake-ask': coffeeCard(
    { photos: [photos.latte], replacing: true },
    false,
  ),
  'dish-edit-photos': page(evening, wine, { editing: wine }),
  'dish-edit-photos-many': page(course, course.dishes[0]?.id, {
    editing: course.dishes[0]?.id,
  }),
  'dish-edit-discard': teaCard({ time: '21:10', discarding: true }),
  'detail-photos': page(evening, wine),
  'detail-photos-second': page(evening, wine, {}, { photoShown: 1 }),
  'detail-photos-many': page(course, course.dishes[0]?.id),
  'detail-photos-viewer': page(
    course,
    course.dishes[0]?.id,
    {},
    { photoShown: 3, viewer: course.dishes[0]?.id },
  ),
  'memo-edit': page(evening, undefined, {}, { memo: 'writing' }),
}
