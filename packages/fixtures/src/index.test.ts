import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  accountsOnPhone,
  longAccount,
  mainAccount,
  mockVersion,
  otherAccount,
  samplePhotos,
  samplePhotoUri,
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

test('every sample photo is another photo, whole in 3:4 and square as a print', () => {
  const photos = Object.entries(samplePhotos)
  for (const [key, photo] of photos) assert.equal(photo.key, key)
  assert.equal(new Set(photos.map(([, p]) => p.source)).size, photos.length)
  assert.match(samplePhotoUri(samplePhotos.latte, 'whole'), /w=900&h=1200/)
  assert.match(samplePhotoUri(samplePhotos.latte, 'print'), /w=360&h=360/)
})
