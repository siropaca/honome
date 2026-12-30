# 段 4 技術仕様 (日々で見返す)

[仕様書](spec.md) を実現するための [段 2](../../../stages/2/tech.md)・[段 3](../../../records/stages/3/tech.md) からの変更を書く。

## 要点

- 1 本目は一覧、見返す画面、品の編集と小さい写真。2 本目で食事のメモと同意の文を加える。
- 5 年分の行の位置を先に求める。小さい写真は全件を端末に保つ。
- 開いた品と一覧の位置を窓ごとに保ち、Duo の見開きでは右に食事を出す。

## 作るもの

`packages/design/src/days.ts` の 3 組の値を Swift に生成する。文言は `packages/copy`、見本は `dayScenes.ts` と `@honome/fixtures` から取る。

### 一覧を選んだ試し

**UICollectionView に日付と食事を平らに並べる。** `UICollectionViewFlowLayout` に行高を渡す。各食事の横列も UICollectionView にする。

iPhone 16 Pro **シミュレータ** (iOS 27.3) で、1,667 日・5,000 食に同じ画像を 4 枠ずつ置いた。各案で遠い日へ 24 回移り、対象行が窓に載るまで約 5 ms ごとに調べた。

同じ SwiftUI 行を使い、中央値と先頭追加後のずれを比べた。

- UICollectionView は 31 ms。追加高で補正し 2 回とも 0 pt。
- LazyVStack は 90.5 ms。ずれはないが最長 456 ms かかった。
- List は 256 ms。2 回とも 508 pt ずれた。

日ごとに区切った試作で、実機、DB、描画完了と平らな配置は未計測。

### 端末から読むもの

月移動で DB を待たないよう、`HONOMEStore.observeDays` は本人の軽い一覧を全件持つ。1、2 は同じ取引で読み、画面の処理と分けて集約する。

1. `memberships` と `items` から `removed_items` を除き、`item_photos.ordinal=0` を左結合する。食事・品・写真 ID、撮影 UTC、時差で約 2 万行になる。
2. `place_decisions` の親と店をまとめて読み `decisionWinner` で店名を決める。2 本目は最新メモの先頭 256 字を読み、不足時だけ追加する。最初の「。」「！」「？」までを含め、改行が先ならその直前で切る。先頭が改行なら行なし。
3. 写真の状態、寸法、向き、`publication_version` は可視範囲と前後 1 画面だけ読む。`observeMeal(id:)` は開いた食事の `recordItems`、場所、メモ全文と写真属性をまとめて返す。

初読前に購読し、取引成功後に変更をまとめて通知する。写真と好みだけなら該当行を `reconfigureItems` で替える。別の本人・世代の結果は捨てる。

### 日と並び

一覧、詳細、食事メモの品は撮影 UTC、品 ID の昇順。先頭の品を外せば日と時刻を決め直す。

- 最初の品の `atMs + (offsetMin − 300) × 60000` の UTC 年月日が `dayOf` の日。表示時刻は 300 分を引かない。撮影時差が不明なら日を保留し、現在地で補わない。
- 日は降順。日内はいまの食事を先にし、あとは `minuteOfDay`、秒以下、撮影 UTC、食事 ID の降順。同じ店でも別行にする。
- 現地の次の朝 5 時に `dayNote` を更新する。復帰、`significantTimeChangeNotification`、`NSSystemTimeZoneDidChange` でも予約と相対日を更新する。帯の `refreshAtMs` で並びも見直す。

### 見出しと位置の保持

`MealRow` と同じく余白、列間、`printReserve` を除いた幅を 3 等分する。Duo の開いた縦は予備幅なしで 4 等分。高さは場所、あればメモ 1 行、`lineGap`、写真 1 辺の和。間隔は食事間 `space5`、見出し下 `dateGap`、日間 `dayGap`。

1. 安全域とナビの下端の大きい方に `adjustedContentInset.top` を合わせる。右帯では最低 24 pt。これと `contentOffset.y` の和を縦位置 P とする。
2. 行高を累積し `P + space2` 以下の最後の見出しを二分探索する。その日から月も決める。時計の後ろから日付まで紙を重ね、上下 `space1`、元の字は隠す。先頭の手前は紙なしで最初の月。
3. 月移動は `P = 日の Y − space1`。末尾が短ければ不足分を下に足し、通常範囲へ戻れば外す。移動後の P で月を確かめる。

行の変更時は全件を読み直す。指の移動、慣性、つまみの操作中は変更をため、停止後に 1 回読む。読取中の変更は次に回す。外した写真はすぐ隠す。

紙の直下の食事 ID と行頭からの距離を記憶する。`reloadData` と配置の後、同じ行の新しい Y と距離で `setContentOffset` する。行が消えたら次か直前、先頭 1 pt 以内なら先頭に戻す。横は左の品 ID とずれを保ち、右端に送っていた列だけ新着に追従する。幅変更時は写真内の割合で戻す。

レビューでは静止時の追加・削除など 4 通りでずれ 0。差分更新は 1 日追加で 152 pt ずれ、慣性中は全件更新でもコマ落ちした。

### 月のつまみ

記録月が 2 以上、可動距離が表示高の 1.5 倍以上なら、縦速度 1,600 pt/秒で出し慣性停止の 1.5 秒後に消す。自動移動を除く。重なる時刻は幅を保って隠す。速度と時間は仮値。

1. 一覧に 1 本指の認識器を置き、縦横の pan は `require(toFail:)` で失敗を待つ。線中心の 64×48 pt 外、非表示、他の面の操作中は即失敗する。
2. 6 pt で横優位 (同値含む) なら横列、縦優位で 900 pt/秒以上なら一覧へ渡す。遅い縦は慣性を止めてつかむ。途中で替えず、加速中の誤判定は実機で調べる。
3. 押して離すだけなら下のタップに任せる。慣性停止で失われた場合だけ同じ品を 1 回開く。中断・複数指では開かない。
4. 記録月だけ並べ、年の境に 1 つ空ける。安全域＋`top` から帯の 24 pt 上までの長さから `lift` を引き、最後の目盛り番号で割って 16〜32 pt に収める。上下端 24 pt で最大毎秒 12 目盛り送り、両端で止める。
5. 指に最も近い月へ次の描画で移る。同距離なら保つ。保持中は消さない。視差効果を減らすときは濃さだけ変え、触感は付けない。

## 開いた所を保つ

### 窓、タブ、見開き

`MainTabs` の日々は `UIViewControllerRepresentable` で `UINavigationController` を 1 個保つ。同じ一覧をルートに残し、幅 regular かつ横長なら折り目を除いた右に詳細を足す。他の 3 タブは各 1 個の `NavigationStack` を保つ。

- 食事 ID、明示選択の有無、品と一覧の位置を窓ごとに持つ。タブ・設定・短い背景移行で保ち、終了・本人変更で捨てる。
- 見開きは選択中の食事、未選択なら最新、初回の空なら案内を右に出す。閉じるときは明示選択だけ積み直す。
- 姿勢通知では古い幅が届きうる。サイズ遷移が完了し実幅が新しい配置に合ってから積み、位置を戻す。積み直しは `animated: false`、`preferredTransition = nil`。ズームを付けると試作の Duo で右払いが取り消された。
- 日々の再押下は試作で働いた標準の戻りと先頭送りを使う。詳細から一覧、次に先頭の順。見開きでも選択解除と先頭送りが順に働くかは実機で確かめる。
- `settingsEntry(for:)` を 4 タブの右上に置く。`RootView.settingsPath` をタブ別に持つ。復帰用にタブも保存し、旧形式は日々と読む。`isShowingSettings` は選択タブで判定する。
- 日々は `AccountSettings` の binding の差分を `UIHostingController` で積み、両ページを覆う。戻り確定時に `didShow` で経路を更新する。他タブは既存経路に設定を積む。
- `TabView` に `.tabBarMinimizeBehavior(.never)`。`tabViewBottomAccessory` は一覧・詳細で表示し設定で隠す。写真は下をくぐり末尾だけ空ける。Duo 外は標準のロゴを試し、必要なら固定して紙の上端を測り直す。

### 写真から開いて戻る

詳細は幅いっぱいの縦 1 列。向き 5〜8 は縦横を入れ替え、元の比率から高さを決める。場所・時刻・最初の品なら先頭から開く。途中なら実幅で文と各段を測り、写真上端を細い行の下にそろえる。最終品にも必要な余白を下に足す。

1. 詳細の `preferredTransition` に `.zoom(options:sourceViewProvider:)` を付ける。食事・品・写真 ID が一致する可視セルの写真を毎回返す。`alignmentRectProvider` は押した写真の矩形を遷移先座標で返す。
2. 一覧更新と再配置で元を照合し、画面外、削除、再使用なら戻る前に `preferredTransition = nil` にする。元を nil で返すだけでは中央へ縮む。待つ面、見出し、視差効果を減らす設定では標準遷移にする。見開きは右だけ替える。
3. 標準の戻るボタンと右払いを保つ。端は `interactivePopGestureRecognizer`、画面内は iOS 26 以降の `interactiveContentPopGestureRecognizer` に任せる。横列とつまみは一覧操作中だけ有効にする。戻り中断時は選択を保つ。拡大は `RecordMealViewer` を使う。

品 ID と行頭からの距離で位置を保つ。食事が消えれば一覧へ戻り、見開きは最新を選ぶ。`MealHead` が隠れると店名と日時を固定する。高さは上の安全域＋拡大後の `name, caption` の行高＋`space3`。押せば先頭に戻る。

時計と電池は `DishCardController.brightTop` と同じく左右各 1/3 を各 16×4 点で測る。線形輝度 0.18 以上は黒、未満は白。右帯・未着は紙色で決め、表示中の子の `preferredStatusBarStyle` を更新する。

### 帯、好みとカード

`RecordMealSheet` は説明行と撮影時刻を外す。未同期の注意は保ち、「…」は名前の右に置く。名前の行数・色・間隔は `DishLines` に合わせる。見開きは右を覆う。題を押せば閉じて元のタブで詳細の先頭を開く。

- `RecordDishWindow.open` に開始欄を渡す。名前・メモならその欄、「…」なら指定なし。`observeEditedItem` は所属を引ける。詳細の「…」は編集だけ。取り外しと場所の操作はシートに置く。
- カードは入口によらず `picker(for:)` で判定する。いまの食事だけ変更でき、控えた場所も復元できる。前の場所は読むだけにする。
- `RecordDishWindow.feelings` の回に入口、画面 ID、品 ID を持たせる。開いた面だけが描画、`retainItems`、`onDisappear` での終了を行う。品の競合は保存層の `feelingInProgress` が防ぐ。
- `DishSheetActions, FeelingPanel` を共用する。好みの `surface` はシートが `underPhoto`、詳細が `reviewPhoto`、カードが `card`。押し直しも段 3 と同じ。
- 操作元の窓で一覧・詳細と帯、詳細の好み、シートとその好み、拡大またはカード、確認の順に重ねる。外押しを下に通さず、カード中は帯と `TabNotice` を止める。
- 窓ごとの `attachEditing` は 1 つ。`RecordWindowFlows` は食事メモも元の窓で控えて閉じてから移す。撮影の救出後、品と食事の控えを更新の新しい順に戻す。

### 初回の受け取り

`RecordSync.pull` が本人・世代を確認して `head.high` まで連続して読む。`finishSyncRead` で `cursor == through` なら 0 件でも `initial_done=1` になる。写真は待たない。

- `RecordSyncStatus.swift` の `restoring` は `!position.initialDone` とする。今は 1 件で待ち表示が終わる。未完なら `days-loading-records` と帯の待ち表示にし、＋ で保存できる。
- 完了後は手元の一覧を出す。品がなければ同じ取引で未適用の `inbox` と `removed_items` を見る。保留中は待ち表示、取り外しだけなら上の文と帯の文、両方なければ見本を出す。
- 初回の圏外や DB の失敗は空と扱わない。一度確認した端末は圏外でも表示し、世代の再照合で初回に戻さない。

### 最初の案内の書体

**案内 2 行を Klee One Regular のベクトル画 1 枚にする。** [クレー](https://developer.apple.com/fonts/system-fonts/) は追加ダウンロード対象で、SDK に同名ファイルはなく、試作の `UIFont` でも取得できなかった。

[Regular](https://github.com/google/fonts/tree/main/ofl/kleeone) は約 8.7 MB、案内 19 字の輪郭は約 16 KB。[許諾 FAQ 1.1](https://openfontlicense.org/ofl-faq/) に従い完成図だけを配る。部分書体は改変と収録字の管理が増える。

`copy.days.startHere` の変更を検査する。2 行が収まるまで文字倍率に追従し、矢印は ＋ を指す。見本は薄くし、時刻・集計なし。押せるのは ＋ だけ。

## 小さい写真

### 端末に保つもの

`RecordThumbnailCache` に長辺 512 ピクセルの JPEG を加える。帯 256、一覧・メモ 512、シート・詳細・カード 1,024。足りなければ小さい絵で始める。正方形には表示時だけ切る。詳細は原本到着後、表示中の 1 枚を長辺 2,560 まで更新する。

- 512 は本人別の `Application Support/RecordPreviews` に写真 ID で全件置く。原本と同じ保護を付け、バックアップから除く。保存・受信後に Image I/O で向きを直し、一時名から置き換える。既存原本も順に補う。
- 256 と 1,024 は必要時に作る。`trimDisk` は初回集計に差分を足し、`Caches` が 256 MiB を超えた時だけ古い順に 192 MiB まで捨てる。`remember` は利用順を保ち 48 MiB 超で古い分を外す。警告時は空にする。
- 同じ本人・写真・サイズの処理をまとめ、展開は同時 2 件。配置前に本人、世代、所属、`publication_version` を確認する。ログアウトで中断するが、512 は消さずに残し、同じ人がログインし直せばすぐ使う (PM の判断)。取り外しで全サイズを消す。
- [原本の解放条件](../../../stages/2/tech.md#空きと端末の保管量) に 512 が読めることを加え、生成中・可視中は保護する。空き 512 MiB を割る前に先読みを止め、いま見えている写真の 512 と原本は、空きが約 32 MiB あれば取る。発熱が `serious` 以上の間は、既存の写真の 512 を補う処理を止める。欠損・破損は原本、次に通信で補う。

### 2 台目への転送

**写真用 Worker で R2 の原本をその場で縮める。** 原本だけでは通信量が、縮小版も置くと消去・復元の対象が増える。

1. `photos-read` に任意の `size: 512` を足す。省略は原本。`routes/photos.ts` の本人、世代、`linked`、原本の長さと照合値の検査、ロック内の再確認を保つ。
2. `photo-worker.ts` だけに [Images binding](https://developers.cloudflare.com/images/optimization/binding/) を設定する。`IMAGES.input` に R2 の本文を渡し、縦横上限 512、`fit: scale-down`、JPEG 品質 82 で返す。公開 URL もサーバー保存も不要。
3. `no-store` で本人・世代・写真・保存 ID、`X-HONOME-Preview: 512`、JPEG の型と実長を返す。`RecordReadClient` はヘッダーと展開後の寸法を検査する。保存先は 512 に限る。原本の digest は使わず、`local_photos.state, confirmed_epoch, publication_version` を変えない。
4. [20 MB 超](https://developers.cloudflare.com/images/get-started/limits/)、変換失敗、無料枠超過なら `422 preview_unavailable` を返す。この場合だけ通常の原本取得に切り替え、検証後に縮める。権限、欠損、破損、転送制限は従来どおり扱う。
5. 実装時に位置入り HEIC・JPEG で応答と端末保存後の位置情報を検査する。本人限定なので残っても段 4 は止めない。友だちへの提供の前提にはしない。

### 取る順と費用

`MainTabs.visibility` は左右のページ、シート、帯の見える写真を合わせる。全面カード・拡大中はその写真だけ。`RecordWindowFlows.visiblePhotos` の保護集合とは別に、窓ごとに優先順を渡す。

- `RecordSync.download, syncDownloadCandidates` は拡大中の品と開いた食事だけ原本を取る。例外は変換失敗時。開いた品、各窓の可視 512、開いた食事の残り、先読みの順にする。
- 各段で新しい食事の左から取る。同じ列で後が先に届けば、先の完了・失敗・画面外まで表示だけ待つ。高速移動中は手元だけ使い、停止 150 ms 後に優先順を替える。初表示と拡大は待たせない。
- 携帯回線は進行方向の半画面先まで、不明時は可視分だけ。Wi-Fi は残りの 512 を新しい順に最後まで取る。保存済みのファイル名を初回に読み、欠けた ID を `json_each` で 16 件ずつ引く。同時 2 件で毎回回線を確認し、前面復帰で続ける。
- 原本の毎分 120 回を守るため、`recordAccess` に 512 用の本人別枠 `photoPreview` (毎分 600) を足す。Worker と手元で合わせる。先読みは毎秒 6 件まで。429 は該当枠だけ `Retry-After` を守る。
- 未着は `WaitingPhoto` と同じく短辺の 40% のシンボル、48 pt 未満は面だけ。`days.photoLoading` は初めの可視範囲で未着なら一覧の頭、詳細は開いた品だけに出す。長く待つ画面は段 5 で扱う。

[Workers Paid](https://developers.cloudflare.com/workers/platform/pricing/) と [Images の料金](https://developers.cloudflare.com/images/pricing/) は別。Images Free は Worker の設定だけで使える。同じ原本・同じ変換は暦月に 1 件。5,000 件を超える新規変換は 9422 で止まり、自動課金されない。Images Paid なら超過 1,000 件あたり 0.50 米ドル、2 万件で 7.50 米ドル。この段では契約せず、Workers と R2 の従量分だけがかかる。

レビューの見本 4 枚は約 37 KB/枚。2 万枚で約 740 MB。原本 2.5 MB/枚なら、同月に無料枠を全て使えても残り 1.5 万枚で約 37.5 GB 通信する。全件を圏外で見られるのは受信後。

## 食事のメモ (2 本目)

### 原文と端末の表

品を外しても食事に文が残るよう、`packages/api` の `outboundRecordKinds, recordBodies` に独立した `mealMemo` を足す。`commit` に単独で渡し、`changes` で同じ原文を返す。

```text
owner, op, kind="mealMemo", mealId, installId, build, changedAt, offsetMin
memo { value: text | null }
```

全キー必須。`mealId` は食事の UUID v7。ほかは [品の編集](../../../records/stages/3/tech.md#品の編集-1-件) に従う。改行は LF、空文字だけ null、空白は保つ。不正文字と原文 65,536 バイト超は拒む。

2 本目で `SQLiteAccountDatabase.migrations` とロックに v5 を追記する。STRICT 表の主キー (括弧内) と索引は `account_id` で始める。時刻・数は INTEGER、ID・文字は TEXT、? は NULL 可。

- `meal_memos(op)` は `meal_id, value?, changed_at`。`meal_id, changed_at DESC, op DESC` の索引を置く。品がないときも null を受けるので `meals` への外部キーは張らない。
- `meal_memo_drafts(meal_id)` は `revision, updated_at?, payload? BLOB`。開始値と時刻、入力と選択範囲を控える。完了・破棄で本文を空にし版を進める。

`outbox` の編集用と編集以外の部分索引を両編集に広げる。サーバーは既存の `record_changes.meal_id` と索引を使えるので移行は不要。

### 書きかけと完了

1. 写真は 3 枚まで 1 行、10 枚まで 2 行、以降 3 行。`MealMemoCard` の式で辺は最小 1 pt。変換中、1 字ごとの控え、下へ引く操作と失効は段 3 と同じ。
2. 完了時に本人、現存品、控えの版を調べる。開始時と同値なら控えだけ消す。変更時は `max(今, 開始値の時刻 + 1 ms)` で履歴、`outbox` の原文と食事 ID、控えの消去を一括確定する。
3. `changedAt` が最新、同時なら小文字の op が辞書順で最大の値を出す。時計差で実際と逆になりうる。以前の文、競合で負けた文、null も持つ。
4. `outbox_items` は現存品に張り直し、`pendingTimes` で重複を除く。`recordSignOutSummary` は品のない未同期の null、品と食事の本文付き控えも調べる。

### 最後の品を外すとき

**最後の品を外す端末は必ず null を 1 件書く。** 確かめには見えるメモがある場合だけ消える旨を足す。カメラロールと元に戻せない旨は保つ。文は PM が決める。

- `removeItem` でいまの食事か、最後か、メモの有無を再検査し、条件が変われば確かめ直す。最後なら `remove` と別 op の null、控え消去を同時確定する。今と最新メモの時刻＋1 ms の遅い方を使う。受信時には発行しない。
- 端末・サーバーとも **現存品が 0 かつ最新値が null** なら過去の本文を消す。取り外しと null の両方で判定する。撮り直しでは追加より取り外しが先に届き、一時的に空になるため。
- サーバーは本人・食事の文だけ `purged` にし、本文と digest を NULL にする。連番、op、null の行を保つ。端末も履歴、送信待ち、`retained_changes` と `inbox.raw` を消し、受信位置を保って適用済みにする。null は端末にも保つ。
- 空なら表示を閉じ、編集中はコピーか閉じるだけにする。最新が文なら隠して持つ。長く圏外だった端末から品が届けば再表示できるよう、期限では消さない。

### 同期と復元

`SyncRecordBody` は `directItem=nil, saveID=nil`。`drainEdits` で null は品を問わず、文は 1 品以上の保存確認後に送る。`alreadySaved` でも食事を付け替えない。

1. `withRecordLock` 内で `relatedItem=nil`。重複 op は原文・digest が同じなら元の結果、違えば `request_mismatch`、消去済みなら `purged`。null は常に受理し、文は所属がなければ `emptyMeal`。食事 ID だけを付け、品・保存・写真 ID は NULL。
2. `RecordSyncCommit` の `emptyMeal` を文にも許す。`finishSyncEmptyMeals` で捨てず、所属がない間は `outbox.last_code = 'emptyMeal'` で再試行から外す。保存確定・所属受信で再開する。null は待たせない。
3. 受信時は本人、op、原文と digest を検査する。所属なしでも隠して適用し、同一 op は一度だけ反映する。`purged` は該当 op の本文を消し再送を止める。
4. `recoveryBatches` は控えだけでも拾う。`restoreOperation` で本人と原文を検査し、取り外し、保存・所属、メモの順に戻す。null は必ず戻し、救出元だけの文は所属がなければ済みとする。`RecordSyncRestore` の保留復元と digest 検査も広げる。
5. `restore-data.ts` は写し以後の `remove, voidRemove` と null を重複なく適用してから消去条件を調べる。`verifySnapshot` で空かつ最新が null の食事に文が残れば切り替えを止める。写しの期限は段 3 と同じ。
6. 段 6 のまとめ直し・分割は元と先の食事 ID、文の op ごとの行き先を所属変更と一緒に記録する。段 20 は既存の本人別削除に従い、端末の控え、保留、512 も消す。

### 消去の限界と模型

2 台が別々の品を外し、どちらでも最後に見えなければ null は出ない。また、取り外しを知らない端末が新しい文を書くと null より文が新しくなる。空の間は見えず、品が戻らなければアカウント削除まで残りうる。

レビューの模型で初めの文あり・なしを試した。品の入れ替えで一時的に空になり、未受理の文を捨てると 87 状態で最初の文を失ったため、保留して再開する。

| 変更後の模型                            |       検査数 | 空で文が残る (null なし / あり) |
| --------------------------------------- | -----------: | ------------------------------: |
| 1 台 1 品、2 台 1・2 品、3 操作まで全順 | 416,756 状態 |                   6,522 / 7,756 |
| 3 台、乱数                              |    20,000 回 |                     804 / 1,252 |
| 2・3 台、時計差を含む乱数               |    60,000 回 |                   1,692 / 3,148 |

応答喪失と再送を含み、端末だけの保留も残存に数えた。表示不一致、最新の null に反する復活、確認なしの消失、送れる操作の停滞は各 0 件。模型のみの結果。

## 同意と使い方

段 3 の `welcome-draft-3` (規約 2、privacy 3、同意文 1) を段 4 で切り替える。食事メモと履歴、本人限定の同期、控え、残存条件と写し、好みを付けた所の集計を追記する。友だち・AI には渡さない。`LegalCard` とモックも更新し、`legal.lock.json` に追記する。

開発版の `UsageRecorder` と API の `usageEvent` に以下を足す。本人の `/me` が `privacy.allowed` かつ `confirmedOrdinal >= 1` の間だけ集め、受付も `permitsUsage` で照合する。不明なら停止、拒否なら待機分を消す。

- 1 本目で `mealReview` を明示的に開いた詳細の表示確定時に、`monthJump` を指を離した月が開始月と違うときに 1 回記録する。
- 2 本目で `mealMemoSet, mealMemoCleared` を本人が変更・消去を完了したときだけ記録する。取り外しに伴う null は除く。ここまでの `detail, answer` は null。
- 2 本目から `feelingSet, feelingCleared` の `detail` に `card / underPhoto / reviewPhoto` と旧版の null を許す。答えは入れない。個人の履歴の `surface` は 1 本目から保存できる。

名前、店、本文、月、食事・品 ID は集計にもログにも入れない。失敗、同値、再送、受信、復帰を除く。端末の `usage_events` は各版で CHECK を広げ、v3 同様に件数と索引を検査する。

## 失敗と境目

- 初回の切断は `days-loading-records` で続きから再開する。未着の写真は `detail-loading` で回復を待つ。
- 入力の取消は変更があれば `memo-discarding`。上限超過なら全文を保ってコピーか再編集、容量不足なら再試行・コピー・破棄を選べるようにする。
- 失効時も開いたカードは端末で完了できる。次にログインを促す。

## テスト

- domain と Swift の共通事例で朝 5 時の前後、時差 ±840、夏時間、うるう日、先頭の取り外し、同時刻、改行と競合を試す。
- SQLite は v1〜v5 の移行と途中失敗、部分受信、旧版保留、2 窓、救出、原本解放を試す。PGlite と PostgreSQL 17 は本人分離、重複、応答喪失、消去の両順、遅着、同意拒否と復元を試す。
- 開発版の `RecordPattern` に `daysScenes` を写す。`-route` と `task stage:shoot-ios -- 4` で 65 ID を比較する。明暗、SE、標準、Pro Max、Duo 外・縦・横、small〜xxxl、視差効果の軽減を含める。[受け入れ 15 件](spec.md#受け入れの確かめ) は `accessibilityIdentifier` で操作する。

開発版だけで 5,000 食・2 万枚分の見本を自走させる。16 Pro の起動 10 回で 2 万行の読取と配置を別々に測り、店名までの目標を 300 ms にできるか決める。

- 月移動 60 回の 95% で 50 ms 以内。追加のずれ 1 pt 以内、月の誤り 0。縦横 30 秒ずつ 3 周で引っかかり 5 ms/秒未満、メモリ増分 120 MiB 以下。
- つまみは 4 操作各 20 回中 19 回以上成功、誤って開く回数 0 を目安にする。実機 2 台では途中の品、中央・端の右払いと中断、Duo 開閉後の幅 6 割の払い、ロゴ、時計、帯、かな変換、圏外復帰と通信量を確かめる。作り手にはふだん触った違和感だけを聞く。

## 実装を分ける順

以下の 3 本を並行し、矢印ごとにテストを添えて main に入れる。端末 v1〜v3、サーバー 0001〜0006 は固定する。

- `codex-s2-camera` はアプリ本体、UI テスト、HONOMEShell、デザイン、言葉、モック、共通生成スクリプトを持つ。見本の一覧・月・初回 → 詳細・設定 → シートと品の編集。2 本目はメモカードと確認 → 同意文。
- `codex-s2-transfer` は domain、HONOMEDomain、HONOMEStore、HONOMEAccount と各テストを持つ。日付・一覧・受信判定 → 端末の 512 → 写真取得 → 集計。2 本目は v5・控え → 受信と救出 → 保存・集計。
- `codex-s2-store` は packages/api、HONOMEAPI、サーバー、復元検査を持つ。写真 API と変換 → 制限・集計。2 本目はメモ API → 消去と復元 → 受理・集計。

生成物も同じ分担で、`WelcomeConsent.swift` だけは画面側が持つ。API 確定後に保存層、次に画面をつなぐ。2 台目で速度と圏外表示を試すため、小さい写真は 1 本目に入れる。v4 は集計だけ。メモの表も「食事のメモを追加」もまだ入れない。

[実機に入れる道具](../../../../apps/ios/README.md) は main 限定で、main の更新は自動配備も起こしうる。次の順で同意の文を切り替える。

1. 2 本目の受信と draft-3 の文を用意する。新規開始は、切り替えの日まで draft-2 で受ける。
2. アプリの `WelcomeConsent.bundle` とサーバーの `welcomeStartBundleId` を、同じ変更で draft-3 にする。main に入れたら、配備が終わる前に両端末へ上書きし、配備のあとに新規開始を確認する。
3. 新旧がずれる間は「ようこそ」から新規開始しない。ログイン済み、開始済みの試み、再認証は保つ。

旧版は `unknown_kind` で原本解放が止まる。両端末の更新後にメモを使い始める。2 本目は `syncDecoderVersion=3` に上げ、圏外でも起動時に `retryUpdatedSyncDecoder` で保留原文を読む。

## 作り手に決めてほしいこと

なし。PM が写真の撮影順、日々の UIKit 化、512 の全件保管、最後の品に伴う null、2 本に分ける順と draft-3 の時期を決めた。今必要な作り手の操作はない。

## 前の決めごととのずれ

- [iOS の状態管理](../../../tech/ios.md) と仕様書の `NavigationStack` は、日々だけ常設の `UINavigationController` に替える。レビューの試作では SwiftUI のズームで写真が二重に見え、元が消えても標準の戻りに替わらなかった。
- 仕様書の「すぐに一覧へ入れる」は操作中の位置を守るため停止直後に反映する。場所の変更は詳細に直接置かず、いまの食事の編集カードでは入口を問わず許す。モックの `MealMemoCard.trim()` は使わない。
- [段 0 の試し 5](../../../records/stages/0/tech.md#裏で進める試し) の縮む帯は使わない。[Duo 外のロゴ](../../../open-questions.md) は実機で決める。

## iOS の根拠

Xcode 27.3 の iPhoneOS SDK で宣言を確認した。レビューのズーム、Duo 開閉とつまみはシミュレータでの試作結果。製品での組み合わせは未確認。

- UIKit のヘッダーと [画面遷移](https://developer.apple.com/documentation/uikit/uiviewcontroller/preferredtransition)、[ズーム元](<https://developer.apple.com/documentation/uikit/uiviewcontroller/transition/zoom(options:sourceviewprovider:)>)、[位置合わせ](https://developer.apple.com/documentation/uikit/uiviewcontroller/transition/zoomoptions/alignmentrectprovider)、[画面内から戻る操作](https://developer.apple.com/documentation/uikit/uinavigationcontroller/interactivecontentpopgesturerecognizer)、[再配置](<https://developer.apple.com/documentation/uikit/uicollectionview/reloaddata()>)
- SwiftUI、Foundation の swiftinterface と [縮めない指定](https://developer.apple.com/documentation/swiftui/tabbarminimizebehavior/never)、[帯](<https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(isenabled:content:)>)、[バックアップ除外](https://developer.apple.com/documentation/foundation/urlresourcevalues/isexcludedfrombackup)
