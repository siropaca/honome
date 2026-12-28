/** Immutable text and display order for the second welcome bundle. */
export const draftTwoCopy = {
  draft: '仮の版',
  terms: {
    title: '利用規約',
    lead: 'HONOME を使うときの約束を、短くまとめた仮の版です。初版ができたら、あらためて同意をお願いします。',
    sections: {
      app: {
        heading: 'HONOME について',
        body: 'HONOME は、口にしたものを一品ずつ記録するアプリです。いまは試しの版で、中身が変わったり、使えない時間があったりします。',
      },
      account: {
        heading: 'アカウント',
        body: 'Google のアカウントでログインして使います。ログインしたアカウントごとに、HONOME のアカウントが1つできます。ほかの人のアカウントでは、ログインしないでください。',
      },
      records: {
        heading: '記録',
        body: '記録したものは、あなたのものです。HONOME は、プライバシーポリシーに書いた使い道にだけ使います。記録はサーバーに保存し、毎日写しを作って故障に備えます。写真の写しは作りません。また、試しの版のため、不具合で一部が欠けることもあります。大事な写真は、カメラロールにも保存しておいてください。',
      },
      manners: {
        heading: 'してほしくないこと',
        body: 'アプリやサーバーに無理な負担をかけることと、ほかの人の権利を傷つける写真や言葉を記録することは、しないでください。',
      },
      changes: {
        heading: '約束を変えるとき',
        body: 'この約束を変えるときは、アプリでお知らせし、あらためて同意をお願いします。',
      },
    },
  },
  privacy: {
    title: 'プライバシーポリシー',
    lead: 'HONOME が預かるものと、その使い道を、短くまとめた仮の版です。初版ができたら、あらためて同意をお願いします。',
    sections: {
      now: { part: 'いま預かるもの' },
      account: {
        heading: 'アカウント',
        body: 'ログインした Google のアカウントを見分けるための番号と、メールアドレスを預かります。ログインと、お問い合わせへのお返事に使います。名前とプロフィールの写真は、保存しません。',
      },
      login: {
        heading: 'ログインの記録',
        body: 'ログインした日時、最後に使った日時、端末の種類、アプリのバージョンを預かります。ログインした状態を保つことと、不正なアクセスを調べるのに使います。ログアウトしてから30日で消えます。ログアウトしないまま1年使わなかったときは、そこから30日で消えます。',
      },
      consent: {
        heading: '同意の記録',
        body: 'どの使い道に、どの版の文で同意したかを、続けるボタンを押した時刻と、サーバーに届いた時刻と一緒に預かります。',
      },
      records: {
        heading: '記録したもの',
        body: '写真、撮った時刻と場所、選んだ場所や入れた店の名前を預かります。写真は撮ったままの大きさで預かり、写真に含まれる時刻や位置の情報も一緒に預かります。記録には、撮ったときのタイムゾーン、アプリのバージョン、アプリを入れるごとに作る番号も付きます。場所には、位置のずれの目安と、家として選んだことも含まれます。カメラロールに保存したときは、カメラロールの中での写真の番号も預かります。記録を見返したり、食事ごとにまとめたりする、HONOME の機能に使います。地域の名前は iPhone の中で調べるので、そのために位置を外部へ送ることはありません。',
      },
      removed: {
        heading: '記録から外したもの',
        body: '品を記録から外すと、サーバーにある品の情報は、外したことが届いたときに消えます。写真は、届いてから30日以内に消えます。外した品がほかの端末から戻らないように、外したことと時刻は、アカウントを削除するまで預かります。',
      },
      usage: {
        heading: '使い方の記録',
        body: 'アプリやカメラを開いた、撮った、保存した、場所を変えた、記録から外したなどの操作と、カメラや位置情報などの許可への答えを、その時刻と一緒に預かります。写真、店の名前、位置は入りません。アプリを良くするのに使い、1年で消えます。',
      },
      crashes: {
        heading: 'アプリが落ちたときの記録',
        body: 'アプリが落ちたときに、その時刻、端末の機種、iOS とアプリのバージョン、アプリのどこで不具合が起きたかを、アカウントと結び付けて預かります。不具合を直すのに使い、1年で消えます。',
      },
      server: {
        heading: 'サーバーの記録',
        body: 'HONOME のサーバーとやり取りした時刻、アカウントの番号、端末の種類、アプリのバージョンと配り方を預かります。IP アドレスは、ログインするとき、ログインした状態を更新するとき、ログアウトするとき、アプリのバージョンを確認するときだけ預かります。不具合や不正なアクセスを調べるのに使い、7日で消えます。',
      },
      later: { part: 'これから預かるもの' },
      preferences: {
        heading: '品の名前と好み',
        body: '品の名前、好み、メモなどを記録できるようになったら、それも預かります。記録を見返したり、好みを知らせたりする、HONOME の機能に使います。',
      },
      storage: { part: '預ける会社と、写し' },
      providers: {
        heading: 'データを預ける会社',
        body: '預かったものは、次の会社のサービスに保存します。どれも米国の会社です。Cloudflare には、写真とサーバーの記録を預けます。保存する場所は、日本に限りません。PlanetScale には、アカウント、記録、使い方の記録などのデータベースを預けます。保存する場所は東京です。Google には、ログインの手続きのほか、データベースの写しを預けます。保存する場所は東京です。',
      },
      backups: {
        heading: '写しの期間',
        body: '故障に備えて、データベースの写しを毎日作り、30日保管します。消した情報も、写しの中には最長で約1か月あり、そのあと消えます。写真の写しは作りません。',
      },
      uses: { part: '預かったものの使い道' },
      ai: {
        heading: '外部の AI に送るとき',
        body: '種類を判定するため、写真を外部の AI に送ります。送る前に、写真に含まれる位置情報を消します。AI の会社は、写真を自分の学習に使わない所を選びます。設定で止められます。',
      },
      improve: {
        heading: '判定を良くするのに使うとき',
        body: 'AI が判定した種類と、あなたが編集した種類を、写真と一緒に、HONOME の判定を良くするのに使います。そのときは、写真に含まれる位置情報を消し、人の顔が写った写真は使いません。メモも使いません。設定で止められます。',
      },
      others: {
        heading: 'ほかへ渡すとき',
        body: '預かったものを、広告に使ったり、売ったりしません。外部の AI には、種類の判定のためだけに写真を渡します。',
      },
      deleting: {
        heading: '消すとき',
        body: 'アカウントの削除は、これからできるようにします。削除すると、預かったものを消します。データベースの写しの中のものも、約1か月で消えます。',
      },
    },
  },
} as const

/** The exact document versions and purposes of the second welcome bundle. */
export const draftTwoBundle = {
  id: 'welcome-draft-2',
  promptDoc: 'welcome_consent',
  promptVersion: 'draft-1',
  termsVersion: 'draft-2',
  privacyVersion: 'draft-2',
  purposes: ['terms', 'privacy', 'photo_ai', 'improve'],
} as const

/** Collects the headings and paragraphs in display order for registration. */
export function legalBody(
  draft: string,
  doc: {
    title: string
    lead: string
    sections: Readonly<
      Record<string, { part: string } | { heading: string; body: string }>
    >
  },
): string[] {
  return [
    draft,
    doc.title,
    doc.lead,
    ...Object.values(doc.sections).flatMap((section) =>
      'part' in section ? [section.part] : [section.heading, section.body],
    ),
  ]
}

export const draftTwoDocuments = {
  terms: {
    version: draftTwoBundle.termsVersion,
    ordinal: 2,
    body: legalBody(draftTwoCopy.draft, draftTwoCopy.terms),
  },
  privacy: {
    version: draftTwoBundle.privacyVersion,
    ordinal: 2,
    body: legalBody(draftTwoCopy.draft, draftTwoCopy.privacy),
  },
} as const
