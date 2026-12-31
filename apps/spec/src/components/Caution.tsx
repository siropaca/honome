import { NoticeBox } from './NoticeBox'

/**
 * A caution on the paper (patterns.md "注意の囲み"): what is lost, or cannot be undone, if it is
 * passed over. What to do or not to do stands first, in bold, and why under it.
 */
export function Caution({
  title,
  note,
}: {
  readonly title: string
  readonly note: string
}) {
  return <NoticeBox icon="caution" title={title} note={note} caution />
}
