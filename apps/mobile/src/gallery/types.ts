import type { ReactNode } from 'react'
import type { TabKey } from '../components/TabBarStandIn'
import type { MockState } from '../mock/store'

/** Areas of the gallery, following the screen map. */
export type GalleryArea =
  | 'parts'
  | 'record'
  | 'days'
  | 'taste'
  | 'friends'
  | 'search'
  | 'settings'
  | 'onboarding'

/** Names of the areas, in the order the gallery shows them. */
export const areaTitles: Readonly<Record<GalleryArea, string>> = {
  parts: '部品 (印・札・順位・記号・ロゴ)',
  days: '日々',
  record: '記録 (帯・カメラ・シート)',
  taste: '好み・種類のページ・しるし',
  search: '検索',
  friends: '友だち',
  settings: '設定・お知らせ',
  onboarding: 'はじめて・空の画面',
}

/**
 * Parts drawn on every frame that have been redesigned since this prototype, by stage. Once a
 * stage's spec is OK, the spec mock is the source for them and these frames are an old draft
 * (docs/schedule.md). Screens of their own that move later are marked on their entries.
 */
export const movedToSpec: readonly {
  readonly stage: number
  readonly parts: string
}[] = [
  {
    stage: 0,
    parts:
      'タブバー、各タブの最初のページのロゴと大きな題、記録がまだのときの帯、ホーム画面のアイコン',
  },
]

/** How a frame is drawn: paper and text size. */
export type GalleryVariant = 'light' | 'dark' | 'large'

/** One screen (or one state of a screen) in the gallery. */
export interface GalleryEntry {
  /** Unique id, also the anchor (#days-day). Matches the screen map ids where one exists. */
  readonly id: string
  readonly area: GalleryArea
  /** Title as on the screen map (日々 (日), 種類のページ ...). */
  readonly title: string
  /** One line on what this frame shows (state, rule). */
  readonly note?: string
  /** Draw the tab bar and the strip over the screen, with this tab selected. */
  readonly tab?: TabKey
  /** A newcomer: no friends and no notices yet (the tab badge stays empty). */
  readonly fresh?: boolean
  /** White status bar (camera, photo views). */
  readonly lightStatus?: boolean
  /** Which variants to draw. Defaults to all four. */
  readonly variants?: readonly GalleryVariant[]
  /** Draws the screen from the mock state. Must not depend on the router. */
  readonly render: (state: MockState) => ReactNode
  /**
   * Draws the screen opened like a book (iPhone Duo, open inner screen held sideways): usually a
   * Spread of the tab's list and what it opened. Without it, the book draws `render` stretched
   * and says that its spread is not designed yet.
   */
  readonly wide?: (state: MockState) => ReactNode
  /**
   * The tab whose bar and strip go with the spread, when it differs from `tab`: a sheet on an
   * iPhone that is a page of the spread keeps the bars (その場所の食事 beside the map), and null
   * hides them (the thread, which has its own composer at the bottom, hides them as on an iPhone).
   */
  readonly wideTab?: TabKey | null
  /** Change the mock state for this frame (empty states, a kept record ...). */
  readonly state?: (state: MockState) => MockState
}
