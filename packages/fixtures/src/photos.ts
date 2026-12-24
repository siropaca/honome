/**
 * The mock's sample photos: food and drink of Unsplash, shown by address (nothing is kept in the
 * repository), the same ones the v0.1 prototype shows. Taken as HONOME's camera takes them, 3:4.
 */

/** One sample photo. */
export interface SamplePhoto {
  /** Its name in the mock. */
  readonly key: string
  /** Its id on Unsplash's image server. */
  readonly source: string
}

/**
 * Makes a sample photo.
 * @param key - Its name in the mock.
 * @param source - Its id on Unsplash's image server.
 * @returns The photo.
 */
function sample(key: string, source: string): SamplePhoto {
  return { key, source }
}

/** Every sample photo of the mock. */
export const samplePhotos = {
  latte: sample('latte', '1769775529747-107551aec610'),
  toast: sample('toast', '1525351484163-7529414344d8'),
  yogurt: sample('yogurt', '1501959915551-4e8d30928317'),
  fruit: sample('fruit', '1771733689250-b4c9c53f5b73'),
  tea: sample('tea', '1606377695906-236fdfcef767'),
  coffee: sample('coffee', '1759259639356-7c6e74eed1ec'),
  yakitori: sample('yakitori', '1775379995350-43098b52d8ed'),
  sashimi: sample('sashimi', '1743653258526-84f0245660c5'),
  izakaya: sample('izakaya', '1766762462673-85a4dbfff363'),
  gyoza: sample('gyoza', '1588182728399-e8f2df121744'),
  beer: sample('beer', '1785735011426-d956e6a21f78'),
  ramen: sample('ramen', '1614563637806-1d0e645e0940'),
  udon: sample('udon', '1763905145546-60bacfea6c9f'),
  redWine: sample('redWine', '1610458034932-dc165f29499e'),
  pouredWine: sample('pouredWine', '1553361371-9b22f78e8b1d'),
  wineByLamp: sample('wineByLamp', '1709240450554-42021efed4fc'),
  sour: sample('sour', '1609951651556-5334e2706168'),
  herbCocktail: sample('herbCocktail', '1514362545857-3bc16c4c7d1b'),
  whisky: sample('whisky', '1649640547107-6bf197e3a30f'),
  spritz: sample('spritz', '1762883469122-c15463bbce28'),
  homeBreakfast: sample('homeBreakfast', '1623837543969-a980ab06b71e'),
} as const satisfies Readonly<Record<string, SamplePhoto>>

/** How wide a photo is asked for: full in the camera, or as a small print. */
export type PhotoCut = 'whole' | 'print'

/**
 * The address of a sample photo.
 * @param photo - The photo.
 * @param cut - The whole 3:4 photo, or a square print of it.
 * @returns Its address.
 */
export function samplePhotoUri(photo: SamplePhoto, cut: PhotoCut): string {
  const size = cut === 'whole' ? 'w=900&h=1200' : 'w=360&h=360'
  return `https://images.unsplash.com/photo-${photo.source}?${size}&fit=crop&crop=entropy&q=72&auto=format`
}
