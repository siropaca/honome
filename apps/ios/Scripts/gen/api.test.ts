import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { apiJsonSchema } from '@honome/api'
import { writeAPI } from './api.ts'

test('unsupported API shapes stop generation before writing output', (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'honome-schema-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  const shapes = [
    { type: 'number', multipleOf: 2 },
    { type: 'object', additionalProperties: { type: 'string' } },
    { type: 'array', items: { $ref: '#/definitions/example' } },
    {
      type: 'object',
      properties: { value: { anyOf: [{ type: 'string' }, { type: 'null' }] } },
    },
  ] satisfies NonNullable<
    ReturnType<typeof apiJsonSchema>['routes'][string]['response']
  >[]
  for (const shape of shapes) {
    const contract = apiJsonSchema()
    const route = contract.routes.health
    assert.ok(route)
    contract.routes.health = { ...route, response: structuredClone(shape) }
    assert.throws(
      () => writeAPI(folder, contract),
      /unsupported|both optional and nullable/i,
    )
    assert.throws(
      () => readFileSync(join(folder, 'APIContracts.swift')),
      /ENOENT/,
    )
  }
})
