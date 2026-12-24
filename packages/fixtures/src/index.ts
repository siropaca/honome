/**
 * The Google accounts of the mock: made-up people, shown on the stand-in of Google's page and
 * wherever the account signed in with is shown. Not the app's words (@honome/copy): in the app
 * they come from Google.
 */

/** One Google account, as Google's page lists it. */
export interface MockAccount {
  /** The name Google shows on its page (HONOME does not keep it). */
  readonly name: string
  readonly email: string
  /** The color of the round initial Google draws when there is no photo. */
  readonly tint: string
}

/** The account the mock signs in with. */
export const mainAccount: MockAccount = {
  name: '日向 美咲',
  email: 'misaki.hinata@gmail.com',
  tint: '#7B5E9E',
}

/** A second account on the same phone: the one chosen by mistake. */
export const otherAccount: MockAccount = {
  name: '日向 美咲',
  email: 'm.hinata.office@gmail.com',
  tint: '#2E7D6B',
}

/** An address as long as people have, to see that nothing is cut or pushed off. */
export const longAccount: MockAccount = {
  name: '日向 美咲',
  email: 'misaki.hinata.tabearuki.kiroku.2026@gmail.com',
  tint: '#7B5E9E',
}

/** The accounts Google's page lists, in its order. */
export const accountsOnPhone: readonly MockAccount[] = [
  mainAccount,
  otherAccount,
]

/** The version of the build the mock stands in for (shown on the update screen). */
export const mockVersion = '0.1（478）'

export {
  type PhotoCut,
  type SamplePhoto,
  samplePhotos,
  samplePhotoUri,
} from './photos.ts'
