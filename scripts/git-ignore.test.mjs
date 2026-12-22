import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { test } from 'node:test'

const privatePaths = [
  'apps/server/.dev.vars',
  'apps/server/.dev.vars.local',
  'apps/server/.wrangler/state/data',
  'infra/.terraform/providers/data',
  'infra/modules/development/.terraform/providers/data',
  'infra/terraform.tfstate',
  'infra/modules/development/terraform.tfstate.backup',
  'infra/modules/development/changes.tfplan',
  'infra/modules/development/development.auto.tfvars',
  'apps/ios/Film/welcome-cards.mp4',
  'apps/ios/Film/welcome-table.heic',
]

for (const path of privatePaths) {
  test(`${path} is ignored by the repository`, () => {
    const result = spawnSync('git', ['check-ignore', '-v', '--', path], {
      cwd: new URL('../', import.meta.url),
      encoding: 'utf8',
    })
    assert.ifError(result.error)
    assert.equal(result.status, 0, result.stderr || path)
    // An ignored path in a global ignore file would still be exposed in CI.
    assert.match(result.stdout, /^\.gitignore:/)
  })
}
