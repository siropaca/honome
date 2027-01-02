import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { copy } from '@honome/copy'
import {
  readStage,
  stageDir,
} from '../../../../.claude/skills/stage-flow/scripts/build.mjs'
import {
  daysSceneFile,
  daysScenesJSON,
  daysScenesSwift,
  stageEightFixtures,
  stageSevenDaysFixtures,
  stageSixDaysFixtures,
} from './days-scenes.ts'
import { tokensSwift } from './tokens.ts'

test('the native days screens use the shared text, layout and thumb tokens', () => {
  const swift = tokensSwift()
  assert.match(swift, /public enum DaysText/)
  assert.match(swift, /public enum DaysLayout/)
  assert.match(swift, /public enum MonthThumb/)
})

test('the hand-drawn note matches the copy', () => {
  const vector = readFileSync(
    new URL(
      '../../HONOME/Assets.xcassets/DaysStartHere.imageset/Note.svg',
      import.meta.url,
    ),
    'utf8',
  )
  assert.ok(vector.includes(`<desc>${copy.days.startHere}</desc>`))
  assert.match(vector, /<path d="/)
})

test('the native development scenes match the days mock', () => {
  assert.equal(readFileSync(daysSceneFile, 'utf8'), daysScenesSwift())
  const fixture: { scenes: Record<string, unknown> } = JSON.parse(
    daysScenesJSON(),
  )
  const swift = readFileSync(
    new URL(
      '../../Packages/HONOMEKit/Sources/HONOMEInternal/RecordPattern.swift',
      import.meta.url,
    ),
    'utf8',
  )
  for (const state of Object.keys(fixture.scenes)) {
    assert.ok(swift.includes(`"/days/${state}"`), state)
  }
  for (const state of ['start', 'writing', 'discarding']) {
    assert.ok(Object.hasOwn(fixture.scenes, `memo-${state}`))
  }
})

test('the native feeling scenes include the question, decline and scrolled card', () => {
  const {
    scenes,
  }: {
    scenes: Record<
      string,
      {
        days: { meals: { asks?: boolean; dishes: { feeling?: string }[] }[] }[]
        start: { cardScrollEnd?: boolean; feeling?: string }
      }
    >
  } = JSON.parse(daysScenesJSON())
  assert.ok(scenes['strip-asks-one']?.days[0]?.meals[0]?.asks)
  assert.ok(scenes['strip-opened-one']?.start.feeling)
  assert.ok(scenes['feeling-card-end']?.start.cardScrollEnd)
  assert.ok(
    scenes['feeling-declined-card']?.days.some((day) =>
      day.meals.some((meal) =>
        meal.dishes.some((dish) => dish.feeling === 'declined'),
      ),
    ),
  )
})

test('stage 5 fixtures follow the manifest and keep sync states distinct', () => {
  type Scene = {
    days: {
      meals: {
        id: string
        dishes: { inRoll?: boolean; photo: { state: string } }[]
      }[]
    }[]
    sync?: {
      listDelay?: string
      progress?: { kind: string }
      removed?: number
      asksElsewhere?: boolean
      expired?: unknown
      elsewhere?: unknown
    }
    start: {
      mealRemoval?: { layer: string; mealId: string }
      removing?: string
      removedMeal?: boolean
    }
  }
  const fixture: {
    scenes: Record<string, Scene | undefined>
    settings: Record<string, Scene | undefined>
  } = JSON.parse(daysScenesJSON())
  const stage: {
    mock: { groups: { title: string; shots: { id: string; path: string }[] }[] }
  } = JSON.parse(
    readFileSync(
      new URL('../../../../docs/records/stages/5/stage.json', import.meta.url),
      'utf8',
    ),
  )
  const routes = readFileSync(
    new URL(
      '../../Packages/HONOMEKit/Sources/HONOMEInternal/RecordPattern.swift',
      import.meta.url,
    ),
    'utf8',
  )
  for (const group of stage.mock.groups) {
    for (const shot of group.shots) {
      const path = new URL(shot.path, 'https://example.test').pathname
      if (path === '/expired/cancel' || path === '/update') continue
      const [, family, state] = path.split('/')
      assert.ok(state)
      assert.ok(
        Object.hasOwn(
          family === 'days' ? fixture.scenes : fixture.settings,
          state,
        ),
        shot.id,
      )
      assert.ok(routes.includes(JSON.stringify(path)), shot.id)
    }
  }
  assert.equal(fixture.scenes['list-offline']?.sync?.listDelay, 'offline')
  assert.equal(fixture.scenes['sync-stuck-asks']?.sync?.progress?.kind, 'stuck')
  assert.equal(fixture.settings['sync-removed']?.sync?.removed, 2)
  assert.equal(
    fixture.settings['sync-elsewhere-ask']?.sync?.asksElsewhere,
    true,
  )
  assert.ok(fixture.settings['sync-many']?.sync?.expired)
  assert.ok(fixture.settings['sync-many']?.sync?.elsewhere)
  const mixed = fixture.scenes['remove-meal-some-in-roll']
  const removal = mixed?.start.mealRemoval
  assert.equal(removal?.layer, 'confirm')
  assert.equal(
    mixed?.days
      .flatMap((day) => day.meals)
      .find((meal) => meal.id === removal?.mealId)
      ?.dishes.filter((dish) => dish.inRoll).length,
    2,
  )
  assert.equal(
    fixture.scenes['earlier-remove-ask']?.start.removing !== undefined,
    true,
  )
  assert.equal(fixture.scenes['removed-meal']?.start.removedMeal, true)
  assert.ok(routes.includes('"/update/sync"'))
  const photoStates = (name: string) =>
    fixture.scenes[name]?.days
      .flatMap((day) => day.meals)
      .flatMap((meal) => meal.dishes)
      .map((dish) => dish.photo.state)
  assert.ok(photoStates('photos-away')?.includes('elsewhere'))
  assert.ok(photoStates('detail-lost-unnamed')?.includes('lost'))
  assert.ok(photoStates('detail-offline')?.includes('offline'))
})

test('stage 6 keeps every manifest appearance and its own days fixtures', () => {
  const manifest = readStage(stageDir('6'))
  const { scenes } = JSON.parse(daysScenesJSON())
  const stageSix = stageSixDaysFixtures()
  assert.deepEqual(
    stageSix.groups,
    manifest.mock.groups.map(
      ({
        hidden,
        shots,
      }: {
        hidden?: boolean
        shots: { id: string; path: string; caption: string }[]
      }) => ({
        hidden: hidden ?? false,
        shots: shots.map(({ id, path, caption }) => ({ id, path, caption })),
      }),
    ),
  )
  const shots = stageSix.groups.flatMap((group) => group.shots)
  assert.equal(new Set(shots.map(({ id }) => id)).size, 87)
  for (const shot of shots) {
    const path = new URL(shot.path, 'https://example.test').pathname
    assert.ok(stageSix.scenes[path], shot.id)
  }
  assert.ok(stageSix.groups.some(({ hidden }) => hidden))
  assert.notDeepEqual(
    stageSix.scenes['/days/detail-menu']?.content,
    scenes['detail-menu'],
  )
  assert.notDeepEqual(
    stageSix.scenes['/days/dish-edit']?.content,
    scenes['dish-edit'],
  )
})

test('stage 6 distinguishes ready surfaces from future screens and preserves their start state', () => {
  const { scenes } = stageSixDaysFixtures()
  assert.equal(scenes['/days/days-list-arrange']?.surface, 'list')
  assert.equal(scenes['/days/detail-split-new']?.outcome?.kind, 'split')
  assert.equal(scenes['/days/sheet-previous']?.surface, 'sheet')
  assert.equal(
    scenes['/days/sheet-previous-placed']?.bandMealID,
    scenes['/days/sheet-previous']?.bandMealID,
  )
  const picker = scenes['/days/detail-split-new-place']
  assert.equal(picker?.surface, 'placePicker')
  assert.ok(picker?.placePicker?.mealID)
  assert.ok(scenes['/days/dish-edit-discard']?.cardStart?.discarding)
  const written = scenes['/days/dish-edit-written']
  assert.ok(written?.cardStart?.before?.memo)
  const edited = written.content.days
    .flatMap((day) => day.meals)
    .flatMap((meal) => meal.dishes)
    .find((dish) => dish.id === written.content.start.editing)
  assert.ok(edited?.memo)
  assert.notEqual(written.cardStart.before.memo, edited.memo)
  for (const [route, scene] of Object.entries(scenes)) {
    if (scene.surface !== 'arrange') continue
    assert.ok(scene.arranging?.mealId, route)
  }
  assert.equal(scenes['/days/arrange-two']?.arranging?.chosen?.length, 2)
  const place = scenes['/days/arrange-merge-place']?.arranging
  assert.equal(place?.merging, place?.after?.id)
  assert.equal(place?.after?.asksForPlace, true)
  const naming = scenes['/days/arrange-pair-names']?.arranging
  assert.equal(naming?.naming, true)
  assert.equal(
    naming.names.filter((name) =>
      name.dishes.some((id) => naming.chosen?.includes(id)),
    ).length,
    2,
  )
  assert.equal(scenes['/days/arrange-pair-ask']?.arranging?.confirming, 'pair')
  const apart = scenes['/days/arrange-apart']?.arranging
  const paired = apart?.chosen?.[0]
  assert.ok(paired)
  assert.equal(apart?.parts[paired]?.length, 2)
  for (const route of [
    '/days/detail-menu',
    '/days/detail-menu-one',
    '/days/detail-pair-menu',
    '/days/detail-split-new-menu',
    '/days/dish-menu',
    '/days/detail-photos-menu',
  ]) {
    const menu = scenes[route]
    assert.ok(menu)
    const mealId = menu.content.start.mealID
    assert.ok(mealId && menu.arrangementEntries[mealId], route)
  }
  const viewer = scenes['/days/detail-photos-viewer']
  assert.ok(viewer?.content.start.dishID)
  assert.equal(viewer.photoIndex, 3)
  assert.equal(viewer.morePhotos[viewer.content.start.dishID]?.length, 8)
  const removal = scenes['/days/detail-photos-remove']
  assert.ok(removal?.content.start.removing)
  assert.ok(!('waitingFor' in removal))
  assert.equal(removal.morePhotos[removal.content.start.removing]?.length, 8)
})

test('stage 7 fixtures keep written dishes, pending photos and originals distinct', () => {
  const { groups, scenes } = stageSevenDaysFixtures()
  const shots = groups.flatMap(({ shots }) => shots)
  assert.equal(shots.filter(({ id }) => !id.startsWith('write-')).length, 58)
  for (const { id, path } of shots) {
    assert.ok(scenes[new URL(path, 'https://example.test').pathname], id)
  }
  const loading = scenes['/days/days-list-slip-loading']
  const dishes = loading?.content.days.flatMap(({ meals }) =>
    meals.flatMap(({ dishes }) => dishes),
  )
  assert.ok(
    dishes?.some(({ photo }) => photo.state === 'waiting' && 'id' in photo),
  )
  assert.deepEqual(dishes?.find(({ photo }) => photo.state === 'none')?.photo, {
    state: 'none',
  })
  const grouped = scenes['/days/arrange-slip-apart']?.arranging?.parts
  const [photo, written] = Object.values(grouped ?? {}).flat()
  assert.ok(photo && 'id' in photo.photo)
  assert.deepEqual(written?.photo, { state: 'none' })
  assert.equal(
    scenes['/settings/sync-waiting-slip']?.content.sync?.progress?.kind,
    'waiting',
  )
})

test('stage 7 opens every days route for writing at its intended surface', () => {
  const { scenes } = stageSevenDaysFixtures()
  const routes = Object.keys(scenes).filter((path) =>
    path.startsWith('/days/write-'),
  )
  assert.equal(routes.length, 16)
  assert.ok(scenes['/days/write-sheet-menu']?.content.start.sheet)
  for (const name of [
    'write-added',
    'write-added-alone',
    'write-sheet-added',
  ]) {
    const saved = scenes[`/days/${name}`]
    assert.equal(saved?.writeResult, 'added')
    const meal = saved?.content.days
      .flatMap(({ meals }) => meals)
      .find(({ id }) => id === saved.content.start.mealID)
    assert.equal(meal?.dishes.at(-1)?.photo.state, 'none')
  }
  const offline = scenes['/days/write-kept-offline']
  assert.equal(offline?.writeResult, 'kept')
  assert.deepEqual(offline?.content.sync?.progress, {
    kind: 'waiting',
    cause: 'offline',
  })
  assert.ok(offline?.content.days[0]?.meals[0]?.dishes.at(-1)?.unsent)
})

test('stage 8 fixtures divide the chosen photos into meals, before and after they are arranged', () => {
  const { scenes, picks, libraries } = stageEightFixtures()
  const meals = (name: string) =>
    picks[name]?.content.days.flatMap(({ meals }) => meals) ?? []
  const counts = (name: string) =>
    meals(name).map(({ dishes }) => dishes.length)
  assert.deepEqual(counts('one'), [1])
  assert.deepEqual(counts('trip'), [2, 2, 3, 4])
  assert.deepEqual(counts('split-done'), [2, 2, 3, 2, 2])
  assert.deepEqual(counts('merge-done'), [2, 5, 4])
  assert.equal(
    libraries['library-many']?.chosen.length,
    counts('trip').reduce((sum, count) => sum + count, 0),
  )
  for (const [name, { startMeal }] of Object.entries(picks)) {
    if (startMeal)
      assert.ok(
        meals(name).some(({ id }) => id === startMeal),
        name,
      )
  }
  assert.equal(picks['split-ask']?.arranging?.confirming, 'split')
  assert.ok(picks['merge-ask']?.arranging?.before)
  assert.equal(scenes['/days/pick-one-after']?.writeResult, 'kept')
})

test('stage 8 fixtures name dishes and pages that exist', () => {
  const { scenes, picks, libraries } = stageEightFixtures()
  for (const [name, pick] of Object.entries(picks)) {
    const ids = new Set(
      pick.content.days
        .flatMap(({ meals }) => meals)
        .flatMap(({ id, dishes }) => [id, ...dishes.map((dish) => dish.id)]),
    )
    const named = [
      pick.undated,
      pick.writing,
      pick.enlarged,
      pick.asksToJoin,
      ...(pick.leftOut ?? []),
      ...(pick.recorded ?? []),
      ...Object.entries(pick.similar ?? {}).flat(),
      ...Object.keys(pick.morePhotos ?? {}),
    ]
    for (const id of named) if (id) assert.ok(ids.has(id), `${name}: ${id}`)
  }
  for (const [name, { over }] of Object.entries(libraries)) {
    if (over) assert.ok(scenes[`/days/${over}`], name)
  }
  assert.equal(scenes['/days/pick-evening-added']?.addedCount, 2)
  assert.equal(scenes['/days/pick-unread-after']?.addedCount, 3)
  assert.ok(picks.similar?.addsToMeal)
  assert.ok(picks['loading-ask']?.asksToSaveWithout)
  // A meal recorded before takes the photos in with its own place.
  const beside = picks['late-arrange']?.arranging?.before
  assert.equal(beside?.recorded, true)
  assert.equal(beside?.asksForPlace, false)
  assert.equal(scenes['/days/pick-card']?.surface, 'dishCard')
  assert.ok(scenes['/days/pick-card-picked']?.cardStart?.picked)
})
