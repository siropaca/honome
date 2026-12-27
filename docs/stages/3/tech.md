# 段 3 技術仕様 (名前と好みを付ける)

[仕様書](spec.md) を実現するために [段 2](../2/tech.md) に足す決まりを示す。

## 要点

- 名前とメモは別の欄で書き、確定ごとに控える。「完了」で好みと場所も一緒に保存する。
- 写真の下ではすぐに保存し、260 ms 以内の押し直しを一つの答えにする。
- 端末で欄ごとに文を合わせる。互いの編集を見ていないときだけ時刻で新旧を決める。

## 作るもの

帯から開くいまの食事と前の食事に、写真の下の名前と好み、「…」の「編集する」を足す。場所の変更はいまの食事に限る。次の食事が始まっても書きかけは元の品で終えられる。

新しい依存、外部サービス、契約、固定費はない。編集の分だけ保存量、写しと通信量が増える。

## 何を記録するか

### 品の編集 1 件

`packages/api/src/records.ts` の `outboundRecordKinds, recordBodies` に `edit` を足す。[共通の型](../2/tech.md#共通の値) で `/v1/records/commit` に単独で渡し、`changes` で同じ原文を返す。

```text
owner, op, kind="edit", itemId, installId, build, changedAt, offsetMin
name?    { value: text | null, parents: ID[] }
memo?    { value: text | null, parents: ID[] }
feeling? { value: Feeling | null, parents: ID[], answeredAt, surface }
```

- `op` は編集ごとの UUID v7、`installId` はインストールの UUID v4、`build` は正の整数。`changedAt` は「完了」か写真の下で選んだ時刻、`offsetMin` はそのときの時差 (±840 分)。
- 1〜3 欄を指定する。省略した欄は変えず、`value: null` で外す。指定した欄の中は全キー必須。`parents` は参照した同じ欄の編集 ID を重複なく昇順に並べ、初回は空配列にする。
- 名前の前後の空白は保存時に `String.trim` で落とす。空と「名前なし」は null。表示用の「名前なし」は保存も送信もしない。メモは長さ 0 だけ null とし、空白を保つ。CRLF、CR、U+2028、U+2029 を LF にそろえ、NUL と不正な Unicode は拒む。
- 好みは [Feeling](../../../packages/domain/src/model.ts) の 4 値。`answeredAt` は付けた、付け直した、外した瞬間。`surface` は `card` または `underPhoto` (好みだけを送る)。空でない文字列で持ち、日々の問いなど未知の値も両側でそのまま適用する。

### 端末の表と移行

`HONOMEStore/Migrations/v3.sql` を `SQLiteAccountDatabase.migrations` と `migrations.lock.json` に足す。GRDB の STRICT 表で、主キー (括弧内)、参照、索引の先頭に `account_id` を付ける。時刻と数は INTEGER、ID、文字と親の JSON 配列は TEXT。`?` は NULL 可。

- `item_edits(op)` は `item_id, install_id, build, changed_at, offset_min` を持つ。`items` を参照し、`item_id` に索引を置く。
- `item_texts(op, field)` は `value?, parents` を持つ。`field` は `name` または `memo`。
- `item_answers(op)` は `value?, parents, answered_at, surface` を持つ。外した答えも、競合で現在の値にならなかった答えも 1 行ずつ持つ。
- `edit_drafts(item_id)` は `meal_id, updated_at, payload` を持つ。品が外されても文をコピーできるように、この表は品の削除に連動させない。

文と答えは `item_edits` を参照し、一緒に消す。`recordItems` は 3 表を品ごとに読み、`RecordItemView` に名前、メモ、好み、回答時刻と編集元を渡す。旧品は行がなく空欄から始まる。

v1・v2 は変えず、`usage_events` の CHECK に後述の 3 種を足して表を作り直す。コピー後に件数を照合し `usage_events_by_age` を張り直す。失敗時は移行全体を戻す。

食事全体のメモと好みは段 4 (作り手の判断、2026-12-26)。`meals` に別の編集と答えを結ぶ。段 9 の種類は品 ID に結び、段 13 の順位には品の答えと比較結果を使う。食事全体の答えは使わない。

## 2 台で書いた文をどう合わせるか

圏外でも読めるよう端末で合わせる。`packages/domain` を正とし、Swift と同じ事例で照合する。つないだ文は表示だけに使い、再同期で増えないようにする。

### 読むとき

1. 本人と品で絞り、同じ `op` は 1 件にする。欄ごとに、その欄を書いた全 `op` から、その欄の全 `parents` を引く。残りを「先端」と呼ぶ。元の版を見てから直すと、その版は先端から外れる。時計が遅れていても直したほうが残る。
2. 先端を、文は `changedAt`、好みは `answeredAt` の降順 (UTC ミリ秒) に並べる。同時なら小文字の `op` の辞書順で大きいほうを先にする。好みは先頭を使い、null なら未記入にする。
3. 名前は先頭の値を使う。メモにはまずメモの先端を新しい順に並べ、続けて、表示名と違う名前の先端を新しい順に足す (比較は NFC)。null は飛ばし、何もなければメモも null とする。
4. 最初の文はそのまま使う。次の文を足す直前に、すでにある空でない行と 1 行ずつ照らす。比較だけ NFC で行い、「茶」を「麦茶」の一部として落とさない。一致した行を除き、残ったひと続きの文ごとに端の改行を除いて、空行を 1 行挟んで足す。文の途中の空行と、本人が一つの文で繰り返した行は保つ。

段 2 の場所は食事全体に影響するので、同じ親から選んだときは先に確定した場所を保つ。品の文と好みは、本人があとから書いたり選んだりした内容を優先する。互いの編集を見ていないときは、時計のずれで前後を取り違えることがある。

### 書くとき

カードを開いたときの表示値と各欄の先端を固定し、受信で書き換えない。写真の下では好みだけを固定する。

「完了」で開始時と保存形を比べ、変えた欄にその欄の先端全部を `parents` として付ける。**開始時に名前の先端が複数あり、名前かメモを変えた場合**は、見えている両欄をそれぞれの親と一緒に書く。メモに移った名前を編集したとおりに保つためで、空にした欄も含む。

### 境目の例

- 甲の編集中に乙のメモが届いたら、名前だけ変えた甲の完了後は甲の名前と乙のメモ、破棄なら乙の変更だけが見える。
- 甲が「卵焼き」、乙があとから「だし巻き」とメモ「温かい」を書く。甲が後で同期しても名前は「だし巻き」、メモは `温かい\n\n卵焼き`。次に名前だけを「卵焼き」にしても、メモの末尾は消えない。そこで末尾を消せば次の読み取りでも消えたままになる。
- 3 台が同じ版から時刻順に「甘い」「香ばしい」「甘い」とメモを書けば `甘い\n\n香ばしい`。3 台目が前の 2 件を見て「また食べたい」に替えたなら、その 1 行だけになる。
- 昼の「好き」が圏外で夜の「大好き」より遅く届いても、夜の答えを使う。昼の時計が夜より先を指していれば逆になる。両方を見た 3 台目が外せば時刻を問わず未記入で、履歴は 3 件になる。

次の代償は受け入れる。行を消すのと別の端末で書き足すのが重なると、消した行が戻ったり、誤字の修正前後が並んだりする。別々の段落の「おいしい」も、同じ行なら片方を省く。

## 確定と同期

### 端末に保存する

「完了」で連打を止め、変換確定後の名前・メモ・好みの変更を `edit` 1 件にまとめる。場所が変われば段 2 の `place` を作る。差がなければ控えだけ消す。

`RecordStorage` の一つの取引で本人、品と所属を確かめ、変更欄、店と場所、`outbox` の原文、`outbox_items` を書き、控えを消してから閉じる。`edit` はその品、`place` は同じ食事の全現存品に結ぶ。`pendingTimes` で品を重複なく数え、帯・シート・ログアウトに反映する。控えだけなら数えない。

`edit` と `place` は別々に同期する。別の端末で名前と場所が少しずれて見えることは許す。`alreadySaved` で保存や所属が替わっても編集は品 ID でそのまま送り、場所は元の食事にだけ効かせる。

### サーバーで受け取る

1. `records/commit.ts` の `relatedItem` で品 ID を返す。`withRecordLock` 内の `apply` で、取り外し済みなら `removed`。応答を失っても同じ `op`、原文と digest なら前の結果を返し、同じ `op` で中身が違えば `request_mismatch` とする。
2. `items, memberships` で本人の品と所属を調べ、親を本人と `op` で `record_changes` から一括取得する。受理済みで同じ品・欄の `edit` だけを親にできる。自己参照、重複、品・欄・型の違いは `content_mismatch`、品や親の未着は `record_not_found` とし、一覧を読み直す。
3. `record_changes` に `item_id`、受理時の `meal_id`、原文と digest を書く。`save_id, photo_id` は NULL。移行 0002 に本人と品の索引があり `kind` も追加できるため、サーバー移行は不要。内容を読む機能ができた段で原文から表を作る。

### 端末で受け取る

- `SyncRecordBody.edit` は `directItem=itemId, saveID=nil`。`RecordSyncOutbound` は現世代で品の保存と親の受理を応答か一覧で確認するまで、その編集だけを飛ばす。
- `RecordSyncProjection` は取り外しを優先し、品や親の未着は `dependency` で待つ。応答より先に一覧が届いても本人と `op` で一度だけ挿入する。同じ集合なら先端と順序が一意なので表示もそろう。
- `syncDecoderVersion` を 2 にし、DB を開いたら圏外でも `retryUpdatedSyncDecoder` を呼ぶ。旧版は `edit` を `unknown_kind` で保留し、新欄を壊さず先へ進む。ただし `retentionIsSafe` が全写真の原本の解放を止め、外した品の原文も残りうるため、両端末を同じ日に上げる。
- 世代変更時は `resetSync` と `syncReplayMeal` で所属を引き直す。`retained_changes` の旧版の編集も本人と digest を検査して一覧と照合する。取り外しを先に処理し、不足分だけ保存、親、子の順に元の `op` と原文で再送する。

### 端末の DB が壊れたとき

段 2 の救出 (`RecordRecovery.swift`) は、操作の種類ごとに新しい DB へ移す。`restoreOperation` に `edit` を足す。足さないと、未同期の名前、メモ、好みが戻らず、救出も終わらない扱いのままになり、写真の原本の解放が止まり続ける。

- 品が新しい DB にあることを確かめ、`item_edits` と子の行、`outbox`、`outbox_items` を、親から順に元の `op` と原文で移す。外した品の分は捨てる。
- `edit_drafts` は読めたものを移す。新しい DB に同じ品の控えがあれば、`updated_at` の新しいほうを残す。

## 記録から外したときと写しを戻すとき

`removeCapture` の本人内の消去条件に `kind='edit' AND item_id=対象` を足す。旧版からの取り外しでも、同じ取引で `purged` にして本文と digest を NULL にする。

端末は `removeItem` と `receiveSyncRemoval` の両方で、編集と子の行、`dropItemWork` の送信待ちを片付ける。`purgeRemovedInbox` は `edit` の原文を消す前に `suppressed_item_id` を記録し、保留を解いて適用済みにする。再取得の位置と照合用 digest は保ち、一致する `voidRemove` のときだけ再読する。`dropRetainedRemovedDependencies` では `dependency` と旧版の `unknown_kind` の編集を、本人と原文の品 ID で消す。更新直後も既存の取り外しを照合し、表示や再送より先に掃除する。

**サーバーの写し。** `backup.ts` の `pg_dump` は public 全体を取る。取り外し前の写しには原文があり、既存の保持期間 (30 日間保護、31 日で消去) が満ちるまで残る。[戻す手順](../../tech/server.md#戻す手順) の `restore-data.ts` は旧 DB の変更から `remove, voidRemove` だけを移し、有効な取り外しを `commitCommands` で適用する。写しにあった編集もここで消える。証拠も端末の控えもなければ、写しの後の取り外しは分からない。

`restore-checks.ts` の `verifySnapshot` で、外した品や存在しない品の `edit`、原文と行の本人・品・操作の不一致を `badEdits` に数える。本文は出さず、1 件でもあれば切り替えない。戻す練習と週次の最新の写しで検査する。

**アカウント削除は段 20。** 自動削除がないため `record_changes` の本人分を `sync_heads, accounts` より先に消す。端末の控えと保留分の消去、写しから本人を復活させない処理も段 20 で必要になる。

## 書きかけと窓の切り替え

### 品ごとに控える

`edit_drafts.payload` は版付き Codable の BLOB で、編集元、整形前の確定文字、好みと時刻、仮の場所と親、新しい店の仮 ID と店名、入力中の欄を持つ。端末 DB 内に限り、同期しない。

1 字、変換、貼り付け、好みや場所の選択が確定するたびに、待ち時間なしで全文を `RecordStorage` に渡す。書き込み中は最新の 1 件だけ待たせる。書けなくても入力は遮らず、次の変更や背景移行で再試行する。強制終了時に戻せるのは書き終えた分まで。

完了と破棄は入力と遅延通知を止めて先行処理を待つ。完了は控えが失敗していても画面の値で試す。破棄は控えだけを消し、受信した値を見せる。

### 表示の順番

`MainTabs` と `RecordWindowFlows` が窓ごとのカードを持つ。食事のシートが先に閉じても文を救える。

- 別窓で同じ品を開くときは、元の窓で変換を確定し、控えて閉じてから渡す。起動時は本人を照合し、撮影の救出後、前面の窓に更新の新しい順に控えを 1 件ずつ戻す。書いていた欄の末尾から再開する。
- 控えのある品を開いたら、必ず控えから始める。品ごとに 1 件なので、空から始めると前の文を上書きするため。窓が閉じたら、その窓の控えは、残った前面の窓へ起動時と同じ順で渡す。
- 控えを書けないうちは、文は窓のメモリだけにある。その窓は「待つ」に入れ、別の窓へ渡すときも、書けるまで元の窓を閉じず、新しい窓では開かない。
- `offerFailures()` はカードのない前面の窓を優先する。カードがあれば控えて閉じ、表示終了を確認してから `showingCamera` を立てて撮影の救出を出す。済んだら同じ本人の控えを再開する。容量不足で退避できないときは、窓に入力を保持して救出後に戻す。
- 最後の品でも取り外しを観測したら、`RecordMealFlow.closed` より先に場所と拡大を閉じ、写真を外して `card-gone` を出す。完了時と控えの復帰時も品の生存を確かめる。書いた文だけをコピー用に保ち、閉じたら消す。

### ログインが切れたとき

`AppModel.receive` で通信と収集、新規の編集を止める。`awaitsCaptureDecision` に「前面の窓でカードか写真の下の好みが開いている」を加える。失効だけなら `AccountDatabase.expire` は本人の行を消さないので、開いている `RecordStorage` で本人と世代を照合して端末への保存を終えられる。別の品へは移らない。

閉じたときと窓が背面に移ったときに `didChange` から `finishReplacementWhenReady` を再開する。背面は控えて閉じる。`prepare` はここで書き込みを待って片付ける処理。控えを書けない窓は、撮影と同じく失敗として返せるように戻り値を広げ、切り替えを進めない。失効と撮影の救出が重なったら、救出を済ませてカードを戻し、それが閉じるまで待つ。`UpdatePage` もカードを閉じた後に出す。

本人のログアウトは完了を待たず、全窓で控えて閉じ、写真の下の保存も終えてから切り替える。退避できなければ既存のログアウト失敗経路で戻す。画面と取り消し履歴を消し、控えと未同期分は同じ本人で入り直してから再開する。

## 食事の場所

`RecordMealPlacePicker` と `RecordMealSurface` をカードに重ねる。「いまの食事の◯品すべての場所が変わります。」は完了後に当てはまるのでそのまま使う。即確定の `changePlace` を呼ばず、`select` で仮選択だけを替える。新しい店はカード内でだけ再選択できる。

手で選ぶまでは測位で分かった場所を見せ、選んだ後は選択を保つ。自動入力は変更に数えず、破棄でも戻さない。元の手選択に戻せば差はない。自動と同じ地域の明示的な選択も `user` とする。

「完了」で同じ食事の現存品と位置を読み直し、`RecordStore.writePlace` で店と決定を作る。`saveId=null, origin=user, surface=sheet` とし、選ぶときに見た決定を親にして [段 2 の規則](../2/tech.md#どの場所を使うか) を使う。途中で前の食事になれば新しい選択を止め、それまでに選んだ分だけ確定できる。品の所属が替わった場合は本文を保ち、仮選択を取り消すか選び直すまで保存を待つ。

## 写真の下の好み

`RecordMealSheet.cell` に `DishLines` を足す。`GridItem` は `alignment: .top` とし、名前が 1 行と 2 行でも写真の上端をそろえる。名前は押せず、好みは ⌄ まで行全幅を高さ 44 pt 以上で押せるようにする。

`FeelingPanel` は実測した行から開き、安全域を越す分だけ上げる。横の Duo は右ページに収める。他の品と題を薄くし、「品を足す」は位置を保って隠す。問いと名前は開いた時点で固定する。

好みの印は `feelingOrder, feelingLabel, feelingStamp` から生成し、両画面で `FeelingStamps` の幅配分と塗りを使う。「好みを外す」でだけ null にする。

### 押し直した答えを 1 件にする

1. `RecordPreviewPressDelay` を共通にし、開いて 300 ms 以内に始めた押下を無視する。その後は押すたびに色を変え、最初から `item_edits`、答え、`outbox` と品の対応を 1 取引で書く。
2. 書く前に `RecordStorage` が新しい `op` をメモリ上で除外する。`syncOutbound(excluding:)` が候補を読むたびに引数と合わせて除く。時刻だけで解禁すると、遅い書き込み中に同期されうる。
3. 同じ回の書き込みを押した順に処理する。押し直しは親を固定し、未試行かつ未受理の直前の行だけを新しい `op` と時刻の行に置き換える。開始値に戻ればその回の行を消す。途中の答えを別の編集の親にしないよう、別窓も含め同じ品の次の編集はこの回を閉じてから始める。
4. 最後に押してから単調時計で 260 ms が過ぎ、その書き込みも成功したら自動で閉じる。別の品へ移る、外を押す、背景に移る場合は時間を待たず、書き終えたらその回だけ終える。窓・品・開いた回・押した回を照合し、前の処理で次を閉じない。
5. 書けなければ自動で閉じるのを止めて取引を戻し、最後に保存できた値 (初回は付く前) を見せて `dish.failed` で知らせる。知らせを閉じても 4 つの好みは開いたままにし、押し直すか、外を押して閉じる。閉じたら除外を解き、同期を起こし、確定した変更だけ 1 回数える。途中終了なら最後に書けた行が次の起動で同期される。

## カードの入力と動き

### 紙は 1 枚、入力欄は 2 つ

一つの `UIViewController` に `UIScrollView`、二つの `UITextView`、`keyboardLayoutGuide` をまとめる。名前とメモの境を削除で壊さないよう欄を分ける。下線と案内は文字とは別に描き、欄を押して入力を始める。

写真、場所、好みは `UIHostingController` に載せる。`scenePhase, accountWindow, showsPaperGrain` と撮影時に動きを止める指定を明示して更新する。入力欄は Duo の開閉でも作り直さず、SwiftUI の更新で入力中の値を戻さない。

- `markedTextRange` がある間は整形せず、属性、焦点、控えも替えない。改行は変換の確定だけに使う。好みと外す操作は押し始めか離すときに変換中なら無効。通常もキーボードを閉じない。
- 「完了」では `unmarkText()` で変換を確定し、入力終了と変換範囲の消滅を確かめて両欄を読み直す。終了できなければ閉じない。キャンセルでは焦点を外す前に差を調べ、続けるときは選択と焦点を戻す。
- 書式の編集を許さず、作文ツールは名前で `.none`、メモの結果は `.plainText` とする。開始通知から `isWritingToolsActive` が終了通知後に false になるまで、変換中と同じく整形と控えを止める。確定後の本文を読み直すまで保存しない。
- 名前の `shouldChangeTextInRanges` で、確定後の改行 1 個なら文字を入れずメモに移る。空のメモの `deleteBackward` は名前の末尾へ戻す。通常の選択は OS に任せ、離れた範囲も `selectedRanges` で扱う。
- 名前に複数行を貼るときは、選択部分だけを 1 行目で置き換え、残りを空行ごとメモの頭に入れる。既存メモがあれば間に LF を入れ、挿入末尾へ移る。複数範囲なら末尾側から扱い、挿入は先頭の範囲だけにする。音声入力などで残った改行も確定後に拾う。
- 両欄で `UndoManager` を共有する。2 欄に貼るときは通常の挿入を止め、`replace(_:withText:)` を一つの取り消しの組に入れる。取り消しややり直しでも、組が終わってから全文を控える。

### 高さと送り

`DishCard.useCardLayout` と同じく単列の本文は左右 20 pt、最大幅 480 pt。好みを紙の外に置き、下端をキーボードガイドの上端に合わせる。安全域は一度だけ足す。入力中は場所と拡大アイコンを隠す。二つの欄の内部スクロールと自動の余白調整を切り、キーボードの移動に合わせて紙だけを動かす。

写真高は `DishCard.useCardLayout` と同じく幅の 4/3 と残り高の小さい方。名前 1 行、メモ 2 行、時刻、場所と好みを先に確保する。入力中はメモ 3 行 (画面高 700 pt 未満で本文倍率 1.2 超なら 2 行) とし、足りなければ写真と時刻を送る。

選択・変換・再配置後に `caretRect(for:)` を紙の座標に移し、末尾の空行も好みの上に収める。長いメモでは名前も一緒に流れ、続きがあれば下端の文を薄くする。

`CameraRegionReader` で姿勢を取る。Duo の外は右 84 pt の帯に × と完了を置く。開いた縦は写真を横の折り目の手前までに収める。開いた横は左に写真を固定し、右に本文と場所、その直下に好みを置く。長いときは好みを右の下端に留める。

### 開閉と時計の色

時計と電池の白黒を選ぶため、カードだけは窓から `.overFullScreen` で出す。表示中は `TabNotice.visible` を false にして裏の知らせの時間を止める。標準の動きは切り、下から 380 ms で開き 280 ms で閉じる。写真は紙の半分だけ動かす。「視差効果を減らす」では 200 ms の重ね替えにし、写真も紙と同じ量だけ動かす。

`UIScrollView` のパン認識器から移動量と速さを数値で渡す入口と、閉じる前に確認する入口を `SheetTravel` に足す。`SheetTravel` は判定と状態だけを受け持ち、カードを動かすのは UIKit の側にする。`UIView.animate(_:changes:completion:)` に同じ `Animation` を渡し、ほかのシートと動きをそろえる。紙の先頭から下へ 12 pt で追従し、`SurfaceMotion.dismisses` で判定する。選択や拡大の操作は奪わない。入力中の下引きと写真押下はキーボードを閉じるだけ。変更があれば元の位置に戻してから破棄を確かめる。

写真上端の左右各 1/3 を各 16×4 点に縮小し、線形 sRGB の平均輝度が 0.18 以上なら黒、それ以外は白にする。紙が上の操作に重なれば紙色で敷く。そこでは右帯や写真未取得時と同じく紙色で決める。`modalPresentationCapturesStatusBarAppearance` を有効にし、`preferredStatusBarStyle` を更新する。拡大は `RecordMealViewer` に戻り先を渡して再利用し、表示中は写真を保持し、親の `prefersStatusBarHidden` で時計を隠す。

## 失敗と境目

- `card-discard` は変更か変換中の文字があるときだけ出す。下へ引いたときも同じ。破棄と保存せず閉じる操作は、控えも消してから閉じる。
- `edit` の JSON 原文が `recordLimits.operationBytes` (UTF-8 で 65,536 バイト) を超えたら、一括保存を止めて全文を控え、[「文が長いため保存できません」](spec.md#電波ログイン失敗) と知らせる。「全文をコピー」「編集を続ける」のどちらでも閉じない。合流で長くなったメモも切らない。
- 完了時に端末に書けなければ `card-failed` を出す。文を画面に保ち、再試行、コピーして閉じる、保存せず閉じる操作を出す。`card-gone` はコピーか閉じるだけ。どちらも文がなければコピーを省く。本人が押したときだけ空でない名前とメモを LF で結び、`UIPasteboard` の `localOnly` でコピーする。
- 圏外でも保存し、`sheet-unsent` の注意の囲みを出す。接続が戻れば自動で同期する。

## 使い方の記録と同意

`UsageRecorder` と受付に `nameSet` (なしから付けた)、`feelingSet` (付け直しも含む)、`feelingCleared` を足す。`detail, answer` は NULL。答え、名前、メモ、品 ID、付けた所は含めず、診断ログにも出さない。本人の操作が確定したときだけ数え、失敗、同値、再送、受信、復元を除く。場所も確定後だけ `placeChange` を記録する。

[段 2 の同意](../../tech/server.md#使い方の記録) に従い、開発版で `/me` の privacy が有効かつ確認順 1 以上のときだけ集め、サーバーでも照合する。不明なら停止し、撤回時は待機分も消す。使い方の記録に失敗しても品は保存する。

`packages/copy` の privacy を `draft-3` (順 3) とし、`preferences` を `records` の次に移して空の `later` を外す。名前・メモと編集前の文、好みと履歴、時刻と時差、付けた所、編集したアプリのバージョンとアプリを入れるごとの番号、本人の見返しと同期、書きかけは同期しないこと、集計に入る範囲を書く。`LegalCard` とモックを同順にする。旧本文と組は保ち、`legal.lock.json` に追記する。`welcome-draft-3` は規約 2、privacy 3、同意文 1 で目的は変えない。

## テストと実装の分け方

次の順に、各変更にテストを添えて main に入れる。[開発用の自動配備](../../../.github/workflows/ci.yml) が有効なら main への取り込みで DB の準備、文書登録、API 配備まで進む。

1. 技術 OK 後、段 2 実機 OK 前に入れるのは `packages/domain` の関数と Node の試験だけ。上の例、全受信順、重複、濁点と空行を試す。再配備されても通信とログインは変わらない。共有 JSON は Swift の読み手と同時に入れる。
2. **段 2 実機 OK 後**に API、生成物、編集の受理と消去、復元検査を一緒に入れる。PGlite と PostgreSQL 17 で本人分離、並行、応答喪失、削除先着、長さの境界、未知の `surface` を試す。受理開始後に消去未対応の版へ戻さない。
3. Swift の共有事例と v3 移行、次に編集と取り外し、次に同期と復元を入れる。v1・v2 の上書き、旧版保留、親の後着、3 台の圏外、保存競合と再起動、未同期の編集と控えがある DB の救出を試す。
4. 3 と並行して使い方の受付と同意の試験、移行後に好みとカードの部品を並行で進める。3 の後、写真の下の好みを先に帯につなぐ。300 と 260 ms の前後、遅い保存、押し直し失敗と別の品への移動を試す。
5. カードの控えと窓、次に入力と場所をつなぐ。`INTERNAL` の `RecordPattern` を `-route /dish/<state>` で開き、`task stage:shoot-ios -- 3` で 40 件を見比べる。[受け入れ 12 件](spec.md#受け入れの確かめ) の操作・再読と故障注入は `accessibilityIdentifier` を使う。
6. **両端末に段 3 の版を入れた後、最後の変更で同意文を切り替える。** `draft-2` にも預かる予定の記載がある。`auth/attempts.ts` は「ようこそ」の新規開始で最新の登録済みの組だけを許す。配備確認後、両端末を同日中に新しい文の版へ上書きする。旧版の開始済みの試みと `reauth` も確認する。

SE、標準、Pro Max、Duo の外・開いた縦と横で明暗、標準より小さい文字から 1.35 倍、視差効果を減らす設定を確かめる。16 Pro と Duo の実機では次を試す。

- かな・ローマ字変換中の完了、改行、好み、Duo を閉じる操作。音声入力、作文ツール、外付けキーボード、隣の窓のキーボードも試す。
- 打つ → 他のアプリから複数行を貼る → 打つ → 3 回取り消す。選択ハンドルでの送り、長文末尾、時計の白黒、低電力モードでも確かめる。
- 同じ品を 2 窓で開く、書いている窓を閉じる、撮影の救出、書いている間の失効とログアウト、終了直後の復帰、旧版からの上書き、機内モードからの相互同期を試す。

## 作り手に決めてほしいこと

なし。PM が、ログイン切れでは開いている編集だけ終えられること、長すぎる文は「完了」で知らせて全文を保つことを決めた。

## 前の決めごととのずれ

モックの `sendWritten` と `Words` が落とすメモの前後の空白と貼り付けの空行は保つ。横の Duo も入力中は拡大せず、写真を押すとキーボードを閉じる。

## iOS の根拠と未確認の範囲

Xcode 27.3 (27C47) の iPhoneOS 27.3 SDK で宣言を確認し、iOS 27.0 を下限に主要な呼び出しを型検査した。実機の動作、特に変換確定と改行の通知順、取り消しのまとまり、救出との切り替えは未確認。

- `UITextView.h, UITextInput.h, UITextInputTraits.h, NSUndoManager.h` と [編集範囲](<https://developer.apple.com/documentation/uikit/uitextviewdelegate/textview(_:shouldchangetextinranges:replacementtext:)>)、[変換](https://developer.apple.com/documentation/uikit/uitextinput/markedtextrange)、[置換](<https://developer.apple.com/documentation/uikit/uitextinput/replace(_:withtext:)>)、[作文中](https://developer.apple.com/documentation/uikit/uitextview/iswritingtoolsactive)、[結果の書式](https://developer.apple.com/documentation/uikit/uiwritingtoolsresultoptions)。
- `UIScrollView.h, UIKeyboardLayoutGuide.h, UIViewController.h, UIPasteboard.h` と [送り](https://developer.apple.com/documentation/uikit/uiscrollview/pangesturerecognizer)、[キーボード](https://developer.apple.com/documentation/uikit/uikeyboardlayoutguide)、[時計の色](https://developer.apple.com/documentation/uikit/uiviewcontroller/preferredstatusbarstyle)、[非表示](https://developer.apple.com/documentation/uikit/uiviewcontroller/prefersstatusbarhidden)、[端末内のコピー](https://developer.apple.com/documentation/uikit/uipasteboard/optionskey/localonly)。
