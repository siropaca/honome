import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  deploymentReady,
  developmentConfigs,
} from '../scripts/development-config.ts'

test('missing deployment settings skip migration and deployment', () => {
  assert.equal(deploymentReady({}), false)
  assert.equal(
    deploymentReady({
      CLOUDFLARE_ACCOUNT_ID: 'test',
      CLOUDFLARE_API_TOKEN: 'test',
      DEV_HYPERDRIVE_ID: 'test',
      DEV_GOOGLE_CLIENT_IDS: 'test',
    }),
    false,
  )
})

test('the API can only reach photos through the private Worker', () => {
  const { api, photos } = developmentConfigs('0'.repeat(32))
  assert.deepEqual(api.hyperdrive, [
    { binding: 'DATABASE', id: '0'.repeat(32) },
  ])
  assert.deepEqual(api.services, [
    { binding: 'PHOTO_WORKER', service: 'honome-photos-dev' },
  ])
  assert.equal('r2_buckets' in api, false)
  assert.equal(photos.workers_dev, false)
  assert.equal(photos.preview_urls, false)
  assert.deepEqual(photos.r2_buckets, [
    { binding: 'PHOTOS', bucket_name: 'honome-dev-photos' },
  ])
  assert.deepEqual(api.triggers.crons, ['0 19 * * *'])
  assert.deepEqual(photos.triggers.crons, [])
})
