type Place =
  | { readonly kind: 'shop' | 'area'; readonly name: string }
  | { readonly kind: 'home' | 'none' | 'locating' }

type Meal =
  | {
      readonly kind: 'choose'
      readonly count?: number
      readonly earlier?: boolean
      readonly joins?: boolean
    }
  | { readonly kind: 'addToCurrent' }
  | {
      readonly kind: 'addToEarlier'
      readonly day:
        | 'today'
        | 'yesterday'
        | { readonly month: number; readonly day: number }
    }

interface Scene {
  readonly name: string
  readonly meal: Meal
  readonly place: Place
  readonly note?: 'denied' | 'missing'
  readonly picker?: {
    readonly shops: readonly string[]
    readonly query?: string
  }
  readonly alert?: 'discard' | 'saveFailed'
  readonly settled?: boolean
}

const cake = 'レモンのパウンドケーキ'
const omelette = 'だし巻き'
const egg = '半熟の味玉'
const longName = '新じゃがとベーコンのバターしょうゆ炒め 温泉卵のせ'
const longestName =
  'とうもろこしの冷たいポタージュ 生ハムと焦がしバターのクルトンを添えて'

const morning = { kind: 'shop', name: '喫茶 こはく' } satisfies Place
const evening = { kind: 'shop', name: '酒場 つきあかり' } satisfies Place
const area = { kind: 'area', name: '水明町' } satisfies Place
const home = { kind: 'home' } satisfies Place
const noon = { kind: 'shop', name: '麺処 すずかけ' } satisfies Place
const noPlace = { kind: 'none' } satisfies Place
const locating = { kind: 'locating' } satisfies Place
const selectedShop = { kind: 'shop', name: '洋食 こまどり' } satisfies Place
const shops = [morning.name, noon.name, selectedShop.name]

/** A name started from the add menu, with one dish already in the current meal. */
function writing(name: string, values: Partial<Scene> = {}): Scene {
  return {
    name,
    meal: { kind: 'choose', count: 2, joins: true },
    place: morning,
    ...values,
  }
}

/** No existing meal can be joined. */
function fresh(name: string, place: Place, values: Partial<Scene> = {}): Scene {
  return writing(name, { meal: { kind: 'choose' }, place, ...values })
}

/** A name added to a fixed earlier meal. */
function add(
  name: string,
  place: Place,
  day: Extract<Meal, { kind: 'addToEarlier' }>['day'],
  values: Partial<Scene> = {},
): Scene {
  return writing(name, {
    meal: { kind: 'addToEarlier', day },
    place,
    ...values,
  })
}

/** The inputs used to render each /write/ route in the stage 7 manifest. */
export const writeScenes = {
  empty: writing(''),
  name: writing(cake),
  long: writing(longName),
  longest: writing(longestName),
  blank: writing('　'),
  settled: writing(cake, { settled: true }),
  alone: writing(omelette, { place: area, meal: { kind: 'choose', count: 2 } }),
  first: fresh(omelette, area),
  locating: fresh(omelette, locating),
  'no-place': fresh(omelette, noPlace),
  denied: fresh(omelette, noPlace, { note: 'denied' }),
  // As in stage 2, the fixture shows what is behind the real OS permission dialog.
  'ask-location': fresh('', locating),
  place: fresh(omelette, area, { picker: { shops } }),
  'place-typing': fresh(omelette, area, {
    picker: { shops, query: '小料理 ほたる' },
  }),
  home: fresh(omelette, home),
  missing: fresh(omelette, noPlace, { note: 'missing' }),
  'place-denied': fresh(omelette, noPlace, {
    note: 'denied',
    picker: { shops },
  }),
  discard: writing(cake, { alert: 'discard' }),
  failed: writing(cake, { alert: 'saveFailed' }),
  resumed: writing(cake, {
    place: selectedShop,
    meal: { kind: 'choose', count: 2 },
  }),
  'resumed-earlier': writing(cake, {
    meal: { kind: 'choose', count: 2, joins: true, earlier: true },
  }),
  'add-empty': add('', evening, 'yesterday'),
  'add-name': add(omelette, evening, 'yesterday'),
  'add-now': writing(omelette, { meal: { kind: 'addToCurrent' } }),
  'add-discard': add(omelette, evening, 'yesterday', { alert: 'discard' }),
  'add-before': add(omelette, home, { month: 12, day: 25 }),
  'add-sheet-empty': add('', noon, 'today'),
  'add-sheet-name': add(egg, noon, 'today'),
} satisfies Readonly<Record<string, Scene>>
