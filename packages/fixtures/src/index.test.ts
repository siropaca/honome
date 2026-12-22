import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  accountsOnPhone,
  longAccount,
  mainAccount,
  mockVersion,
  otherAccount,
} from './index.ts'

test('the three example accounts have distinct addresses and the chooser keeps its order', () => {
  assert.deepEqual(accountsOnPhone, [mainAccount, otherAccount])
  assert.equal(
    new Set([mainAccount.email, otherAccount.email, longAccount.email]).size,
    3,
  )
  assert.ok(longAccount.email.length > 28)
})

test('the example update screen uses the stage 1 version and build', () => {
  assert.equal(mockVersion, '0.1（478）')
})
