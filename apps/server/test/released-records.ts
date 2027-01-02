import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import {
  headers,
  photoRecord,
  photoTransferHeaders,
  type RecordEntry,
  type RouteName,
  readRecordsCommitRequest,
  removeRecordBody,
  routes,
  saveRecordBody,
  voidRemoveRecordBody,
  writeRecordBody,
} from '@honome/api'
import * as z from 'zod'
import { memoryPhotoStore } from '../scripts/memory-photos.ts'
import { addPhotoFixtureSignature } from '../scripts/photo-fixture.ts'
import type { Db } from '../src/deps.ts'
import { isPhotoCommand } from '../src/records/commit.ts'
import {
  matchesPhoto,
  type PhotoChecksum,
  type PhotoStore,
  photoKey,
} from '../src/records/photo-store.ts'
import { type Save, saveCapture, saveItem } from '../src/records/record-data.ts'
import { pickFromCapture } from './commit-cases.ts'
import { writtenItem } from './written-item-cases.ts'

type ReleasedRoute = NonNullable<
  ReturnType<import('@honome/api/released').ReleasedBuild['routes']['get']>
>
type Example = ReleasedRoute['examples'][number]

const savedExamples: unknown = JSON.parse(
  readFileSync(
    new URL(
      '../../../packages/api/examples/records-commit.json',
      import.meta.url,
    ),
    'utf8',
  ),
)
const saveExample = z
  .array(z.object({ request: routes['records-commit'].request }))
  .parse(savedExamples)
  .flatMap(({ request }) => request.operations)
  .find(({ kind }) => kind === 'save')
assert.ok(saveExample)
const captured = saveRecordBody.parse(JSON.parse(saveExample.body))

/** Replays example bodies verbatim by setting up their referenced server state first. */
export function releasedRecordFixture(
  name: RouteName,
  example: Example,
  db: Db,
  now: number,
) {
  if (
    !name.startsWith('records-') &&
    !name.startsWith('photos-') &&
    name !== 'usage-events'
  )
    return undefined
  const storage = memoryPhotoStore()
  const metadata = new Map<string, PhotoChecksum>()
  const fallback = { [headers.owner]: undefined, [headers.epoch]: undefined }
  const transfer =
    name === 'photos-content'
      ? photoTransferHeaders.parse(example.requestHeaders)
      : fallback
  const binary =
    name === 'photos-read'
      ? photoTransferHeaders.parse(example.responseHeaders)
      : transfer
  const previewSize =
    name === 'photos-read'
      ? routes[name].request.parse(example.request).size
      : undefined
  const input = z
    .object({ owner: z.uuid(), epoch: z.uuid().optional() })
    .parse(
      name === 'photos-content'
        ? { owner: transfer[headers.owner], epoch: transfer[headers.epoch] }
        : example.request,
    )
  const owner = input.owner
  const expiry = new Date(now + 60_000)

  /** Inserts a trusted fixture entry with the original source bytes. */
  async function seedEntry(
    entry: RecordEntry,
    fields: { itemId?: string; photoId?: string } = {},
  ) {
    await db.query(
      `insert into record_changes(account_id,seq,op,kind,body,digest,item_id,photo_id)
        values($1,$2,$3,$4,convert_to($5,'UTF8'),$6,$7,$8)
        on conflict (account_id,seq) do nothing`,
      [
        owner,
        entry.seq,
        entry.op,
        entry.kind,
        entry.body,
        entry.digest,
        fields.itemId,
        fields.photoId,
      ],
    )
  }
  /** Creates a fixture original reservation without changing the example request. */
  async function reserve(
    photo: {
      photoId: string
      sha256: string
      byteCount: number
      mediaType: string
    },
    itemId: string,
    saveId: string,
    state = 'reserved',
  ) {
    const key = photoKey({ owner, photoId: photo.photoId })
    await db.query(
      `insert into photo_objects(account_id,photo_id,item_id,save_id,object_key,sha256,
      byte_count,media_type,state,expires_at) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,
      [
        owner,
        photo.photoId,
        itemId,
        saveId,
        key,
        photo.sha256,
        photo.byteCount,
        photo.mediaType,
        state,
        expiry,
      ],
    )
  }
  /** Supplies the binary outside the JSON snapshot when testing transfers. */
  async function prepareBinary() {
    const wire = photoTransferHeaders.parse(binary)
    const photoId = wire[headers.photoId]
    const saveId = wire[headers.saveId]
    const byteCount =
      previewSize === undefined
        ? Number(wire['Content-Length'])
        : captured.photo.byteCount
    const mediaType =
      previewSize === undefined
        ? wire['Content-Type']
        : captured.photo.mediaType
    const bytes = addPhotoFixtureSignature(
      Buffer.alloc(byteCount, 'a'),
      mediaType,
    ).subarray(0, byteCount)
    const photo = {
      ...captured.photo,
      photoId,
      byteCount,
      mediaType,
      sha256: createHash('sha256').update(bytes).digest('hex'),
    }
    await reserve(
      photo,
      captured.item.itemId,
      saveId,
      name === 'photos-read' ? 'live' : 'reserved',
    )
    if (name === 'photos-read') {
      assert.equal(saveId, captured.saveId)
      const item = { ...captured, owner, link: { ...captured.link, photoId } }
      const original =
        mediaType === 'image/png'
          ? pickFromCapture({ ...captured, owner }, photo)
          : { ...item, photo: { ...photo, mediaType } }
      await db.transaction((sql) => saveCapture(sql, original))
      storage.objects.set(photoKey({ owner, photoId }), bytes)
    }
    return bytes
  }
  /** Sets up the earlier changes needed for this successful commit example. */
  async function prepareCommit() {
    const request = readRecordsCommitRequest(example.request)
    assert.ok(request.ok)
    const expected = routes['records-commit'].response.parse(example.response)
    for (const [i, body] of request.bodies.entries()) {
      const result = expected.results[i]
      const prior = result.entry
      switch (result.result) {
        case 'committed':
          if (body.kind === 'attach') {
            const written = writtenItem(
              owner,
              captured.membership.mealId,
              false,
              body.itemId,
            )
            await db.transaction((sql) =>
              saveItem(sql, writeRecordBody.parse(written)),
            )
          }
          if (isPhotoCommand(body) && !request.value.recordFirst) {
            const { photo, itemId, saveId } = photoRecord(body)
            await reserve(photo, itemId, saveId)
            metadata.set(photoKey({ owner, photoId: photo.photoId }), photo)
          } else if (body.kind === 'mealMemo' && body.memo.value !== null) {
            await db.transaction((sql) =>
              saveCapture(sql, {
                ...captured,
                owner,
                membership: { ...captured.membership, mealId: body.mealId },
              }),
            )
          } else if (
            body.kind === 'locate' ||
            body.kind === 'roll' ||
            body.kind === 'edit'
          ) {
            if (body.kind === 'edit')
              assert.equal(body.itemId, captured.item.itemId)
            else assert.equal(body.saveId, captured.saveId)
            await db.transaction((sql) =>
              saveCapture(sql, { ...captured, owner }),
            )
          }
          break
        case 'removed': {
          assert.ok(prior?.body)
          const removal = removeRecordBody.parse(JSON.parse(prior.body))
          await seedEntry(prior, { itemId: removal.itemId })
          await db.query(
            'insert into removed_items(account_id,item_id,op,removed_at,photo_id) values($1,$2,$3,$4,$5)',
            [
              owner,
              removal.itemId,
              removal.op,
              removal.removedAt,
              removal.photoId,
            ],
          )
          break
        }
        case 'alreadySaved': {
          assert.ok(prior?.body)
          const original: Save = saveRecordBody.parse(JSON.parse(prior.body))
          await db.transaction((sql) => saveCapture(sql, original))
          await seedEntry(prior, {
            itemId: original.item.itemId,
            photoId: original.photo.photoId,
          })
          break
        }
        case 'voidRemove': {
          assert.ok(prior?.body)
          const removal = voidRemoveRecordBody.parse(JSON.parse(prior.body))
          await seedEntry(prior, { itemId: removal.itemId })
          break
        }
        case 'purged':
          assert.ok(prior)
          await seedEntry(prior)
          break
      }
    }
  }
  return {
    owner,
    photos: {
      ...storage,
      inspect: async (target: Parameters<typeof storage.inspect>[0]) =>
        metadata.get(photoKey(target)) ?? storage.inspect(target),
      preview: async (target, expected) => {
        const actual = await storage.inspect(target)
        assert.ok(actual && matchesPhoto(expected, actual))
        assert.equal(previewSize, 512)
        const wire = photoTransferHeaders.parse(binary)
        return {
          state: 'ready',
          bytes: new ArrayBuffer(Number(wire['Content-Length'])),
        }
      },
    } satisfies PhotoStore & Pick<typeof storage, 'objects'>,
    prepare: async () => {
      const response = z
        .object({ epoch: z.uuid(), high: z.int() })
        .safeParse(example.response)
      await db.query('update restore_state set epoch=$1 where singleton', [
        input.epoch ??
          (response.success ? response.data.epoch : crypto.randomUUID()),
      ])
      if (response.success)
        await db.query(
          'insert into sync_heads(account_id,high) values($1,$2)',
          [owner, response.data.high],
        )
      switch (name) {
        case 'records-head': {
          const { cursor, anchor } = routes[name].request.parse(example.request)
          if (anchor)
            await seedEntry({
              seq: cursor,
              op: anchor,
              kind: 'purged',
              body: null,
              digest: null,
            })
          const { needPhotoIds } = routes[name].response.parse(example.response)
          for (const photoId of needPhotoIds)
            await reserve(
              { ...captured.photo, photoId },
              captured.item.itemId,
              captured.saveId,
              'missing',
            )
          break
        }
        case 'records-changes': {
          const { after, anchor } = routes[name].request.parse(example.request)
          if (anchor)
            await seedEntry({
              seq: after,
              op: anchor,
              kind: 'purged',
              body: null,
              digest: null,
            })
          for (const entry of routes[name].response.parse(example.response)
            .entries)
            await seedEntry(entry)
          break
        }
        case 'records-commit':
          await prepareCommit()
          break
        case 'photos-prepare': {
          const { state } = routes[name].response.parse(example.response)
          const photo = routes[name].request.parse(example.request)
          if (state === 'ready') metadata.set(photoKey(photo), photo)
          break
        }
        case 'photos-content':
          return prepareBinary()
        case 'photos-read':
          await prepareBinary()
          break
      }
      return undefined
    },
  }
}
