import { draftOneBundle, draftOneDocuments } from './legal-draft-1.ts'
import {
  draftTwoBundle,
  draftTwoCopy,
  draftTwoDocuments,
  legalBody,
} from './legal-draft-2.ts'
import { draftThreeBundle, draftThreePrivacy } from './legal-draft-3.ts'

export { draftThreeBundle, draftThreePrivacy } from './legal-draft-3.ts'

/**
 * The app's words are defined here. The iOS app reads the String Catalogs generated from
 * `copyTable` by apps/ios/Scripts/gen-ios.ts. AGENTS.md ("アプリの中の言葉") defines the rules
 * for the wording, and docs/design/direction.md ("組版") defines its typography.
 * Development screens use `developmentCopy`.
 */
export const copy = {
  /**
   * The tabs. The bar shows their symbols only; these names are shown under the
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
   * 検索. 日々 shows none.
   */
  titles: {
    library: 'ライブラリ',
    friends: '友だち',
    search: '検索',
  },
  /** The app's name under its icon on the home screen (docs/design/logo/README.md). */
  appName: 'HONOME',
  /**
   * How the app's name under its icon is read out (iOS CFBundleSpokenName): its reading, as the
   * letters alone do not say how to read them (AGENTS.md "アプリの中の言葉").
   */
  appNameSpoken: 'ほのめ',
  /** いまの食事の帯 (recording.md "いまの食事の帯 (中身と ＋)"). */
  strip: {
    /**
     * Before the first record: points to the gold ＋.
     */
    empty: '＋から、食べたもの、飲んだものを記録できます。',
    emptyAfterRemoval: '＋から、新しい食事を記録できます。',
    /** The gold ＋ at the largest text size. */
    add: '記録する',
    /**
     * In place of the words that point to the ＋, while the records of the account come from the
     * server (installed again, a second iPhone): they are not gone, and there may be some.
     */
    restoring: '記録を読み込んでいます…',
    /** Just after 保存. */
    kept: '保存しました',
    /** The same after the number of meals, when the photos chosen made more than one. */
    keptMeals: '食分を保存しました',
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
    add: '品を足す',
    /**
     * In the menu of 「…」, and what it asks before it does. Not 消す, which sounds as if the photo
     * in カメラロール went too.
     */
    remove: '記録から外す',
    removeAsk: 'この品を記録から外しますか？',
    removeNote: '写真も消え、元には戻せません。',
    removeMemoNote: '写真と食事のメモも消え、元には戻せません。',
    removeMemoNoteInRoll:
      'カメラロールの写真は、そのまま残ります。記録と食事のメモは消え、元には戻せません。',
    /** The photo was written into カメラロール too. */
    removeNoteInRoll:
      'カメラロールの写真は、そのまま残ります。記録は元に戻せません。',
    /** In place of those, for a dish without a photo. */
    removeNoteNoPhoto: '記録は元に戻せません。',
    removeMemoNoteNoPhoto: '食事のメモも消え、元には戻せません。',
    /** Before those, for a dish of two photos or more: how many go with it (この品の写真9枚がすべて外れます。). */
    removePhotosBefore: 'この品の写真',
    removePhotosAfter: '枚がすべて外れます。',
    /** The same for dishes that became one, when any of them has no photo (まとめた2品がすべて外れます。). */
    removeJoinedBefore: 'まとめた',
    removeJoinedAfter: '品がすべて外れます。',
    removeYes: '外す',
    /** In the menu of 「…」 over a meal: the whole of it. */
    removeMeal: '食事を記録から外す',
    removeMealAsk: 'この食事を記録から外しますか？',
    /**
     * Under its photos: what goes with them, for how many of them are in カメラロール too (all,
     * none, some), and then where those stay. For dishes without a photo, as if all are.
     */
    removeMealNote: '好みとメモも消え、元には戻せません。',
    removeMealNoteNotInRoll: '写真、好み、メモも消え、元には戻せません。',
    removeMealNoteSomeInRoll:
      'カメラロールに保存していない写真、好み、メモは消え、元には戻せません。',
    removeMealInRoll: 'カメラロールの写真は、そのまま残ります。',
    /** Under each photo that is not in カメラロール, when only some of them are. */
    removeMealPhotoGoes: '写真も消えます',
    /** After the number of its dishes (5品を外す); for a meal of one dish, removeYes. */
    removeMealYes: '品を外す',
    removeNo: 'キャンセル',
    /** After the time under a photo: when it was taken, not when the meal began (21:46に撮影). */
    takenAt: 'に撮影',
    /** The record is on this iPhone only: beside the time, on the strip and under the photo. */
    unsent: '未同期',
    /**
     * The caution over the photos while something of a dish has not reached the server, be it the
     * photo or only a changed place: what not to do, and under it why, after the number of those
     * dishes (3品に、まだ…). 同期, not 送る, which does not say what is sent where (作り手の指摘、
     * 2026-12-27).
     */
    unsentTitle: 'アプリを削除しないでください',
    unsentNote:
      'に、まだ同期できていない内容があります。インターネットにつながると、自動で同期します。',
    removeFailed: '記録から外せませんでした',
    removeFailedNote:
      'iPhone の空き容量が足りません。記録はそのままです。空きを作ってから、もう一度お試しください。',
    /** 場所を変更 from the sheet could not be written on the iPhone. */
    placeFailed: '場所を変更できませんでした',
    placeFailedNote:
      'iPhone の空き容量が足りません。場所は変更前のままです。空きを作ってから、もう一度お試しください。',
    changedNote:
      '変更している間に、この食事の内容が変わりました。いまの内容をご確認ください。',
    tryAgainNote: 'もう一度お試しください。',
    ok: 'OK',
  },
  /** The days list and the pages for looking back at a meal. */
  days: {
    empty: '記録したものが、ここに並んでいきます。',
    storageTitle: '空き容量が足りません',
    storageBody: '端末の空き容量を増やしてから、もう一度お試しください。',
    /** Before the first record: written by hand over the ＋, its two lines broken after the 「、」. */
    startHere: 'ここから食べたもの、\n飲んだものを記録できます',
    monthYear: '年',
    memoAdd: '食事のメモを追加',
    /** On the menu of the meal, whether there is a memo yet or not. */
    memoEdit: 'メモを編集する',
    memoGone: '食事が記録から外されました',
    memoGoneNote: '書きかけを、必要ならコピーしてから閉じてください。',
    photoLoading: '写真を読み込んでいます…',
  },
  /**
   * What has not reached HONOME yet, or has not come back from it (sync.md). Each place answers
   * whether the records are safe and whether there is something to do. 同期, not 送る.
   */
  sync: {
    /** On the strip, while waiting is all there is to do (no signal, HONOME down for a while). */
    later: 'あとで同期します',
    /** The section on 設定. */
    section: '同期',
    /** After a number: how long it has not moved (3日、3週間、2か月), then what. */
    days: '日',
    weeks: '週間',
    months: 'か月',
    stuck: '、同期が止まっています',
    /** After the number of dishes: over 日々. */
    onlyHere: '品が、この iPhone にしかありません。',
    /** Why, on 設定: what is known of it. The second is only waited for. */
    offlineWhy: 'インターネットにつながると、自動で同期します。',
    downWhy: 'HONOME の側の不具合で止まっています。直ると、自動で同期します。',
    unknownWhy:
      '原因を確認できませんでした。通信環境を確認して、もう一度お試しください。',
    cautionTitle: 'アプリを削除しないでください',
    /** Before and after the number of dishes (…削除すると、23品の内容は…). */
    cautionBefore: '同期が終わる前に削除すると、',
    cautionAfter: '品の内容は元に戻せません。',
    now: '今すぐ同期',
    /** Over the photos of those dishes. */
    waiting: '未同期の品',
    /** After the number of dishes: some wait, and it has not been long. */
    waitingTitle: '品が未同期です',
    /** Before that, when all that waits is dishes taken off the record: nothing to lose. */
    removedWaitingBefore: '記録から外した',
    /** After the number of dishes: they are on their way. */
    syncing: '品を同期しています…',
    syncingNote:
      '途中でアプリを閉じても、次に開くと続きから同期します。機種を変えるのは、終わってからにしてください。',
    /** After the number of dishes: nothing waits. */
    done: '品すべてを同期できています',
    doneNote: '機種を変えても、同じアカウントでログインすると見られます。',
    /** Before the first record. */
    doneNone: 'すべて同期できています',
    /**
     * The sign-in has run out (its title and its button are those of `expired`): what still works,
     * and what does not. With dishes waiting, before and after their number. Once it has been long,
     * onlyHere.
     */
    expiredNote: '記録はできますが、同期は止まっています。',
    expiredWaitingBefore: '記録はできますが、',
    expiredWaitingAfter: '品が未同期です。',
    /** After the number of photos: taken on another iPhone, which has not sent them. */
    elsewhere: '枚の写真が、別の iPhone にあります',
    elsewhereShort: '撮影した iPhone で開くと、同期します。',
    elsewhereNote: '撮影した iPhone で HONOME を開くと、自動で同期します。',
    /** For someone who does not have that iPhone any more: only 日々 stops saying so. */
    elsewhereGone: 'その iPhone が手元にないとき',
    elsewhereGoneAsk: '日々の知らせを止めますか？',
    elsewhereGoneNote:
      '写真は、撮影した iPhone で HONOME を開くまで見られません。知らせを止めても、開くと自動で同期します。',
    elsewhereGoneYes: '止める',
    /** After the number of dishes: written by a newer HONOME than this one. */
    updateTitle: 'アップデートしてください',
    updateNote: '品を、このバージョンでは開けません。',
    /** In the place of a photo, small and large. */
    photoElsewhere: '別の iPhone',
    photoElsewhereTitle: 'この写真は、別の iPhone にあります',
    photoElsewhereNote: '撮影した iPhone で HONOME を開くと、ここに出ます。',
    photoLostTitle: 'この写真は、もう見られません',
    photoLostNote:
      '同期が終わる前に失われました。写真のほかは、そのまま見られます。',
    photoOffline: 'インターネットにつながると、写真を読み込みます。',
    photoDown: '写真を読み込めません。あとで自動で読み込みます。',
    /** On a new iPhone, in place of the days, while none of them can come. */
    listTitle: '記録を読み込めません',
    listOffline:
      '記録はなくなっていません。インターネットにつながると、自動で読み込みます。',
    listDown:
      '記録はなくなっていません。HONOME の側の不具合が直ると、自動で読み込みます。',
    /** In the box over the days, while the days are there and their photos cannot come. */
    photosTitle: '写真を読み込めません',
    photosOffline: 'インターネットにつながると、読み込みます。',
    photosDown: 'HONOME の側の不具合です。直ると、読み込みます。',
    /** A photo taken and not kept, which cannot be opened any more: said once. */
    unsavedLostTitle: '撮影した写真を開けませんでした',
    unsavedLostNote:
      '保存していない写真が1枚、失われました。保存した記録は、なくなっていません。',
  },
  /**
   * One dish: the lines under its photo on the meal's sheet, and the card 編集する opens
   * (recording.md "編集するカード").
   */
  dish: {
    /** In the menu of 「…」 under a photo: opens the dish's card. */
    edit: '編集する',
    feeling: '好み',
    /** In the name's place under a photo, in the letters of a name (作り手の指摘、2026-12-27). */
    unnamed: '名前なし',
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
    /**
     * The fifth answer, for a dish that is to have none (a dish of the family's, water); then in
     * the 好み's place under its photo. The same word in both, as with the four.
     */
    feelingDecline: '付けない',
    editingElsewhere: 'ほかの画面で編集中です',
    draftUnreadable: '前の書きかけを読み込めませんでした',
    discardAsk: '編集した内容を破棄しますか？',
    discardNote: '破棄した内容は、元に戻せません。',
    discardNo: '編集を続ける',
    discardYes: '破棄する',
    discardFailed: '編集した内容を破棄できませんでした',
    discardFailedNote: '次にアプリを開いたとき、書きかけがもう一度出ます。',
    discardFailedClose: '閉じる',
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
    textTooLong: '文が長いため保存できません',
    copyAll: '全文をコピー',
  },
  /**
   * 品をまとめる・分ける: the page that splits a meal, merges meals, and makes one dish of several. まとめる is
   * said of meals, and 1品にする of dishes, apart from the title.
   */
  arrange: {
    /**
     * Its title, and every way in: the menu of 「…」 over a meal and under a photo (with that dish
     * selected), and under the photos of the meal's sheet.
     */
    title: '品をまとめる・分ける',
    /** The title at the foot, over the meals of the same day right before and after. */
    wholeMeals: '食事をまるごとまとめる',
    /** Which of the two each is, under its place. */
    before: '前の食事',
    after: '次の食事',
    /** Beside one recorded before, opened from photos that are not recorded yet. */
    recorded: 'もう記録しています',
    merge: 'まとめる',
    split: '新しい食事に分ける',
    moveBefore: '前の食事に移す',
    moveAfter: '次の食事に移す',
    /** In their place once every dish of the meal is selected. */
    mergeBefore: '前の食事とまとめる',
    mergeAfter: '次の食事とまとめる',
    /** After the number of dishes selected (3品を1品にする). */
    pair: '品を1品にする',
    /** In its place while only one dish is selected. */
    pairNeeds: '1品にするには、もう1品選択してください',
    apart: '別々の品に戻す',
    /** Asked at the foot before meals of different places become one; where one is not a shop (家). */
    whichShop: 'どちらの店にしますか？',
    whichPlace: 'どちらの場所にしますか？',
    /** Asked at the foot before dishes of different names become one. */
    whichName: 'どの名前にしますか？',
    /** Beside these questions: goes back to what was at the foot. */
    back: '戻る',
    /**
     * iOS's alert before an action is done, as there is no way to undo it. Asked after the number of
     * dishes (2品を…) for askSplit, askMoveBefore, askMoveAfter and askPair. Where a place or a name
     * is asked at the foot, that answer is the confirmation, and no alert follows.
     */
    askSplit: '品を新しい食事に分けますか？',
    splitYes: '分ける',
    askMoveBefore: '品を前の食事に移しますか？',
    askMoveAfter: '品を次の食事に移しますか？',
    /** After the place of the other meal in 「. Nothing is said of a meal without a place. */
    moveNote: '」の食事に移します。',
    moveYes: '移す',
    askMergeBefore: '前の食事とまとめますか？',
    askMergeAfter: '次の食事とまとめますか？',
    mergeNote: '」の食事と、1つの食事になります。',
    askPair: '品を1品にしますか？',
    pairYes: '1品にする',
    askApart: '別々の品に戻しますか？',
    /** After the number of dishes it goes back to. */
    apartNote: '品に分かれます。',
    apartYes: '別々にする',
    askNo: 'キャンセル',
    /** What was done, in a toast: 分けました and 移しました after the number of dishes. */
    didSplit: '品を分けました',
    didMove: '品を移しました',
    didMerge: '食事をまとめました',
    didPair: '1品にしました',
    didApart: '別々の品に戻しました',
  },
  /** The menu of the gold ＋ (recording.md "いまの食事の帯"). */
  record: {
    shoot: '写真を撮る',
    pick: '写真を選択',
    noPhoto: '写真なしで記録',
  },
  /** 写真なしで記録: the page a name is written on, also for 品を足す of an earlier meal. */
  write: {
    /** Over the field, as 種類 will be beside its own. */
    name: '名前',
    ask: '何を口にしましたか？',
    /** Under it. Names any shop has, no product's. */
    example: '例: だし巻き、本日のブレンド、純米吟醸',
    /** Over 保存, until there is a name. */
    need: '名前を入れると、保存できるようになります',
    /** After the day of an earlier meal, in the switch's place (昨日の食事に足す). */
    addTo: 'の食事に足す',
    /** After the number of dishes, in a toast over the meal. */
    added: '品を追加しました',
    mealLoading:
      '食事を読み込んでいます。しばらくしてから、もう一度お試しください。',
    draftPending:
      '入力途中の記録があります。画面の下の＋から続きを入力できます。',
    discardAsk: '入力した内容を破棄しますか？',
    discardNo: '入力を続ける',
  },
  /** The page of the photos chosen: one or many, in their meals. */
  pick: {
    /** After a day before today, in the meal's title (昨日の新しい食事). */
    freshOn: 'の新しい食事',
    /** Beside 保存: back to iOS's picker, with the same photos chosen. */
    again: '再選択',
    /** In the menu of a dish. Nothing is recorded yet, so not 記録から外す. */
    leaveOut: '外す',
    /** In place of a dish left out, with the way back. */
    leftOut: 'この写真は記録しません',
    putBack: '戻す',
    /** A photo that is a dish already. It is not recorded again. */
    recorded: 'この写真はもう記録しています',
    showRecord: '記録を見る',
    /** Beside two photos that look the same. */
    similar: 'よく似ています',
    /** Under the place of today's meal, for photos without a date. */
    undated:
      '撮った日が分からないため、今日の食事になります。別の日の食事には、その食事の「品を足す」から追加できます。',
    /** The same where they go into いまの食事. */
    undatedNow: '撮った日が分からないため、いまの食事に入ります。',
    /** After the number of photos still coming from iCloud. */
    loading: '枚を読み込んでいます',
    /** After the number of photos that did not come. */
    unread: '枚を読み込めませんでした',
    /** The same of one photo, after its number in iOS's picker. */
    loadingOne: '枚目を読み込んでいます',
    unreadOne: '枚目を読み込めませんでした',
    /** Beside the count, while those photos are further down the page. */
    seeUnread: '見る',
    /**
     * Before the number of photos to save without: those that did not come, or those not here yet
     * while any is still coming.
     */
    saveWithoutAsk: '読み込めなかった',
    saveWithoutWaitingAsk: 'まだ読み込めていない',
    saveWithoutCount: '枚を外して保存しますか？',
    saveWithoutYes: '外して保存',
    /** Above 保存, while no photo of the page can be recorded. */
    needBack: '外した写真を戻すと、保存できるようになります',
    needOther: 'どの写真も、もう記録しています',
    needRead: '写真を読み込めると、保存できるようになります',
    /** Under 保存できませんでした. What the page holds stays on the iPhone. */
    saveFailedNote:
      'iPhone の空き容量が足りません。閉じても、選んだ写真と入力した内容は消えません。空きを作ってから、もう一度お試しください。',
    /** On the card of a dish without a photo, when the one chosen did not come. */
    photoUnread: '写真を読み込めませんでした',
    /** Under a photo opened large: to the next one, and out of the last. */
    next: '次へ',
    last: '閉じる',
  },
  /** The camera (recording.md "カメラ"). */
  camera: {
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
    retake: '撮り直す',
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
    /** The same for any other meal than いまの食事. */
    mealBeforeThis: 'この食事の',
    mealAfter: '品すべての場所が変わります。',
    /** In the tile of the area while it is being found. */
    areaLocating: '調べています…',
  },
  /** What iOS shows under its own questions: the reason, written by the app (Info.plist). */
  permission: {
    camera: '食べたもの、飲んだものを撮って記録します。',
    location: '食べた場所を、記録に入れます。',
    photos: '撮った写真を、カメラロールに保存します。',
  },
  /** The words set under the logo on ようこそ (docs/design/logo/README.md "添える言葉"). */
  tagline: '味の記録帳',
  /**
   * ようこそ, the one page shown the first time the app opens (onboarding.md "ようこそ"). The
   * sample day's names are a sample shown on the page, not a record.
   */
  welcome: {
    /**
     * The three sample records, over two days, each set over its film when it comes to rest:
     * when and where on one line, what under it. Home, a café and a bistro, a dish and a drink on its own;
     * the places' names are made up, and the dishes are named as a menu might name them
     * (作り手の判断、2026-12-21).
     */
    sample: {
      morning: { place: '家', name: 'ハニートースト' },
      noon: { place: '喫茶 こはく', name: '瀬戸内レモンのアイスティー' },
      night: { place: 'ビストロ ゆずりは', name: '森のきのこのポタージュ' },
    },
    /**
     * Set across the middle of the screen on the empty table after the last dish, before the day
     * begins again. 「一口」 is said of a dish and of a drink alike, and 「次の」 lets one begin
     * with whatever comes next, not a dish chosen for it (作り手の判断、2026-12-21).
     */
    invitation: '次の一口から、始めましょう。',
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
    /** The section of the account on 設定. */
    accountSection: 'アカウント',
    /** The page of the account. */
    account: 'アカウント',
    accountNote:
      '記録は、このアカウントに保存されます。機種を変えても、同じアカウントでログインすると、同期できた記録が戻ります。',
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
    unsentQuestion: '未同期の記録があります',
    unsentMessage:
      'の記録や変更を、まだ同期していません。ログアウトしても消えません。もう一度このアカウントでログインすると同期します。その前にアプリを削除すると、元に戻せません。',
    /** Added to unsentMessage when a photo was taken and not kept too. */
    unsavedMessage: 'ほかに、まだ保存していない写真が1枚あります。',
    /** Added to signOutMessage when only that is left: no record waits to be sent. */
    unsavedOnlyMessage:
      'まだ保存していない写真が1枚あります。もう一度このアカウントでログインすると、保存できます。',
    cancel: 'キャンセル',
    /** The last row, and the page it opens: whose data the names of the towns are made from. */
    sources: '地名の出典',
    sourcesNote:
      '記録に出る町の名前は、次の資料を HONOME が加工して作成したものです。',
    sourcesCensus:
      '「令和2年国勢調査 町丁・字等別境界データ」（総務省統計局）を加工して作成',
    sourcesCensusFrom:
      '出典：政府統計の総合窓口（e-Stat）\nhttps://www.e-stat.go.jp/',
    sourcesTowns:
      '「アドレス・ベース・レジストリ」（デジタル庁）を加工して作成',
    sourcesTownsFrom:
      '出典：デジタル庁\nhttps://www.digital.go.jp/policies/base_registry_address',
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
  legal: { ...draftTwoCopy, privacy: draftThreePrivacy },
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
  /** Opens the trial for the system photo picker. */
  photoTrial: '写真の選択の確認',
  /** The three ways to open the system picker. */
  photoPick: '選ぶ',
  photoReopen: '選んだまま開き直す',
  photoPickOne: '1枚だけ選ぶ',
  /** The raw result of the latest picker session. */
  photoResult: '今回返ってきたもの',
  photoReturned: '返った枚数',
  photoSameOrder: '前と同じ並び',
  photoAdded: '足された枚数',
  photoRemoved: '外れた枚数',
  photoSamePick: '前に選んだ写真の取り直し',
  photoNoReference: '比べる写真がまだありません',
  photoUnconfirmed: '確認できません',
  /** Whether the system was ever asked for access to the photo library. */
  photoAccess: '写真へのアクセスの許可',
  /** The facts a picked photo may carry. */
  photoNumber: '選択順',
  photoDate: '撮った日時',
  photoOffset: '時差',
  photoPlace: '位置',
  photoAccuracy: '位置の精度',
  photoFormat: '画像の形式',
  photoSize: '画像の大きさ',
  photoID: '写真の ID',
  photoPayload: '返ってきた中身',
  photoPreviousReceipt: '前に受け取ったときの記録です。',
  /** Whether the fact could be read. */
  photoRead: '読めた',
  photoMissing: '読めない',
  photoPresent: 'あり',
  photoAbsent: 'なし',
  /** Measurements and controls for a transfer. */
  photoReceipt: '受け取り',
  photoWaiting: '待ち',
  photoReceiving: '受け取り中',
  photoReceived: '受け取り済み',
  photoFailed: '失敗',
  photoStopped: '進みが止まりました',
  photoProgress: '進みを測れるか',
  photoMeasurable: '測れる',
  photoIndeterminate: '測れない',
  photoProgressChanges: '進みが変わった回数',
  photoLastProgress: '最後に進んだ時刻',
  photoElapsed: 'かかった秒数',
  photoAttempt: '試した回数',
  photoRetry: 'この写真を受け取り直す',
  /** Observed app and transfer events. */
  photoTimeline: '受け取りの記録',
  photoBackground: 'アプリが裏に回りました',
  photoForeground: 'アプリに戻りました',
  /** Comparisons against the previous bytes and the local database. */
  photoSameBytes: '前の中身との一致 (SHA-256)',
  photoPlaceChange: '前と比べた位置情報',
  photoPlaceAdded: '位置が加わりました',
  photoPlaceRemoved: '位置がなくなりました',
  photoUnchanged: '変わりません',
  photoRollMatch: 'カメラロールに入れた ID',
  photoDigestMatch: '記録した中身 (SHA-256)',
  photoMatches: '合う',
  photoDiffers: '合わない',
  photoNoDatabase: 'データベースなし',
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
  terms: draftThreeBundle.termsVersion,
  privacy: draftThreeBundle.privacyVersion,
  welcome_consent: draftThreeBundle.promptVersion,
} as const

/** Bodies in display order. Keep this order when registering or hashing the documents. */
export const legalDocuments = {
  terms: draftTwoDocuments.terms,
  privacy: {
    version: legalVersions.privacy,
    ordinal: 3,
    body: legalBody(copy.legal.draft, copy.legal.privacy),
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
export const welcomeConsentBundle = draftThreeBundle

/** Published documents in registration order, including versions no longer shown. */
export const publishedLegalDocuments = [
  ...Object.entries(draftOneDocuments),
  ...Object.entries(draftTwoDocuments),
  ['welcome_consent', legalDocuments.welcome_consent],
  ['privacy', legalDocuments.privacy],
] as const

/** All published welcome bundles, including those used by in-flight attempts. */
export const publishedWelcomeBundles = [
  draftOneBundle,
  draftTwoBundle,
  welcomeConsentBundle,
] as const
