import assert from 'node:assert/strict'
import { cpSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { type TestContext, test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { examplesDirectory, readExamples } from './examples.ts'
import { apiJsonSchema } from './jsonSchema.ts'
import {
  assertReleasedProblem,
  assertReleasedResponse,
  checkReleasedContracts,
} from './released.ts'

/** Sets up a released-build snapshot in a temporary directory with no repository changes. */
function snapshot(context: TestContext) {
  const directory = mkdtempSync(`${tmpdir()}/honome-released-`)
  context.after(() => rmSync(directory, { force: true, recursive: true }))
  const root = pathToFileURL(`${directory}/`)
  const build = new URL('478/', root)
  const examples = new URL('examples/', build)
  mkdirSync(build)
  cpSync(examplesDirectory, examples, { recursive: true })
  const contract = apiJsonSchema()
  writeFileSync(new URL('contract.json', build), JSON.stringify(contract))
  return { root, examples, build, contract }
}

test('released clients accept extra response keys and unknown enum values', (context) => {
  const { root } = snapshot(context)
  const releases = checkReleasedContracts(478, root)
  assert.equal(releases.length, 1)
  assertReleasedResponse(releases, 'app-status', {
    client: 'new_policy',
    minBuild: 470,
    updateUrl: null,
    extra: { message: 'added' },
  })
})

test('an active released client rejects missing fields, type changes and incompatible no-body responses', (context) => {
  const { root } = snapshot(context)
  const releases = checkReleasedContracts(478, root)
  assert.throws(
    () =>
      assertReleasedResponse(releases, 'app-status', {
        client: 'too_old',
        minBuild: 479,
      }),
    /478.*app-status/,
  )
  assert.throws(
    () =>
      assertReleasedResponse(releases, 'app-status', {
        client: 'too_old',
        minBuild: '479',
        updateUrl: null,
      }),
    /478.*app-status/,
  )
  assert.throws(
    () => assertReleasedResponse(releases, 'auth-revoke', {}),
    /478.*auth-revoke/,
  )
})

test('released clients accept an unknown problem and require known problem extensions', (context) => {
  const { root } = snapshot(context)
  const releases = checkReleasedContracts(478, root)
  const future = {
    type: 'urn:honome:error:future_problem',
    title: 'Future problem',
    status: 403,
    code: 'future_problem',
  }
  assertReleasedProblem(releases, future)
  const known = {
    ...future,
    type: 'urn:honome:error:client_too_old',
    code: 'client_too_old',
    minBuild: 479,
    updateUrl: null,
  }
  assertReleasedProblem(releases, known)
  assert.throws(
    () => assertReleasedProblem(releases, { ...known, updateUrl: undefined }),
    /478.*client_too_old/,
  )
})

test('a client below minBuild is no longer included', (context) => {
  const { root } = snapshot(context)
  assert.deepEqual(checkReleasedContracts(479, root), [])
})

test('a released request no longer accepted by the current API fails the check', (context) => {
  const { root, examples, build, contract } = snapshot(context)
  const cases = readExamples(examples, 'auth-attempts')
  const route = contract.routes['auth-attempts']
  route.request = { type: 'object' }
  writeFileSync(new URL('contract.json', build), JSON.stringify(contract))
  writeFileSync(
    new URL('auth-attempts.json', examples),
    JSON.stringify([{ ...cases[0], request: { intent: 'welcome' } }]),
  )
  assert.throws(() => checkReleasedContracts(478, root), /attemptId/)
})

test('changing the method or path of a released route fails the check', (context) => {
  const { root, build, contract } = snapshot(context)
  const renamed = {
    ...contract,
    routes: {
      ...contract.routes,
      me: { ...contract.routes.me, path: '/v1/profile' },
    },
  }
  writeFileSync(new URL('contract.json', build), JSON.stringify(renamed))
  assert.throws(
    () => checkReleasedContracts(478, root),
    /478.*incompatible route me/,
  )
})

test('a record snapshot must keep payload shapes, transfer headers, limits and statuses', (context) => {
  const { root, build, contract } = snapshot(context)
  const changes = [
    { recordBodies: { ...contract.recordBodies, remove: { type: 'boolean' } } },
    { recordBodies: { ...contract.recordBodies, remove: undefined } },
    { headers: { ...contract.headers, owner: 'X-Old-Owner' } },
    { recordLimits: { ...contract.recordLimits, operationBytes: 1 } },
    {
      binaryTransfer: {
        ...contract.binaryTransfer,
        upload: {
          ...contract.binaryTransfer.upload,
          alreadyPresentStatus: 200,
        },
      },
    },
  ]
  for (const change of changes) {
    writeFileSync(
      new URL('contract.json', build),
      JSON.stringify({ ...contract, ...change }),
    )
    assert.throws(() => checkReleasedContracts(478, root))
  }
})
