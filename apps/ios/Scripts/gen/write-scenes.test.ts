import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  pickShots,
  readStage,
  stageDir,
} from '../../../../.claude/skills/stage-flow/scripts/build.mjs'
import { writeScenes } from './scenes/writeScenes.ts'

test('stage 7 write routes and generated writing scenes match', () => {
  const shots = pickShots(readStage(stageDir('7')), [])
  const routes = new Set(
    shots
      .map((shot) => shot.route)
      .filter((route) => route.startsWith('/write/')),
  )
  assert.deepEqual(
    routes,
    new Set(Object.keys(writeScenes).map((name) => `/write/${name}`)),
  )
})
