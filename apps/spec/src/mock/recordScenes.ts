import type { SamplePhoto } from '@honome/fixtures'
import { useLayoutEffect } from 'react'
import {
  breakfastMeal,
  cameraRoll,
  glassesMeal,
  homeMeal,
  lateMeal,
  morningMeal,
  nightMeal,
  oneBowlMeal,
  pastMeal,
  withSync,
  writtenMeal,
  writtenNight,
} from './meals'
import {
  type Draft,
  type Meal,
  type Records,
  setScene,
  type Written,
} from './records'

/*
 * The state each pattern of stage 2 opens with, by the last part of its path (/strip/<state>,
 * /camera/<state> ...). From each, the flow can be pressed on.
 */

const allowed: Records['permissions'] = {
  camera: 'allowed',
  location: 'allowed',
  photos: 'allowed',
}

const area = { type: 'area', name: '道玄坂' } as const
const shop = { type: 'shop', name: '喫茶 ゆげ' } as const
const longShop = {
  type: 'shop',
  name: '炭火とおでんと季節の小鉢 つきあかり 坂の上の離れ',
} as const

/** A shot of what the camera sees, taken now, not kept yet. */
const draft: Draft = {
  photo: cameraRoll[0] as SamplePhoto,
  time: '9:41',
  day: 'today',
  place: area,
  chosen: false,
  alone: false,
  resumed: false,
  earlier: false,
  inRoll: false,
}

/** This morning's meal just after the third dish, whose 保存 gave all of them the shop. */
const movedMeal: Meal = {
  ...morningMeal(shop),
  dishes: [
    {
      id: 'moved',
      photo: cameraRoll[2] as SamplePhoto,
      time: '9:41',
      sync: 'sent',
      inRoll: true,
      movedMeal: true,
    },
    ...morningMeal(shop).dishes,
  ],
}

/** The shop is chosen in the preview for a meal that had none. */
const wholeDraft: Draft = {
  ...draft,
  photo: cameraRoll[2] as SamplePhoto,
  place: shop,
  chosen: true,
}

/** The first dish, kept before its area was found. */
const locatingMeal: Meal = {
  ...morningMeal({ type: 'none' }, 1),
  locating: true,
}

/** 日々, with いまの食事の帯 in each of its looks. */
export const stripScenes = {
  now: { meal: morningMeal(area) },
  first: { meal: morningMeal(area, 1) },
  shop: { meal: morningMeal(shop) },
  home: { meal: homeMeal },
  'no-place': { meal: morningMeal({ type: 'none' }) },
  long: { meal: morningMeal(longShop) },
  earlier: { meal: nightMeal },
  'earlier-date': { meal: pastMeal },
  restoring: { restoring: true },
  locating: { meal: locatingMeal, position: 'locating' },
  'kept-locating': {
    meal: locatingMeal,
    position: 'locating',
    said: 'kept',
  },
  kept: { meal: morningMeal(area, 1), said: 'kept' },
  'kept-again': { meal: morningMeal(area), said: 'kept' },
  'kept-moved': { meal: movedMeal, said: 'kept' },
  'kept-offline': {
    meal: withSync(morningMeal(area, 1), 1, 'waiting'),
    said: 'kept',
    online: false,
  },
  'roll-failed': { meal: morningMeal(area, 1), said: 'rollFailed' },
  removed: { meal: nightMeal, said: 'removedInRoll' },
  'past-midnight': { meal: lateMeal, clock: '1:20' },
  'past-five': {
    meal: { ...lateMeal, now: false, day: 'yesterday' },
    clock: '5:12',
  },
  unsent: { meal: withSync(morningMeal(area), 2, 'waiting'), online: false },
  'ask-photos': {
    meal: morningMeal(area, 1),
    said: 'kept',
    asking: 'photos',
    permissions: { ...allowed, photos: 'ask' },
  },
  menu: { meal: morningMeal(area), open: 'menu' },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/** The sheet of a meal, opened from the strip. */
export const mealScenes = {
  two: { meal: morningMeal(area) },
  one: { meal: morningMeal(area, 1) },
  'no-place': {
    meal: morningMeal({ type: 'none' }),
    position: 'missing',
  },
  ten: { meal: breakfastMeal },
  glasses: { meal: glassesMeal, clock: '23:58' },
  place: { meal: morningMeal(area), shops: ['喫茶 ゆげ', 'バー 灯'] },
  earlier: { meal: nightMeal },
  'earlier-one': { meal: oneBowlMeal },
  unsent: { meal: withSync(morningMeal(shop), 2, 'waiting'), online: false },
  photo: {
    meal: morningMeal(area),
    dishShown: morningMeal(area).dishes[1]?.id ?? null,
  },
  'dish-menu': {
    meal: morningMeal(area),
    dishMenu: morningMeal(area).dishes[1]?.id ?? null,
  },
  remove: {
    meal: morningMeal(area),
    removing: morningMeal(area).dishes[1]?.id ?? null,
  },
  'remove-failed': { meal: morningMeal(shop), removeFailed: true },
  'place-failed': { meal: morningMeal(area), placeFailed: true },
} as const satisfies Readonly<Record<string, Partial<Records>>>

const writtenIds = writtenMeal(shop).dishes.map((d) => d.id)
const [sandwich = '', coffee = ''] = writtenIds

/** This morning's two dishes with nothing written of them. */
const bareMeal = morningMeal(shop)
const bareId = bareMeal.dishes[0]?.id ?? ''

/**
 * This morning's meal with one dish written on.
 * @param written - What is written of the newest.
 * @returns The meal.
 */
function newestWritten(written: Written): Meal {
  return {
    ...bareMeal,
    dishes: bareMeal.dishes.map((d, i) => (i === 0 ? { ...d, ...written } : d)),
  }
}

const sandwichWords = {
  name: '厚焼きたまごのサンド',
  memo: 'からしが少しきいている。\n次は温かいうちに食べたい。',
}

/** Names, memos and 好み (stage 3): the lines under the photos, and the card of a dish. */
export const dishScenes = {
  mixed: { meal: writtenMeal(shop) },
  none: { meal: morningMeal(area) },
  ten: { meal: writtenNight },
  menu: { meal: writtenMeal(shop), dishMenu: coffee },
  'menu-earlier': {
    meal: writtenNight,
    dishMenu: writtenNight.dishes[1]?.id ?? null,
  },
  feeling: { meal: writtenMeal(shop), feelingOpen: coffee },
  'feeling-set': { meal: writtenMeal(shop), feelingOpen: sandwich },
  'feeling-last': { meal: bareMeal, feelingOpen: bareId },
  unsent: {
    meal: withSync(writtenMeal(shop), 2, 'waiting'),
    online: false,
  },
  empty: { meal: bareMeal, editing: bareId },
  filled: { meal: writtenMeal(shop), editing: sandwich },
  place: { meal: writtenMeal(shop), editing: sandwich },
  name: {
    meal: newestWritten({ name: sandwichWords.name }),
    editing: bareId,
    cardStart: { writing: 'name', before: {} },
  },
  memo: {
    meal: newestWritten({ ...sandwichWords, feeling: 'love' }),
    editing: bareId,
    cardStart: { writing: 'memo', before: {} },
  },
  discard: {
    meal: newestWritten({ ...sandwichWords, feeling: 'love' }),
    editing: bareId,
    cardStart: { before: {}, discarding: true },
  },
  'only-feeling': {
    meal: newestWritten({ feeling: 'okay' }),
    editing: bareId,
  },
  long: { meal: writtenNight, editing: writtenNight.dishes[5]?.id ?? null },
  'long-end': {
    meal: writtenNight,
    editing: writtenNight.dishes[5]?.id ?? null,
    cardStart: { scrolled: true },
  },
  'long-writing': {
    meal: writtenNight,
    editing: writtenNight.dishes[5]?.id ?? null,
    cardStart: { writing: 'memo', before: {} },
  },
  earlier: { meal: writtenNight, editing: writtenNight.dishes[0]?.id ?? null },
  'no-place': {
    meal: { ...writtenMeal(shop), place: { type: 'none' } },
    editing: sandwich,
  },
  both: {
    meal: newestWritten({
      ...sandwichWords,
      memo: `${sandwichWords.memo}\n\n半分は持ち帰った。`,
      feeling: 'love',
    }),
    editing: bareId,
  },
  failed: {
    meal: newestWritten(sandwichWords),
    editing: bareId,
    cardStart: { before: {} },
    cardTrouble: 'failed',
  },
  gone: {
    meal: newestWritten(sandwichWords),
    editing: bareId,
    cardStart: { before: {} },
    cardTrouble: 'gone',
  },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/** ログアウト with records on this iPhone only, and a photo not kept yet. */
export const signOutScenes = {
  unsent: {
    meal: withSync(morningMeal(shop), 2, 'waiting'),
    past: [withSync(nightMeal, 3, 'waiting')],
    online: false,
  },
  unsaved: {
    meal: withSync(morningMeal(shop), 2, 'waiting'),
    past: [withSync(nightMeal, 3, 'waiting')],
    online: false,
    draft,
  },
  'unsaved-only': { meal: morningMeal(shop), draft },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/** The camera. */
export const cameraScenes = {
  fresh: {},
  joining: { meal: morningMeal(shop), taken: 2 },
  alone: {
    meal: morningMeal(shop),
    taken: 2,
    carried: { place: shop, chosen: false, alone: true },
  },
  long: { meal: morningMeal(longShop), taken: 3 },
  ask: {
    asking: 'camera',
    permissions: { ...allowed, camera: 'ask', location: 'ask' },
  },
  first: { permissions: { ...allowed, location: 'ask' } },
  locating: { position: 'locating' },
  'no-position': { position: 'missing' },
  place: { shops: ['喫茶 ゆげ', 'らーめん つばめ', 'バー 灯'] },
  whole: {
    meal: morningMeal(area),
    taken: 2,
    carried: { place: shop, chosen: true, alone: false },
    shops: ['喫茶 ゆげ'],
  },
  denied: { permissions: { ...allowed, camera: 'denied' } },
  full: { storageFull: true },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/** The preview after the shutter. */
export const previewScenes = {
  fresh: { draft },
  joining: {
    meal: morningMeal(shop),
    draft: { ...draft, photo: cameraRoll[2] as SamplePhoto, place: shop },
  },
  home: { draft: { ...draft, place: { type: 'home' }, chosen: true } },
  whole: { meal: morningMeal(area), draft: wholeDraft, shops: ['喫茶 ゆげ'] },
  'whole-alone': {
    meal: morningMeal(area),
    draft: { ...wholeDraft, alone: true },
    shops: ['喫茶 ゆげ'],
  },
  ladder: {
    meal: morningMeal(shop),
    draft: {
      ...draft,
      photo: cameraRoll[2] as SamplePhoto,
      place: { type: 'shop', name: 'バー 灯' },
      chosen: true,
    },
    shops: ['バー 灯'],
  },
  'ask-location': {
    draft: { ...draft, place: { type: 'none' } },
    position: 'locating',
    asking: 'location',
    permissions: { ...allowed, location: 'ask' },
  },
  locating: {
    draft: { ...draft, place: { type: 'none' } },
    position: 'locating',
  },
  'no-position': {
    draft: { ...draft, place: { type: 'none' } },
    position: 'missing',
  },
  unnamed: {
    draft: { ...draft, place: { type: 'none' } },
    position: 'unnamed',
  },
  resumed: { draft: { ...draft, time: '8:47', resumed: true } },
  'resumed-earlier': {
    meal: { ...morningMeal(shop), now: false },
    draft: {
      ...draft,
      photo: cameraRoll[2] as SamplePhoto,
      place: shop,
      resumed: true,
      earlier: true,
    },
    clock: '12:30',
  },
  unwritten: { draft, storageFull: true, trouble: 'unwritten' },
  'keep-failed': { draft, trouble: 'keepFailed' },
  menu: { draft },
  // Not among the patterns: press 保存 here to see what the strip then says.
  'roll-broken': { draft, rollBroken: true },
  downloaded: { draft: { ...draft, inRoll: true }, photoSaid: 'downloaded' },
  'download-failed': {
    draft,
    rollBroken: true,
    photoSaid: 'downloadFailed',
  },
  // Not among the patterns: press 保存 here, and 未送信 comes after a while.
  'not-answering': { draft, answering: false },
  'download-denied': {
    draft,
    photoSaid: 'downloadDenied',
    permissions: { ...allowed, photos: 'denied' },
  },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/** The sheet of 場所を変更, over the preview. */
export const placeScenes = {
  first: { draft },
  recorded: { draft, shops: ['喫茶 ゆげ', 'らーめん つばめ', 'バー 灯'] },
  typing: { draft, shops: ['喫茶 ゆげ', 'らーめん つばめ', 'バー 灯'] },
  ladder: {
    meal: morningMeal({ type: 'shop', name: 'バー 灯' }),
    draft: { ...draft, place: { type: 'shop', name: 'バー 灯' } },
    shops: ['バー 灯', '喫茶 ゆげ'],
  },
  whole: { meal: morningMeal(area), draft, shops: ['喫茶 ゆげ'] },
  locating: {
    draft: { ...draft, place: { type: 'none' } },
    position: 'locating',
  },
  missing: {
    draft: { ...draft, place: { type: 'none' } },
    position: 'missing',
    shops: ['喫茶 ゆげ'],
    recentShops: ['酒場 つきあかり', '喫茶 ゆげ', 'らーめん つばめ'],
  },
  denied: {
    draft: { ...draft, place: { type: 'none' } },
    position: 'denied',
    permissions: { ...allowed, location: 'denied' },
  },
} as const satisfies Readonly<Record<string, Partial<Records>>>

/**
 * Whether a string names one of a set of scenes.
 * @param scenes - The scenes.
 * @param value - A path segment.
 * @returns True when it does.
 */
export function isSceneOf<T extends object>(
  scenes: T,
  value: string,
): value is Extract<keyof T, string> {
  return Object.hasOwn(scenes, value)
}

/**
 * Opens a scene when its screen is first shown: what is allowed is allowed unless it says so.
 * @param scene - What it sets, or undefined to leave the state of the flow as it is.
 */
export function useScene(scene: Partial<Records> | undefined): void {
  // biome-ignore lint/correctness/useExhaustiveDependencies: a scene is set once, then pressed on
  useLayoutEffect(() => {
    if (scene) setScene({ permissions: allowed, ...scene })
  }, [])
}
