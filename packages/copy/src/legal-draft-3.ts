import { draftTwoBundle, draftTwoCopy } from './legal-draft-2.ts'

const previous = draftTwoCopy.privacy
const sections = previous.sections

/** The next privacy text, kept apart from the one shown before the current sign-in. */
export const draftThreePrivacy = {
  title: previous.title,
  lead: previous.lead,
  sections: {
    now: sections.now,
    account: sections.account,
    login: sections.login,
    consent: sections.consent,
    records: sections.records,
    preferences: {
      heading: '品の名前、好み、メモ',
      body: '品の名前、好み、品のメモ、食事のメモを預かります。好みで「付けない」を選んだことも預かります。変更したときは、変更した時刻と、変更する前の内容も一緒に預かります。記録を見返したり、好みを知らせたりする、HONOME の機能に使い、同じアカウントで使う端末の間で同期します。書きかけの文は、入力した端末の中だけにあります。食べ終えたあとに好みをお聞きしたときは、どの食事についていつお聞きし、いつ、どのように終えたかも預かります。ほかの端末で、同じ食事についてもう一度お聞きしないためです。',
    },
    removed: {
      heading: sections.removed.heading,
      body: '品を記録から外すと、サーバーにある品の情報は、外したことが届いたときに消えます。品の名前、好み、メモの、変更する前の内容も消えます。写真は、届いてから30日以内に消えます。食事のメモは、その食事の品をすべて外したときに消えます。外した品がほかの端末から戻らないように、外したことと時刻は、アカウントを削除するまで預かります。好みをお聞きした記録も、アカウントを削除するまで預かります。',
    },
    usage: {
      heading: sections.usage.heading,
      body: 'アプリやカメラを開いた、撮った、保存した、場所を変えた、名前や好み、食事のメモを付けた、好みをお聞きした、記録から外したなどの操作と、どの画面で好みを付けたか、カメラや位置情報などの許可への答えを、その時刻と一緒に預かります。写真、品や店の名前、メモの文、付けた好み、位置は入りません。アプリを良くするのに使い、1年で消えます。',
    },
    crashes: sections.crashes,
    server: sections.server,
    storage: sections.storage,
    providers: sections.providers,
    backups: sections.backups,
    uses: sections.uses,
    ai: sections.ai,
    improve: sections.improve,
    others: sections.others,
    deleting: sections.deleting,
  },
} as const

/** The registered bundle can advance independently of the active welcome bundle. */
export const draftThreeBundle = {
  ...draftTwoBundle,
  id: 'welcome-draft-3',
  privacyVersion: 'draft-3',
} as const
