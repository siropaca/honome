import type { PhotoRecord } from '@honome/api'

/** Prefixes synthetic transfer bytes with the signature for the declared format. */
export function addPhotoFixtureSignature(
  bytes: Uint8Array,
  mediaType: PhotoRecord['photo']['mediaType'] = 'image/heic',
) {
  const signature = {
    'image/heic': Buffer.from(
      '00000018667479706d696631000000006d69663168656963',
      'hex',
    ),
    'image/jpeg': Buffer.from('ffd8ff', 'hex'),
    'image/png': Buffer.from('89504e470d0a1a0a', 'hex'),
  }[mediaType]
  return Buffer.concat([signature, bytes])
}
