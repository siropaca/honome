import { draftOneBundle, draftOneDocuments } from './legal-draft-1.ts'

/**
 * 言葉の元: every word the app shows or reads out, in one place. The spec mock (apps/spec) reads
 * it as it is, and the iOS app reads it through the String Catalogs that apps/ios/Scripts/gen-ios.ts
 * writes from `copyTable`, so both say the same words. The rules for the words are in AGENTS.md
 * ("アプリの中の言葉") and their setting in docs/design/direction.md ("組版"). The mock's own tools
 * (the desk view's switches, the gallery) are not the app and keep their words apart
 * (apps/spec/src/frame/labels.ts), and so do the development build's own screens
 * (`developmentCopy`).
 */
export const copy = {
  /**
   * The tabs. The bar shows their symbols only; these names are read out, and shown under the
   * symbols at the accessibility text sizes (navigation.md).
   */
  tabs: {
    days: '日々',
    library: 'ライブラリ',
    friends: '友だち',
    search: '検索',
  },
  /**
   * The titles of the tabs' first pages: large titles under the logo on ライブラリ, 友だち and
   * 検索. 日々 shows none (its page opens on the days), but its title is still read out, so
   * VoiceOver users hear which page they are on.
   */
  titles: {
    days: '日々',
    library: 'ライブラリ',
    friends: '友だち',
    search: '検索',
  },
  /** The logo at the top left of each tab's first page, as read out (its reading, AGENTS.md). */
  logo: 'ほのめ',
  /** The app's name under its icon on the home screen (docs/design/logo/README.md). */
  appName: 'HONOME',
  /**
   * How the app's name under its icon is read out (iOS CFBundleSpokenName): its reading, as the
   * letters alone do not say how to read them (AGENTS.md "アプリの中の言葉").
   */
  appNameSpoken: 'ほのめ',
  /** Read out before the title and reason in a caution on paper (patterns.md). */
  caution: '注意',
  /** いまの食事の帯 (recording.md "いまの食事の帯 (中身と ＋)"). */
  strip: {
    /**
     * Before the first record: points to the gold ＋. Shown only: VoiceOver reads the ＋'s hint
     * instead, so "プラス" and "記録する" are not heard as two things.
     */
    empty: '＋から、食べたもの、飲んだものを記録できます。',
    /** The gold ＋, as read out. */
    add: '記録する',
    /** The gold ＋'s hint, read out after its label. */
    addHint: '食べたもの、飲んだものを記録できます。',
    /**
     * In place of the words that point to the ＋, while the records of the account come from the
     * server (installed again, a second iPhone): they are not gone, and there may be some.
     */
    restoring: '記録を受け取っています…',
    /** The strip with a meal in it opens the meal's sheet, as read out after its words. */
    openHint: 'この食事の写真を見られます。',
    /** Just after 保存. */
    kept: '保存しました',
    /** The last dish of a meal was taken away; then, where the photo is in カメラロール. */
    removed: '記録から外しました。',
    removedInRoll: '写真はカメラロールにあります。',
    /** After 保存しました, when カメラロール did not take the photo: the record itself is safe. */
    rollFailed:
      '記録は保存しました。写真はカメラロールに保存できませんでした。',
  },
  /** A meal, as the strip, the camera and the meal's sheet name it (recording.md). */
  meal: {
    /** The next shot goes into this meal. */
    now: 'いまの食事',
    /** The next shot starts another meal. */
    earlier: '前の食事',
    /** The next shot starts a meal. */
    fresh: '新しい食事',
    today: '今日',
    yesterday: '昨日',
    /** After the numbers of a day before yesterday (11月25日). */
    month: '月',
    day: '日',
    /** After a number: how many dishes (2品), and which dish it is (2品目). */
    dishes: '品',
    dishOrder: '品目',
    /** A photo of the meal, as read out before its time. */
    photo: '写真',
    /** The last photo kept, as read out. */
    latest: '最後に撮った写真',
    add: '品を足す',
    /** Pressing a photo opens it over the whole screen: its hint, read out after its label. */
    showHint: '大きく表示します。',
    /** 「…」 beside the time under a photo, as read out after which photo it is. */
    more: 'メニュー',
    /**
     * In the menu of 「…」, and what it asks before it does. Not 消す, which sounds as if the photo
     * in カメラロール went too.
     */
    remove: '記録から外す',
    removeAsk: 'この品を記録から外しますか？',
    removeNote: '写真も消え、元には戻せません。',
    /** The photo was written into カメラロール too. */
    removeNoteInRoll:
      'カメラロールの写真は、そのまま残ります。記録は元に戻せません。',
    removeYes: '外す',
    removeNo: 'キャンセル',
    /** After the time under a photo: when it was taken, not when the meal began (21:46に撮影). */
    takenAt: 'に撮影',
    /** The record is on this iPhone only: beside the time, on the strip and under the photo. */
    unsent: '未送信',
    /**
     * The caution over the photos while a dish is on this iPhone only: what not to do, and under
     * it why, after the number of those dishes (3品は、まだ…).
     */
    unsentTitle: 'アプリを削除しないでください',
    unsentNote:
      'は、まだこの iPhone にだけあります。インターネットにつながると、自動で送ります。',
    removeFailed: '記録から外せませんでした',
    removeFailedNote:
      'iPhone の空き容量が足りません。記録はそのままです。空きを作ってから、もう一度お試しください。',
    /** 場所を変更 from the sheet could not be written on the iPhone. */
    placeFailed: '場所を変更できませんでした',
    placeFailedNote:
      'iPhone の空き容量が足りません。場所は変更前のままです。空きを作ってから、もう一度お試しください。',
    ok: 'OK',
  },
  /**
   * One dish: the lines under its photo on the meal's sheet, and the card 編集する opens
   * (recording.md "編集するカード").
   */
  dish: {
    /** In the menu of 「…」 under a photo: opens the dish's card. */
    edit: '編集する',
    /** The fields, as read out, and the 好み over its four words once one is chosen. */
    name: '名前',
    memo: 'メモ',
    feeling: '好み',
    /**
     * In the place of what is not there yet: what pressing it does, not the bare name of the
     * field, which reads as if the dish were called 「名前」, and 「好み」 as 「好き」
     * (作り手の指摘、2026-12-27).
     */
    nameAdd: '名前を追加',
    memoAdd: 'メモを追加',
    feelingAdd: '好みを付ける',
    /**
     * Over the four words while none is chosen, as 日々 asks it (compare.md): after the dish's
     * name, or this dish while it has none. On its card the name stands right over it.
     */
    feelingAskThis: 'この品',
    feelingAskAfter: 'は、いかがでしたか？',
    feelingAsk: 'いかがでしたか？',
    feelingClear: '好みを外す',
    /** Read out after which dish it is, where its name or 好み is not there yet. */
    nameHint: '名前とメモを書けます。',
    feelingHint: '好みを選べます。',
    /** The place is the whole meal's, not of this dish alone. */
    place: '食事の場所',
    /** Keeps what was written, and closes the card. */
    done: '完了',
    /** Closes the card without it: asks first when something was changed. */
    cancel: 'キャンセル',
    discardAsk: '編集した内容を破棄しますか？',
    discardNote: '破棄した内容は、元に戻せません。',
    discardNo: '編集を続ける',
    discardYes: '破棄する',
    /** What was written could not be kept on the iPhone. */
    failed: '保存できませんでした',
    failedNote:
      'iPhone の空き容量が足りません。書いた文は、まだこの画面にだけあります。空きを作る前に、コピーしておくと安心です。',
    /** With only the 好み changed there is nothing to copy. */
    failedNoteFeeling:
      'iPhone の空き容量が足りません。空きを作ってから、もう一度お試しください。',
    failedAgain: 'もう一度保存する',
    failedCopy: 'コピーして閉じる',
    failedClose: '保存せずに閉じる',
    /** The dish was taken away on another phone while its card was open here. */
    gone: '記録から外されました',
    goneNote:
      'ほかの端末で、この品が記録から外されました。書いた文は保存できません。必要なら、コピーしてから閉じてください。',
    goneNoteFeeling: 'ほかの端末で、この品が記録から外されました。',
    goneCopy: 'コピーして閉じる',
    goneClose: '閉じる',
  },
  /** The menu of the gold ＋ (recording.md "いまの食事の帯"). */
  record: {
    shoot: '写真を撮る',
    pick: '写真を選択',
    noPhoto: '写真なしで記録',
  },
  /** The camera (recording.md "カメラ"). */
  camera: {
    shutter: '写真を撮る',
    flash: 'フラッシュ',
    finder: 'ファインダー',
    /**
     * Where the place will stand, before iOS has been asked for the position: the first line only
     * before the first record.
     */
    first: 'はじめての1枚を撮りましょう',
    firstNote: '位置情報を許可すると、お店ごとに写真をまとめられます。',
    /** The camera is not allowed. */
    denied: 'カメラを使えません',
    deniedNote:
      'iPhone の設定でカメラを許可すると、食べたもの、飲んだものを撮って記録できます。',
    openSettings: '設定を開く',
    /** No room to keep a photo, known before shooting. */
    full: '空き容量が足りません',
    fullNote:
      'このまま撮ると、写真を iPhone に保存できません。使っていないアプリや写真を削除して、空きを作ってください。',
    retry: 'もう一度試す',
    openFailed: 'カメラを開けませんでした。もう一度お試しください。',
  },
  /** The preview after the shutter (recording.md "プレビュー"). */
  preview: {
    photo: '撮った写真',
    retake: '撮り直す',
    more: 'その他',
    download: 'ダウンロード',
    downloaded: 'カメラロールに保存しました',
    downloadDenied: '写真への追加が許可されていません。',
    /** Allowed, but カメラロール did not take the photo; もう一度試す stands beside it. */
    downloadFailed: 'ダウンロードできませんでした。',
    save: '保存',
    /** Opened again after the app closed before 保存. */
    resumed: 'まだ保存していない写真です',
    /** Under it, after the day and the time it was taken (今日 8:47 に撮影しました). */
    takenAt: 'に撮影しました',
    /** The shot could not be written on the iPhone: it is only in this screen, and can be lost. */
    unwritten: 'iPhone の空き容量が足りません',
    unwrittenNote:
      '別のアプリに切り替えて空きを作り、戻ってから、もう一度お試しください。HONOME を終了すると、この写真は消えます。',
    retry: 'もう一度試す',
    /** 保存 could not be written: the photo is safe on the iPhone, but it is not a record yet. */
    keepFailed: '保存できませんでした',
    changeFailed: '変更できませんでした。もう一度お試しください。',
    keepFailedNote:
      'iPhone の空き容量が足りません。写真は消えていません。空きを作ってから、もう一度お試しください。',
  },
  /** Where the meal is (place.md): the button over the shutter, and the sheet that changes it. */
  place: {
    home: '家',
    none: '場所なし',
    /** While the position is being found. 保存 works meanwhile. */
    locating: '場所を調べています…',
    change: '場所を変更',
    noPosition: 'この写真には位置情報がありません',
    /** The same before the shutter, where there is no photo yet. */
    notFound: '現在地が分かりませんでした',
    notAllowed: '位置情報が許可されていません',
    /** The position is known, its area's name is not. */
    unnamed: '地域名が分かりませんでした',
    openSettings: '位置情報の設定を開く',
    field: '店名で検索',
    clear: '入力を消す',
    recorded: '以前記録した店',
    /** After a shop's name in the row that adds it. */
    addNote: 'この名前で店を追加します',
    /** Over the shops that match what is typed. */
    results: '検索の結果',
    /** はしご: the meal's place is decided. いまの食事 or 前の食事 goes first, the place's name between. */
    ladderBefore: 'は「',
    ladderAfter: '」です。ほかの場所を選ぶと、この品から新しい食事になります。',
    /** The meal's shop is not decided (家 can be chosen too): the number of its dishes goes between the two. */
    wholeBefore: '選んだ場所が、',
    wholeOf: 'の',
    wholeAfter: '品すべての場所になります。',
    /** 場所を変更 on the meal's sheet: the number of its dishes goes between the two. */
    mealBefore: 'いまの食事の',
    mealAfter: '品すべての場所が変わります。',
    areaHint: '店を選ばず、地域名で記録します。',
    /** In the tile of the area while it is being found. */
    areaLocating: '調べています…',
    noneHint: '場所を入れずに記録します。',
  },
  /** What iOS shows under its own questions: the reason, written by the app (Info.plist). */
  permission: {
    camera: '食べたもの、飲んだものを撮って記録します。',
    location: '撮った場所を、記録に入れます。',
    photos: '撮った写真を、カメラロールに保存します。',
  },
  /** The words set under the logo on ようこそ (docs/design/logo/README.md "添える言葉"). */
  tagline: '味の記録帳',
  /** The round glass buttons of the rows at the top of a page, as read out. */
  nav: {
    back: '戻る',
    close: '閉じる',
    /** Read after the name of the row the right page of a book has open (layouts.md "本の形"). */
    selected: '選択中',
  },
  /**
   * ようこそ, the one page shown the first time the app opens (onboarding.md "ようこそ"). The
   * sample day's names are a sample shown on the page, not a record.
   */
  welcome: {
    /** The title (the logo and the tagline), read out as one heading. */
    title: 'ほのめ、味の記録帳',
    /**
     * The three sample records, over two days, each set over its film when it comes to rest:
     * when and where on one line, what under it (the day and the time are numbers,
     * apps/spec/src/mock/welcome.ts). Home, a café and a bistro, a dish and a drink on its own;
     * the places' names are made up, and the dishes are named as a menu might name them
     * (作り手の判断、2026-12-21).
     */
    sample: {
      morning: { place: '家', name: 'ハニートースト' },
      noon: { place: '喫茶 こはく', name: '瀬戸内レモンのアイスティー' },
      night: { place: 'ビストロ ゆずりは', name: '森のきのこのポタージュ' },
    },
    /**
     * The moving sample as read out: one element, short, so one swipe passes it. The invitation
     * on the empty table is not read: it is part of the moving sample, and the still sample does
     * not show it.
     */
    sampleSpoken:
      '記録の見本です。12月21日の朝は家でハニートースト、昼は喫茶店でレモンのアイスティー、22日の夜はビストロできのこのポタージュを記録しました。',
    /**
     * Set across the middle of the screen on the empty table after the last dish, before the day
     * begins again. 「一口」 is said of a dish and of a drink alike, and 「次の」 lets one begin
     * with whatever comes next, not a dish chosen for it (作り手の判断、2026-12-21).
     */
    invitation: '次の一口から、始めましょう。',
    /** The control that stops the moving sample, and starts it again, as read out. */
    pauseSample: '見本の映像を止める',
    playSample: '見本の映像を再生する',
    /**
     * Google's sign-in button, in the words Google's branding guidelines allow ("Continue with
     * Google", localized). The Sign in with Apple button over it has the OS's own words.
     */
    google: 'Google で続ける',
    /**
     * The consent under the button (onboarding.md "同意", data.md "運営が使うとき"), cut where
     * the links to 利用規約 and プライバシーポリシー (legal.*.title) go.
     */
    consent: {
      before: '続けると、',
      and: 'と',
      after:
        'に同意したことになります。写真は AI に送って、種類を判定します。設定で止められます。',
    },
  },
  /**
   * Signing in, said by the button that started it (on ようこそ, and on ログインが切れました):
   * while it goes on, and what happened when it did not go through. Short, so they keep to two
   * lines, and not naming the buttons, which are right under them.
   */
  signIn: {
    /** While HONOME's server makes the account (or finds it, for someone coming back). */
    signingIn: 'ログインしています…',
    retry: 'もう一度試す',
    /** Opens Google's page again, to sign in with another account than the one chosen. */
    chooseAgain: 'アカウントを選び直す',
    /** The OS's alert or Google's page was cancelled. */
    cancelled: 'ログインをキャンセルしました。',
    /** Google did not sign in. */
    failed:
      'ログインできませんでした。少し時間をおいて、もう一度お試しください。',
    /** No connection when the button was pressed. */
    offline:
      'インターネットにつながっていません。つながってから、もう一度お試しください。',
    /** The connection went while the server made the account. */
    lostConnection:
      'ログインの途中で、インターネットが切れました。つながってから、もう一度お試しください。',
    /** HONOME's server did not answer. */
    serverDown:
      'HONOME のサーバーにつながりません。少し時間をおいて、もう一度お試しください。',
    /** Back on ようこそ after ログアウト, in the toast at the top. */
    signedOut: 'ログアウトしました。別のアカウントでもログインできます。',
    signOutFailed: 'ログアウトできませんでした。もう一度お試しください。',
    /** × on the toast at the top of a page that signs in, as read out. */
    closeNotice: '知らせを閉じる',
    /**
     * いまの食事の帯, for a beat after signing in, after the address signed in with
     * (「misaki@example.com でログインしました。」).
     */
    signedIn: 'でログインしました。',
    /**
     * The same, when signing in made a new HONOME account (the first time, or another account
     * than before): 「misaki@example.com で、新しいアカウントを作成しました。」.
     */
    created: 'で、新しいアカウントを作成しました。',
  },
  /** The account signed in with, wherever it is shown. */
  account: {
    /** Over the address: how it signs in. */
    google: 'Google でログイン中',
  },
  /** 設定 (the gear on 日々) and its アカウント (settings.md, onboarding.md "ログアウト"). */
  settings: {
    title: '設定',
    /** The gear at the top right of 日々, as read out. */
    open: '設定',
    /** × of 設定 where it covers both pages of the iPhone Duo, as read out. */
    close: '設定を閉じる',
    /** The section of the account on 設定. */
    accountSection: 'アカウント',
    /** The page of the account. */
    account: 'アカウント',
    accountNote:
      '記録は、このアカウントに保存されます。機種を変えても、同じアカウントでログインすると、記録が戻ります。',
    /** Over ログアウト: the way to another account, as signing in chooses one. */
    signOutNote:
      '別のアカウントで使うときは、ログアウトしてから、アカウントを選び直してください。',
    signOut: 'ログアウト',
    signOutQuestion: 'ログアウトしますか？',
    signOutMessage:
      'ログアウトしても、このアカウントに保存した記録は削除されません。',
    /**
     * ログアウト with something not sent yet, be it a record, a dish taken back or a place changed;
     * the number of dishes goes before the note.
     */
    unsentQuestion: 'まだ送っていない記録があります',
    unsentMessage:
      'の記録や変更を、まだ送っていません。ログアウトしても消えません。もう一度このアカウントでログインすると送ります。その前にアプリを削除すると、元に戻せません。',
    /** Added to unsentMessage when a photo was taken and not kept too. */
    unsavedMessage: 'ほかに、まだ保存していない写真が1枚あります。',
    /** Added to signOutMessage when only that is left: no record waits to be sent. */
    unsavedOnlyMessage:
      'まだ保存していない写真が1枚あります。もう一度このアカウントでログインすると、保存できます。',
    cancel: 'キャンセル',
  },
  /**
   * The sign-in has run out: shown in place of the tabs, when HONOME's server says so. Signing
   * in again goes back to the same account; changing accounts is done from 設定's ログアウト.
   */
  expired: {
    /** Also shown on a new iPhone restored from a backup, which remembers the account. */
    title: 'もう一度ログインしてください',
    /** The sign-in button here, in the words of Google's "Sign in with Google". */
    google: 'Google でログイン',
    body: '記録はなくなっていません。前と同じ Google のアカウントを選んでください。',
    account: 'ログインしていたアカウント',
    /** Another account than the earlier one was chosen on Google's page. */
    otherTitle: '前と違うアカウントです',
    otherBody: 'いつもの記録は、こちらにあります。',
    chosen: '選択したアカウント',
    chooseAgain: '前のアカウントを選び直す',
    /** For someone who cannot use the earlier account any more. */
    signOutNote:
      '前のアカウントが使えないときは、ログアウトすると、別のアカウントでログインできます。前のアカウントの記録は、移りません。',
    signOut: 'ログアウト',
  },
  /**
   * A build older than the least one the server accepts (tech/README.md "遠隔の切り替え"): it
   * asks for the new one, and cannot be closed. Said as the iPhone says it (アップデート,
   * バージョン). The same words for a build from the App Store and one installed directly; only
   * the way to the new build differs.
   */
  update: {
    title: 'アップデートしてください',
    body: '記録はなくなっていません。アップデートすると、続きから使えます。',
    appStore: 'App Store でアップデート',
    /**
     * The body for a build installed directly from a Mac, with no App Store page to open: the
     * way to the new build goes on from what the body says.
     */
    direct:
      '記録はなくなっていません。Mac から新しいバージョンを入れると、続きから使えます。',
    /** Over the build's version, for asking about it. */
    current: 'バージョン',
  },
  /**
   * 利用規約 and プライバシーポリシー, in the app. Until their first edition (before the family
   * gets the app, stage 18) they are drafts: short, plain, and asked again when the first
   * edition comes. Each section is a heading and a paragraph, in the order shown; a section
   * with only `part` starts a part of the document.
   */
  legal: {
    draft: '仮の版',
    terms: {
      title: '利用規約',
      /** × of the card, as read out. */
      close: '利用規約を閉じる',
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
      /** × of the card, as read out. */
      close: 'プライバシーポリシーを閉じる',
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
  },
} as const

/**
 * The words of the development build alone (行き先が開発, docs/tech/ios.md "プロジェクトの形"),
 * which sits on the same phone beside the app of every day: its name under the icon, how that is
 * read out, and the words of its own screens. Kept apart from `copy` so that the app of every day
 * carries none of them: the iOS app writes them into a String Catalog of their own
 * (Development.xcstrings), which the production destination leaves out of its build.
 */
export const developmentCopy = {
  /** The name under the development build's icon: the app's name with a mark. */
  appName: 'HONOME 開発',
  /** How the development build's name under its icon is read out. */
  appNameSpoken: 'ほのめ 開発',
  /** The quick action on the development build's icon that opens its screen. */
  open: '開発用の画面',
  /** The title of the development build's screen. */
  title: '開発用の画面',
  /** The section about the build that is running. */
  build: 'この版',
  /** The build number (CFBundleVersion). */
  buildNumber: '版の番号',
  /** The commit the build was made from. */
  commit: 'コミット',
  /** The builds installed on this phone, newest first. */
  history: '版の履歴',
  /** When the app, or a build of it, was first opened. */
  firstOpened: '初めて開いた日時',
  /** The reports MetricKit delivered (crashes, hangs). */
  reports: '落ちたときの記録',
  /** No report has come yet. */
  noReports: '落ちたときの記録はまだありません。',
  /** A file of the screen could not be read; the reason follows it. */
  unreadable: '読み込めませんでした。',
  /** Ends the app on purpose, to see that the report comes. */
  crash: 'わざと落とす',
  /** Asks before ending the app. */
  crashQuestion: 'アプリをわざと落としますか？',
  /** Ends the app. */
  crashConfirm: '落とす',
} as const

/** The four tabs, in the order of the tab bar. */
export type TabKey = keyof typeof copy.tabs

/** The paths to the words of a nested table of words, joined with dots. */
type CopyPaths<T, Prefix extends string = ''> = {
  readonly [K in keyof T & string]: T[K] extends string
    ? `${Prefix}${K}`
    : CopyPaths<T[K], `${Prefix}${K}.`>
}[keyof T & string]

/** The fixed id of a word: its path in `copy`, joined with dots (`tabs.days`, `strip.add`). */
export type CopyId = CopyPaths<typeof copy>

/** The fixed id of a word of the development build: its path in `developmentCopy`. */
export type DevelopmentCopyId = CopyPaths<typeof developmentCopy>

/** A nested table of words, as `copy` is. */
interface WordTree {
  readonly [key: string]: string | WordTree
}

/**
 * Flattens a nested table of words into ids and words.
 * @param tree - The table.
 * @param prefix - The path of the table, with its trailing dot.
 * @returns Each word under its id, in the order of the table.
 */
function flatten(tree: WordTree, prefix: string): Array<[string, string]> {
  return Object.entries(tree).flatMap(([key, value]) =>
    typeof value === 'string'
      ? [[`${prefix}${key}`, value] as [string, string]]
      : flatten(value, `${prefix}${key}.`),
  )
}

/**
 * Every word under its fixed id, flat (`tabs.days` → 日々): the form other platforms read, as
 * the String Catalogs of the iOS app.
 */
export const copyTable = Object.fromEntries(flatten(copy, '')) as Readonly<
  Record<CopyId, string>
>

/** The words of the development build under their fixed ids, flat, as `copyTable`. */
export const developmentCopyTable = Object.fromEntries(
  flatten(developmentCopy, ''),
) as Readonly<Record<DevelopmentCopyId, string>>

/** The versions of the documents and the consent prompt currently shown on welcome. */
export const legalVersions = {
  terms: 'draft-2',
  privacy: 'draft-2',
  welcome_consent: 'draft-1',
} as const

/** Collects the legal text in the same order as the card presents it. */
function legalBody(doc: {
  title: string
  lead: string
  sections: WordTree
}): string[] {
  return [
    copy.legal.draft,
    doc.title,
    doc.lead,
    ...flatten(doc.sections, '').map(([, word]) => word),
  ]
}

/** Bodies in display order. Keep this order when registering or hashing the documents. */
export const legalDocuments = {
  terms: {
    version: legalVersions.terms,
    ordinal: 2,
    body: legalBody(copy.legal.terms),
  },
  privacy: {
    version: legalVersions.privacy,
    ordinal: 2,
    body: legalBody(copy.legal.privacy),
  },
  welcome_consent: {
    version: legalVersions.welcome_consent,
    ordinal: 1,
    body: [
      copy.welcome.consent.before,
      copy.legal.terms.title,
      copy.welcome.consent.and,
      copy.legal.privacy.title,
      copy.welcome.consent.after,
    ],
  },
} as const

/** The document versions and four purposes registered together for welcome sign-in. */
export const welcomeConsentBundle = {
  id: 'welcome-draft-2',
  promptDoc: 'welcome_consent',
  promptVersion: legalVersions.welcome_consent,
  termsVersion: legalVersions.terms,
  privacyVersion: legalVersions.privacy,
  purposes: ['terms', 'privacy', 'photo_ai', 'improve'],
} as const

/** Published documents in registration order, including versions no longer shown. */
export const publishedLegalDocuments = [
  ...Object.entries(draftOneDocuments),
  ...Object.entries(legalDocuments),
] as const

/** All published welcome bundles, including those used by in-flight attempts. */
export const publishedWelcomeBundles = [
  draftOneBundle,
  welcomeConsentBundle,
] as const
