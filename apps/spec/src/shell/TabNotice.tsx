import { copy } from '@honome/copy'
import { noticeEmail } from '@honome/design'
import { breakableEmail } from '../components/email'
import { Overlay } from '../components/Overlay'
import { Toast } from '../components/Toast'
import { bookPages } from '../frame/pages'
import { contentWidth, useScreen } from '../frame/screen'
import {
  type ArrangeStep,
  type Said,
  updateRecords,
  useRecords,
} from '../mock/records'
import { clearSignedInNotice, useSession } from '../mock/session'

/** What is told of the records. */
const tellings: Readonly<Record<Exclude<Said, 'kept' | ArrangeStep>, string>> =
  {
    removed: copy.strip.removed,
    removedInRoll: `${copy.strip.removed}${copy.strip.removedInRoll}`,
    rollFailed: copy.strip.rollFailed,
  }

/** What was done in 品をまとめる・分ける or by 品を足す, in words. */
function stepWords({ kind, count }: ArrangeStep): string {
  if (kind === 'add') return `${count}${copy.write.added}`
  if (kind === 'pair') return copy.arrange.didPair
  if (kind === 'apart') return copy.arrange.didApart
  if (kind === 'merge') return copy.arrange.didMerge
  const did = kind === 'split' ? copy.arrange.didSplit : copy.arrange.didMove
  return `${count}${did}`
}

/**
 * What just happened, told over the tabs in a toast (作り手の指摘、2026-12-27): which account was
 * signed in with, that a dish was taken away or meals were arranged, that カメラロール did not take a photo. The strip
 * keeps to the meal. On a book it stands over the right page, as where signing in tells.
 */
export function TabNotice() {
  const screen = useScreen()
  const { said } = useRecords()
  const { signedInAs, created } = useSession()
  const signed = created ? copy.signIn.created : copy.signIn.signedIn
  const text = signedInAs
    ? `${breakableEmail(noticeEmail(signedInAs))} ${signed}`
    : said && said !== 'kept'
      ? typeof said === 'object'
        ? stepWords(said)
        : tellings[said]
      : undefined
  if (!text) return null
  return (
    <Overlay>
      <Toast
        key={text}
        text={text}
        page={
          bookPages(screen)?.right ?? { left: 0, width: contentWidth(screen) }
        }
        onClose={() =>
          signedInAs ? clearSignedInNotice() : updateRecords({ said: null })
        }
      />
    </Overlay>
  )
}
