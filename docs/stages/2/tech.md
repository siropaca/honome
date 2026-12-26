# 段 2 技術仕様 (撮って保存する)

## 要点

写真を下書きで守り、保存時に画面で見た食事に入れる。所属と場所を端末で確定してから知らせる。1 品外しても食事の場所は保つ。

[仕様書](spec.md) と [見本](stage.json) (`mock.groups`、`3ecc9e0`) が画面と受け入れの正。[試作](sync.md) (`3c8dfd2`) は当時の記録。以下、未回答の問いには推しを仮置きする。

## 作るもの

- `packages/domain` と `HONOMEDomain` に日・食事・場所・未送信の純粋関数、`packages/api` と `HONOMEAPI` に契約、`HONOMEStore` の既存の `DatabaseQueue` に保存と受信。`HONOMEKit` 内の `HONOMERecords` で同期を持ち主ごとに actor で直列化し、時刻・通信・OS の入出力を差し替える。`apps/server` は `createApp` と `Deps` を広げる。
- SwiftUI は `MainTabs` の `NowStrip` に ＋ →「写真を撮る」のメニューを足し、`tabViewBottomAccessory` と経路を保つ。`AppModel` から本人を受け、窓ごとの `@MainActor @Observable` で `idle → finder → capturing → preview → saving → idle` を管理。許可・シート・確認は 1 つずつ重ねる。開閉でも撮影担当、下書きと選択、入力とフォーカス、写真の向き、対象と知らせの ID を保つ。機微な値を `SceneStorage` に入れない。
- 仕様書の動きと読み上げ順を守る。プレビューは 300 ms 後から押せ、保護中の保存は表示値を固定して待つ。下払いは下へ 8 pt 超かつ横の 1.5 倍超で追従、100 pt 超で成立。拡大とは排他。
- 帯の上段は時刻と未送信を守り、重ねた写真を 1 枚にし、店名を末尾省略、なお不足なら最後の写真も外す。文字は帯だけ最大 1.25 倍。保存時は窓座標で始点を控え、`fullScreenCover` を動きなしで閉じ、`MainTabs` 全体の overlay で先頭プリントの実測枠へ飛ばす。着地先なし・開閉・動きの軽減では移動を省き、着地と知らせだけ。古い完了は ID で棄却。
- シートは撮影の新しい順に 2 列、時刻は最古の品。外す対象は品 ID で固定し、削除を受信すれば確認を閉じる。文は `packages/copy`、`AccessibilityFocusState` で復帰、知らせは 1 回。魔法のタップは撮影と保存の入口を共用。

## 記録の型と表

### 共通の値

各キーの先頭に `account_id` を付け、外部キー・検索・更新も本人に限定。Postgres だけ `accounts(id)` を参照 (端末の `signed_in_account` はログアウトで消える)。アカウントとインストールは既存の UUID v4、ほかは端末で UUID v7。小文字の正規形で比較し、勝敗に ID の生成時刻を使わない。

型は Postgres / SQLite の順に示す。

- **ID**　uuid / TEXT。UUID。送られた持ち主と鍵が違えば断る。
- **時刻**　timestamptz(3) / INTEGER (UTC ms)。ISO 8601、UTC の `Z`、小数 3 桁。順序用の番号と分ける。
- **数、実数、真偽、文字**　bigint / INTEGER、double precision / REAL、boolean / INTEGER (0,1)、text / TEXT。数は安全な整数の範囲内、実数は有限。列挙は文字。`?` は NULL、通信は明示の null。
- `撮影`　`at, offset_min?, zone?, clock_source`。±840 分、IANA 名 (名前の形を確認し、サーバーの一覧にない名前も受ける)、`capture / exif / file`。時差は押した瞬間の端末の設定から取る。出先で設定が違えばずれる。EXIF に現地の時刻だけあれば `wall_time?` に保持し、UTC の代用はファイル日時と明記。
- `位置`　`lat, lon, accuracy_m?, measured_at?, source, reduced`。緯度 ±90、経度 ±180、精度は非負。`device / photo`。端末からの値は測定時刻必須。位置全体がない時は全列 NULL。0 で穴埋めしない。
- `地域`　`dataset_year, area_code, level, original_name, label, dictionary_version`。コードは先頭の 0 を保つ文字列。町、町のまとまり、市区町村を区別。表示名は当時の辞書の控え。照合のキーは年・段階・コード。

### 両方に置く表

括弧内は主キー。操作 ID `op` は発生ごと、`save_id` は保存ボタン 1 回を結ぶ ID (保存操作の `op` と同じ)。シャッターで品と写真に採番し、撮り直しで両方を替える。食事の新規 ID は新しい食事を表示する間固定する。送信や復元で採番し直さない。

- `items(item_id)`　`save_id` の通常の索引、撮影、`saved_at, method=camera, platform=ios, app_version, build, install_id`。撮影時の版と保存時刻を分ける。同じ保存の再送は操作 ID と品の主キーで判別する。
- `photos(photo_id)`　撮影、`sha256` (小文字 64 桁)、`byte_count, media_type, pixel_w, pixel_h, orientation` (EXIF 1〜8)。寸法は向きの適用前。原本を DB に入れない。
- `item_photos(item_id, photo_id)`　両表を参照、`ordinal, save_id`、品内の順を一意にする。段 2 の保存では 1 対 1、表は多対多。写真 0 枚は対応 0 行、範囲や食事だけとの対応は後で別に足す。
- `meals(meal_id)`　ID のみ。最初の品やその保存を必須の親にしない。順不同で所属か決定を受けた時に用意する。
- `memberships(item_id, op)`　`meal_id, save_id, action=new/add, basis=automatic/switchNew/switchJoin/otherPlace, rule, day_key?, shown_decision_id?, choice=selected/automatic/kept, decided_at`。品と食事を参照。段 2 では品に 1 行。移動は段 6 に操作を足す。
- `item_locations(item_id, op)`　`save_id, state=pending/fixed/denied/unavailable, 位置?, 地域?, resolved_at?`。`fixed` は位置必須、地域不明可。検索中は位置既知でも `pending`。保存と後着 1 回を別行にする。
- `shops(shop_id)`　`name, created_at, created_op, save_id?, 位置?`。打った名前とその時の位置を不変にする。既存店の再選択で元の値を替えない。実際の店への対応は段 10 に別表。
- `place_decisions(decision_id)`　`meal_id, save_id?, kind=shop/home/region/none, shop_id?, 地域?, origin=user/auto, surface=camera/preview/sheet/location, selected_at, previous_id?, depth, seq?`。`decision_id` は場所操作の `op`。店なら店 ID だけ、地域なら地域だけ必須。家、場所なしに付加値なし。食事と店を参照。
- `removed_items(item_id)`　`op, removed_at, accepted_at?, photo_id?`。対象が届く前にも作れる。品への外部キーは張らない。最初の削除を採用し、最後の対応が外れた写真 ID も保持。
- `roll_results(photo_id, install_id, op)`　`save_id, state=written/denied/failed, local_id?, cloud_id?, finished_at`。行なしは未確定。済みのときに得た `PHAsset.localIdentifier` を持つ。`cloud_id` は予約列で取得しない。
- `usage_events(account_id,event_id)`　`name, occurred_at, detail?, answer?, build`。端末は送り待ちだけ、サーバーには `account_id, received_at, expires_at` も持つ。品や食事の記録とは結ばない。

後着する `previous_id`、見ていた決定、場所の `save_id` に削除連鎖を付けない。保存・変更は追記、消去・同期状態は別。索引は持ち主の次に `memberships(meal_id,item_id)`、`items(at DESC,item_id)`、`item_photos(photo_id,item_id)`、`place_decisions(meal_id,origin,depth,seq)`、`place_decisions(shop_id)`。

### 端末だけの表と移し替え

- `drafts(item_id)`　`photo_id, revision, metadata, status`。復帰用。撮影情報、写真属性、手で選んだ場所と出どころ、見ていた食事、切り替え、保護状態。本人ごとに編集中 1 枚。救出待ち、破損で編集から外した分、破棄中は別。
- `pending_fixes(item_id)` は未測位の下書き・品の撮影後の期限、残り時間、計測開始時刻と最良の候補。保存をまたいで保ち、測位終了・破棄・削除時に消す。
- `local_photos(photo_id)`　`path, hash_checked_at?, needs_upload, last_use, state, confirmed_epoch?, retention_failed_epoch?`。保護中、取得待ち、手元にあり、破損、片付け待ち、解放済みを区別。下書きから同じ原本を指す。原本を解放できる確認と、再確認に失敗した世代を別々に持つ。
- `roll_jobs(photo_id,install_id)`　`intent=download/save, state=pending/written/denied/failed, submitted, uncertain, local_id?, finished_at?`。下書きでも持つ。他端末での成功はこの表を更新しない。
- `outbox(op)`　`kind, save_id?, meal_id?, body, enqueued_at, attempts, next_at, build, last_code?, accepted_seq?, replay_order?`。送る UTF-8 の原文を BLOB で固定。`outbox_items(op,item_id)` は未送信の対象集合。外す操作は品の行に依存しない。
- `sync_state` (持ち主ごと)　`epoch?, cursor, anchor?, mode, decoder_version, initial_done, missing_check_id?, missing_checked_epoch?`。`mode=normal/compare/replay`。初期値は番号 0、anchor は null。不足の確認は同じ世代の前回完了を問い合わせ中も保持する。不足がある head を受理したときに完了を消し、最後のページの適用後に同じ確認 ID と世代で完了を確定する。世代や末尾の食い違いで照合を始めると両方を消す。
- `inbox(seq)`　`op, kind, raw?, reason?, applied`。操作 ID も一意。未読の内容を失わないため原文を保持。消去後は ID と番号だけ。
- `transfers(photo_id)` は方向、作業 ID、セッション世代、開始時刻、プロセス ID。最初の同期前に前の起動やセッションの作業を片付ける。`superseded(op)` は同じ品の後発の保存・場所の本文と採用先 ID。送信対象外、品を外したら消す。

`v1.sql`・検査値・既存 5 表は不変。`HONOMEStore/Migrations/v2.sql` を `SQLiteAccountDatabase.migrations` と `migrations.lock.json` に追記。起動時に `DatabaseMigrator` で記録表と索引を一括追加。受信で書く表の列挙値と種類ごとの付加値は、本文の解読で検査する。初回同期で `sync_state` を作る。旧版は新 DB を開かない。

容量不足・ファイル保護・`migrationFailed` は旧 DB と鍵を保ち再起動か修正を待つ。破損だけ隔離し救出へ。

サーバーは `0001_init.sql` の次に追加。`migrations.lock.json` と `infra/db/roles.sql` を更新。両版を試験し旧列を残す。

## 日と食事と場所

### 日と、次の品を入れる食事

`packages/domain/src/dates.ts` の `dayOf(at, offsetMinutes) → DayKey | null` は `atMs + (offsetMinutes - 300) × 60000` の UTC 年月日を使う。Swift も UTC 固定のグレゴリオ暦。夏時間はその瞬間の時差で扱い、現在の時刻帯で補わない。時差不明は日未確定、新規、追加候補外。v0.1 の呼び出し元は見本の時差を明示する。

`rule=2` として以下を固定する。

1. 基準 t は撮る前は今、撮った後は撮影時刻。外した品を除き **全食事で t 以下の最新の品** (同時なら品 ID 辞書順の末尾) だけを見る。日が同じで差が 0〜10,800,000 ms ならその食事を調べる。それ以外は新規。
2. 距離はその食事の最初の現存品から。両方に位置があれば半径 6,371,000 m の haversine 距離が `max(75, min(250, 精度の和))` m 以下 (ともに mm に四捨五入) なら追加可。精度不明なら新規。どちらか位置なしなら時間だけ。直前の位置だと少しずつ動いても切れない。
3. 11:50 と 12:10 の間の下書き 12:00 は 11:50 と比較。日・距離が合えばその食事の 3 品目で並びは 12:10、12:00、11:50。11:55 に別の食事が始まっていればそちらと比較する。2 台が別々に始めた食事はまとめない。

帯は最新の現存品の食事。位置を測らず日と時間だけで判断。翌 5 時、末尾から 3 時間を超える時、時刻・時刻帯の変更、前面復帰、削除・受信で更新する。「今日」は今の現地の 5 時区切り。復帰する下書きの候補が帯のいまの食事と違えば前の食事の表記。保存を知らせた後は最新の食事に戻す。

### 上の切り替えと見ていた値

画面は `revision, meal_id, action, basis, rule, count, place, shown_decision_id, choice` の組を描き、同じ組を保存ボタンへ渡す。画面の更新と押下を直列化し、直前の受信で対象が空なら再表示してから押せるようにする。自動候補、本人が押した切り替え、場所の選択を分ける。位置の到着で候補が替われば食事と自動の場所を同時に描く。**保存時に候補を再計算しない。** 位置だけが進んでも描いた食事に保存し、品数が変わったときや食事がなくなったときは再表示する。描いた場所が空の自動で、食事の決定がなく、保存までに地域名が届いていれば、自動の場所として同時に保存する。本人の選択があればそのまま使う。

見ていた決定が空で、足す先の食事に自動の決定があとから入ったときも保存できる。自動のまま保存すると食事の決定を維持し、その品の位置と地域名だけ記録する。本人が選んで描いた場所は保存時に反映する。画面を描いたあとに本人の決定が入った場合は再表示する。

- 自動は足せれば食事の場所を引き継ぎ、空なら地域で補う。店・家が未定なら手で選んだ地域も含め、場所は保存時に全品に適用。店・家があり手で別の場所を選べば新規。店は ID で判定、家同士は同じ。
- 新規は場所を選ぶ前にも切り替え可。場所を選び直しても維持する。前の食事から引き継ぐのは決定済みの店・家だけ。自動の地域名は引き継がず、撮った品の位置から入れる。本人が選んだ地域と場所なしは維持する。足す方へ戻したら食い違う選択を外し、決定済みの店・家を復元する。明示して足す方に切り替えたあと、場所を選び直すと自動の切り替えに戻す。店・家が未定なら選んだ場所を全品に適用する。シートからの変更は即時確定し、分けない。
- 撮り直しには本人の場所と明示した新規だけ引き継ぎ、店の位置は撮り直した品のもの。シャッター時に出ていた自動の地域名は下書きでも表示し、その写真の測位結果で置き換える。カメラの × で破棄。

### どの場所を使うか

- 手で選んだ店、家、地域、場所なしは同じ強さ。自動と同値の再選択も `user`。選ばず保存したら `kept` と当時の決定 ID を持ち、新たな選択にしない。新規へ切り替えて店を引き継いだら新しい食事での決定にして `switchNew` で区別。
- 手の決定は見ていた同じ食事の `previous_id` と親の `depth+1` (初回 1、自動 0)。深い方、同じなら小さい `seq` が勝つ。未採番は確定分の後。未送信同士は手元の確定順、同封の控えだけなら決定 ID 昇順で仮表示し本体到着時に再計算。親の食事と深さは後着時も検査し、不整合は関連だけ保留。
- 同じ親から A と B が選び、時計が 6 時間進む A が遅く届いても B を奪わない。A が先着すれば A。互いに見ていない選択の実際の新旧は分からない。受信後の選び直しは必ず勝つ。復元後も端末時計で順を補わない。
- 手の決定がない場合だけ最初に確定した自動の地域を使う。なければ現存品の測定中は調べている表示、終了後は場所なし。品を外す前に確定した食事の場所は自動でも保つ。
- 店名は Unicode の前後の空白だけを外して原形で保存。内部の空白、全半角、大小、かなを変えない。空、NUL、改行を許さない。入力は確定済みの UTF-16 で最大 256 単位、変換中を切らず、超過入力は受けずに直前の確定値を保つ。TS と Swift で同じ空白集合 (`String.trim`) とコード単位の比較を試す。
- 以前の店は、**現存する品の食事で今その店を指すもの**だけ。現在の撮影位置 (シートでは食事の最新の既知位置) があれば、店の登録位置、なければその店で最後に位置が分かった品を使い、`max(250, min(1000, 精度の和))` m 以内を近い順。同距離は最近順、次は ID。精度不明は基準の 250 m。現在の位置が分かるとき、位置が一度も分からない店は、文字を入れたときに部分一致するものを近い店の後に最近順で出し、完全一致の対象にもする。位置が分かる遠い店は候補から外す。現在の位置なし・測定中・おおよその位置だけなら全店を最近順。過去の手選択の履歴そのものを候補にしない。
- 上の集合を部分一致で絞り、完全一致がなければ追加行を出す。候補を選べば既存の ID。完了は表示中に完全一致があれば先頭の一致、なければ新規。離れた同名店は新規 ID。シートから追加する時は食事の位置を使い、今いる別の場所を測らない。選ばずに閉じた文字は持たない。

## 位置と地域名

### 許可と計測

`NSCameraUsageDescription, NSLocationWhenInUseUsageDescription, NSPhotoLibraryAddUsageDescription` を生成。カメラは「写真を撮る」で映像だけ、位置の[使用中の許可](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestwheninuseauthorization%28%29)は未決定なら最初のプレビューで聞く。1 度の許可が戻っても同じ。問いを重ねない。

- 許可済みなら撮れるカメラを開く時と**シャッターごと**に `CLLocationManager` を [kCLLocationAccuracyNearestTenMeters](https://developer.apple.com/documentation/corelocation/cllocationmanager/desiredaccuracy)、距離フィルタなしにする。開いた直後は 25 m 以内か 6 秒で 100 m 相当・移動 25 m ごとに下げる。前面復帰で測り直す。[概略位置](https://developer.apple.com/documentation/corelocation/cllocationmanager/accuracyauthorization)なら reduced のまま。帯からは始めず、裏では停止。
- 全品で撮影前 10 秒以内の有効値 (精度非負) を使える。前面で連続した直近 2 点の差が 25 m 以内、移動の兆候なしなら 60 秒前まで仮採用。古い値しかなければ撮影後も測る。精度 25 m 以内の新鮮な値で終了、なければ前面で計 15 秒。撮影前後 10 秒の値、次に他の候補の順で、各群は高精度、同精度なら撮影に近いものを採る。
- 初回の説明、許可待ち、設定往復、裏の時間は 15 秒に含めない。ただし別の場所を付けないよう `measured_at` は撮影後 2 分まで。移動が分かる場合 (撮影時の位置と精度円が重ならず 75 m 超) は後の値を捨てる。拒否は `denied`。同じプレビューで設定から期限内に許可して戻れば再開する。時刻の飛びや期限切れで有効値なしは `unavailable`。初回の移動は誤りうる。許可をゆっくり読む例と店を出る例で調整する。
- 保存を待たせず測位か地域検索中は `pending`。測位は前面で共有。開始・中断時に残量を記録し、強制終了で開始中なら経過分を差し引く。再起動後も許可済みで前面なら帯でも撮影の続きを測る。15 秒の残りと撮影後 2 分の早い方まで。期限後の未測位は `unavailable`、地域検索だけなら取得済みの位置で続行。後着は `locate`、手選択も場所もない食事には `place` も送る。所属は変えない。

### 全国の町名を初回の圏外から使う

**令和 2 年国勢調査の町丁・字等境界を加工して、はじめからアプリに入れる** (作り手の判断、2026-12-25)。**町名にはデジタル庁のアドレス・ベース・レジストリ（ABR）を使う** (作り手の判断、2026-12-25)。現在の市区町村内で正式名を照合し、代表点で同名の町の判別と矛盾の確認を行う。照合に使った元の国勢調査名も記録に残す。アプリは地名の照会に端末の辞書を使う。初回に落とす案では、入れた直後の圏外で町名を出せない。最寄りの代表点は隣町を指しうる。

1. [境界データ](https://www.e-stat.go.jp/help/view-on/map/boundary_data)の世界測地系・緯度経度を使う。[定義書](https://www.e-stat.go.jp/help/data-definition-information/downloaddata/A002005212020.pdf)の `KEY_CODE, PREF, CITY, S_NAME, KIGO_E, HCODE` 等を文字で保持。`8101` だけを町名の候補にし、`8154` の水面調査区では名前を出さない。`8101` は湖の水面を含むことがあり、琵琶湖や霞ヶ浦の沖で岸の町名が出うる。使う場面が少なく「場所を変更」で直せるので、段 2 では受け入れる。文字は CP932 で読む (狭義の Shift_JIS では 27 図形が読めない)。飛び地は別の図形として同じコードにひも付ける。重複フラグをそのまま別の町にしない。座標系、文字コード、欠落、島・穴を取り込み時に検証する。海岸の形があいまいな所は決めない。
2. 原本は全国 47 件、町名の候補は 231,668 図形、水面調査区は 351 図形。加工版 3 の辞書は 86,992,686 バイト、簡略化前は 122,984,421 バイト。[全国と都道府県ごとの照合結果](region-abr.md)。iPhone の速さと App Store での配布サイズは未計測。
3. 作成時に共有する辺を 1 回だけ簡略化。交点と端を固定し、元の線から最大 3 m、緯度経度を 10⁻⁶ 度単位に丸め、誤差の合計を 4 m 以内に検査。自己交差、穴の消失、隣とのずれ、小島・細い町の消失があれば元の辺に戻す。同じ頂点を通り直すだけの図形と、丸めの誤差に収まるごく浅い交差では、元の辺を残してその近くだけ判定を保留する。前者 133、後者 102 の全体保留を解き、辺が 3 回以上か同じ向きに現れる 51 図形は全体を保留する。整数の差分を可変長で書き、外接矩形と 0.01 度格子で候補を引く。アプリ内ファイルは読み取り専用で、地域ブロックは照会時に検査する。
4. 内外判定は複数の輪と穴を含める。半径 `max(10, 水平精度) + 4` m の円を含む町が一意ならその名前。丁目だけが違い同じ市区町村・同じ町の連続した範囲に円が収まれば町までまとめる。丁目を外したあとに残る「字」は、元の町名に付いた字の記号と確認した場合に外す。まとめた名前に字の記号しか残らなければ、その精度では市区町村まで。元名も保つ。まとめた町のコードは離れた同名の図形を指すことがあるため、場所の同一判定には使わない。
   - 別の町をまたぐ時、精度 100 m 超、正確な位置情報オフ、町名が空欄か判断できない時は、市区町村までで円が収まる場合だけ出す。町名なしの 299 図形のうち市区町村名がある 298 図形に適用する。残る 1 図形は元データにも市区町村名がない。精度不明、海・国外・複数自治体・空白・境界の矛盾では名称を出さない。
   - 加工版 3 では、現在の市区町村と正式名で町字が一つに決まれば、代表点が空欄でも町名を出す。同名や図形の食い違いがある場合は代表点を確かめる (PM の判断、2026-12-25)。京都市では元学区名を外し、通り名は出さない。浜松市では区再編後の区名とコードを使い、区が確かめられなければ浜松市まで。国勢調査の細区分から一つの大字・町を確認できなければ市区町村まで。廃止済みの町字は照合の対象から外す。[照合の規則と出典](../../../apps/ios/Scripts/regions/README.md)
   - [実際の境界・名称とは異なる場合](https://www.e-stat.go.jp/sites/default/files/pdf/gis/notes/00200521.pdf)があり、測位誤差も確定の範囲ではない。
5. 辞書は git に入れず、公式の配布元からの取得と加工を 1 つの道具で行い、同じ原本から同じ成果になるようにする。年、加工版、出典 URL、原本と成果の SHA-256 を git に固定。配布版で照合し、失敗時は名前を出さず位置は持つ。CI は配布 SHA-256 を鍵に完成辞書をキャッシュし、道具の変更時と手動実行時に原本から作り直して照合する。更新は公開年の追加時に差分を検査し、アプリ更新で一式を入れ替える。保存済みの地域と手の選択は書き換えない。端末の検索 p95 50 ms、同梱 110 MB を上限の目標とする。超えたら索引と圧縮を見直し、精度を落とす変更は PM に戻す。

[GIS 利用規約 6 条](https://www.e-stat.go.jp/gis-terms)が準用する [e-Stat 利用規約](https://www.e-stat.go.jp/terms-of-use)は商用利用、加工、複製、公衆送信を認め、出典と加工の明示を求める。一般条件に記録の保持期限は見当たらない。[ABR の利用規約](https://www.digital.go.jp/policies/base_registry_address_tos)も出典と加工主体の明記を求める。設定から開く既存の規約の末尾とデータの説明に、両方のデータの出典と HONOME が加工したことを記載する。背景地図は使わない。全 47 件の ZIP に、個別の権利表示や追加の条件は見当たらなかった (2026-12-25)。

#### 加工版 2 の変更例

件数は図形単位。括弧、読点、空白が重なる場合はこの順で数えた。形状の保留解除と名称の変更は同じ図形でも起きる。市区町村までとした例でも、円が境界を越えれば名称は出ない。

| 変更                                   | 図形数 | 原本の町名の例と加工後の扱い                                                                                                                                      |
| -------------------------------------- | -----: | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 京都市は区まで                         |  5,373 | 滋野藪之内町 → 京都市上京区、嵐山東嵐山中尾下町 → 京都市西京区、勧修椥辻番所ケ口町 → 京都市山科区、竹田竹田向代町 → 京都市伏見区、太秦太秦一ノ井町 → 京都市右京区 |
| 浜松市の旧 7 区は市まで                |    754 | 小松（旧浜北区）、都田町（旧北区）、三島町（旧南区）、入野町（旧西区）、中郡町（旧東区） → 浜松市                                                                 |
| 括弧が残る町名は市区町村まで           |  1,434 | 郡（頴娃） → 南九州市、北郷宇納間（小原区） → 美郷町、大字門川尾末（五十鈴地区） → 門川町、日南市（西町） → 日南市、下田島（西） → 宮崎市                         |
| 読点が残る町名は市区町村まで           |    843 | 西別府、辺川 → 姶良市、大字三ヶ所川曲、岩神 → 五ヶ瀬町、下福良春山、滝 → 椎葉村、大字西川北矢岳、黒原 → えびの市、高城町有水後向、木ノ下 → 都城市                 |
| 空白が残る町名は市区町村まで           |     15 | 「飯盛町開　小島」 → 諫早市、「大字野口　他」 → 門真市、「上野田　下野田」「野牛　篠津」「高岩　篠津　寺塚」 → 白岡市                                             |
| 町名が空欄または無番地                 |    299 | 市区町村名がある渡名喜村、宮古島市、伊是名村、大宜味村、竹富町の図形では市区町村まで。市区町村名もない図形は 1 件                                                 |
| 丁目をまとめた名前から字の記号を外す   |     50 | 稲熊町字三丁目 → 稲熊町、井田町字三丁目 → 井田町、保原町字十二丁目 → 保原町、大字神埼字一丁目 → 大字神埼、字二丁目 → まとめる精度では喜多方市                     |
| 同じ頂点を通り直す図形の全体保留を解除 |    133 | 横浜町 字上イタヤノ木、大船渡市 猪川町字久名畑、住田町 世田米字小股、鶴岡市 小波渡字明ノ下、上山市 河崎三丁目                                                     |
| ごく浅く交差する図形の全体保留を解除   |    102 | 浦河町 東町ちのみ、大崎市 古川荒川小金町、鶴岡市 荒俣字仲川原、大崎市 古川三日町二丁目、鶴岡市 柳久瀬                                                             |

「小文字一丁目」「小文字二丁目」の「字」は町名の一部として保つ。[北九州市の町名・収集日一覧](https://www.city.kitakyushu.lg.jp/contents/924_10102.html)

#### 加工版 2 と原本との比較

令和 2 年の原本から、図形の内側、町の境の両側、県境付近の 2,384,335 点を抽出した。精度 10 m の照会で、簡略化前との比較では返り値の差が 39,171 点あり、名称の矛盾は 0 件だった。丸める前の原本で中心と半径 10 m の周上も確かめ、穴・重なり・自治体のまたぎなどに対する誤判定は 0 件だった。

別の 56,400 点を使った配布用辞書の試験でも、簡略化前と比べた名称の矛盾は 0 件。Mac で照会は p95 0.044 ms、辞書を開いて初めて照会するまでの p95 は 4.50 ms、最大 RSS は 136 MB（計測前 37 MB）だった。

人口で重みを付けた割合は、町丁・字等の 231,668 図形から各 1 点を取り、原本の人口欄で重みを付けて修正前後の辞書を同じ点で照会した。

| 水平精度 | 町名・まとめた町名（前） | 町名・まとめた町名（後） | 市区町村以上（前） | 市区町村以上（後） |
| -------- | -----------------------: | -----------------------: | -----------------: | -----------------: |
| 10 m     |                   89.35% |                   87.83% |             98.37% |             98.82% |
| 35 m     |                   73.52% |                   72.59% |             96.61% |             97.12% |
| 65 m     |                   57.79% |                   57.23% |             94.52% |             95.11% |
| 100 m    |                   43.61% |                   43.23% |             92.08% |             92.76% |

## カメラと写真

### 撮影の経路

iOS 27.0 以上。Xcode 27.3 (27C47) の iPhoneOS 27.3 SDK で `AVCaptureDevice.h`、`AVCaptureSession.h`、`AVCapturePhotoOutput.h`、AVKit の `AVCaptureDeviceDirectionCoordinator.h`、`AVCaptureEventInteraction.h`、UIKit の `UIView.h` と `UIViewReservedRegion.h` を照合した。[Apple のカメラの例](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)に沿って SwiftUI の画面とセッションの管理を分ける。

1. 権限と空きを並行で確認。専用の直列実行環境で `AVCaptureSession` を構成・開始・停止。映像 1 入力に `AVCapturePhotoOutput` と `AVCaptureVideoDataOutput`。録音入力なし。フラッシュは開くたび off、音は OS に任せる。
2. **近接時もピントを優先**。背面 `builtInTripleCamera → builtInDualWideCamera → builtInWideAngleCamera` の順。仮想機は構成が超広角→広角なら [切替倍率](https://developer.apple.com/documentation/avfoundation/avcapturedevice/virtualdeviceswitchovervideozoomfactors) の先頭を 1 倍の基準にし、取得不能・範囲外なら物理広角の 1。仮想機の 1 は超広角なので、入力・出力・`.photo` を確定した後に形式を読み、画素数、品質、`videoZoomFactor` の基準を設定してから開始。再構成でも反映前の映像を出さず、最初のコマから画角を試す。`.photo` の全画角、映像の安定化による切り抜きなし。連続 AF・自動露出、構成切替は自動を許し、接写時は対応機の超広角への切替を妨げない。物理広角固定だと最短距離より寄れない。ピンチは基準 × 1〜6 (機器の上限まで)、読み上げは 1 倍刻み。
3. `activeFormat.supportedMaxPhotoDimensions` の 4:3、4032×3024 以下の最大を開始前の出力と毎回の [撮影設定](https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/maxphotodimensions) に指定。保存は実寸。該当なしなら機種別に再検討。5712×4284 は遅延処理が要り、直後に原本を守れないので外す。
4. HEVC 対応時は HEIC、ほかは JPEG。暗所の細部を優先し、開始前の [maxPhotoQualityPrioritization](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/maxphotoqualityprioritization) と要求を `.quality`、対応時はゼロシャッターラグ有効。押した時刻と最終フレームを固定し、`uniqueID` で結んだ `fileDataRepresentation()` を再圧縮・回転・位置付加なしで保存。同じ枠で表示。完了で停止、撮り直しで再開。撮影の要求が残る間は画面を離れても止めず、押してから保護が済むまで実行の延長を取る。中断中は暗くして押下不可、失敗・解除で再開、メディアサービス再起動で再構成。

16 Pro・Duo で物理と仮想、`.balanced` と `.quality` を比較。各レンズの `minimumFocusDistance` (mm、−1 は不明) を読み、小鉢、グラス、握り 1 貫に明暗各 10 回、遠くから限界前後まで寄る。薬味や縁の合焦数、ノイズ、切替時の構図の跳び、実画素、遅延と保護時間を記録。標準 1 倍と四辺が合い通常距離で劣らず近接の成功が多い方、同等なら物理。暗所で改善がなく、または末尾の保護目標を超えれば balanced。両方未達は PM と実写を確認。

**外の暗い所**は同じ映像の延長。最新の未回転フレームだけを `CIContext` と `MTKView` で描く。内側は向きを適用し等比、外側は縁の近くを鏡写しにして縮小し強くぼかし、`rgba(14,12,10,0.86)` の暗幕を掛ける (縁の 1 列を引き伸ばすと、色の強い写真で縞が出る)。プレビューも同じ。開いた Duo の枠外は暗い地だけ。超広角との同時撮影は近い器で視差が出る。全面 cover は 1 倍の範囲を失う。

**本体のボタンは撮影のみ。** 撮れる時だけ `onCameraCaptureEvent`、`.ended` で 1 枚。2 押し目の保存は [撮影用途の制限](https://developer.apple.com/documentation/avkit/avcaptureeventinteraction) と、待つためだけの電池・発熱・使用中表示から外す。停止後は [音量変更やカメラ起動](https://developer.apple.com/videos/play/wwdc2025/253/?time=337) になりうる。両音量とカメラコントロールで試し、戻っても保護済み写真と選択が同じで保存はされないことを確認。

### 端末ごとのカメラと向き

`fullScreenCover` をタブの上に出す。写真の面は `ignoresSafeArea`、ボタンは別の座標層。キーボードやエラーで写真枠を縮めない。`captureLayout.ts` と同じ 1 つの計算で撮影、プレビュー、飛び始めを決める。以下は pt。上の行 52、保存の左右の余白はモックの `screenMargin` (20)、場所 44、保存 52、シャッター径 72。保存とシャッターは同じ列を使う。

- **通常**　時計を表示。枠上端は上の安全域 + 48 + 12、高さは幅 × 4/3。下の残りから `max(下の安全域,12) + 44 + 52` を引き、場所の上と下、保存の下に 4:4:2 で配分 (前 2 つ切り捨て)。シャッター中心は保存中心の 4 下。
- **SE**　上の配分で場所の下が 24 未満になり、上部に穴のない短い画面。時計を隠し、上端から 52 の下に幅いっぱいの 3:4。場所は枠下端から 12 内側、残りの中央にシャッターか保存を置く。
- **Duo 外**　時計を隠し、画面全体に中央合わせの fill。この形だけ左右が見切れ、保存は左右まで入る。すべて重ねる。保存の下は下の安全域 + 8、場所との間は 28 を基準。左上の × は動かさず、右だけ避け、切り替えは左右のボタンの間で中央。
- **Duo 内・縦**　時計を隠し、画面高の 24% から幅いっぱいの **横 4:3**。上に ×、切り替えとフラッシュ、下に場所とシャッターを通常と同様に配分。写真は折り目をまたぐ。
- **Duo 内・横**　時計を隠し、全高、中央に **縦 3:4**。左右の暗い所に × とフラッシュ (上から 16)、右中央にシャッターか保存。切り替えと場所は写真の上下に重ねる。

`pressGap` は 32。モックには配分によってこれより短い所もある。場所と幅いっぱいの保存が上下に並ぶ所は、写真を変えず周囲の余白から先に確保し、押下枠を重ねない。上の切り替えは表示高 36、押下高 44。場所のシートは写真幅、最初は高さの 66%、入力時に広げ、キーボードと穴の手前で止める。シート内の名前を消すのは選ばず閉じた時だけ。

**確認した範囲。** Xcode 27.3 で使い捨ての iOS 27.3 Duo 1 台に `TabView` と帯から全面表示する小さな画面を置き、`.statusBarHidden(true)` と `.ignoresSafeArea()` を試した。`XCUIDevice.hinge` で閉→開→横持ちへ。3 形とも `isStatusBarHidden=true`、画面の幅すべてが描画領域、下の安全域 34。背面広角は取得できず、カメラの実写は未確認。

| 形と領域       | 右安全域 | `reservedRegions` の観測 (x,y,幅,高さ)              |
| -------------- | -------: | --------------------------------------------------- |
| 外 466×678     |       84 | `.occlusion` は (399.7,29.3,37,37) と (382,0,84,82) |
| 内・横 951×669 |        0 | `.division` は (455.5,0,40,669)                     |
| 内・縦 669×951 |        0 | `.division` は (0,455.5,669,40)                     |

内側は通常の `.division` が空でも `options: .includeInactive` で向きが取れた。27.1 以降は [UIView.ReservedRegion](https://developer.apple.com/documentation/uikit/uiview/reservedregion) を `layoutSubviews` で読み、変わる都度再計算。内側は分割の軸と両方向 regular、外側は compact と右上の占有域から判定。折り目の角度を直接レイアウトに使わない。外の右ボタンの右端は `min(幅 - 16, 右ボタンの高さに重なる占有域の最小 X)`。見本の 392 から観測値では 382 まで寄せる。隙間の上乗せなし、左の × は固定。シート上端は占有域の下端とモックの限界の大きい方。物理的な穴の寸法と OS の操作を避ける範囲は別。録音や通話の表示中の増分、SE の実機は未確認。API のない機種では従来の安全域を使う。

[画面に対する方向](https://developer.apple.com/documentation/avkit/choosing-a-camera-by-the-direction-it-faces) は裏返すと変わる。使うのは常に `position == .back`。DirectionCoordinator の初回通知を待たず、開閉でレンズを選び直さない。画面は `WindowOrientations` に従う。

[RotationCoordinator](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator) を入力と表示レイヤーに結び、表示用角度を監視し、未回転の映像に描画時だけ適用。撮影用角度は押した瞬間に固定し、対応を確認して写真の `AVCaptureConnection.videoRotationAngle` に渡す。[写真の回転は EXIF に入る](https://developer.apple.com/documentation/avfoundation/avcaptureconnection/videorotationangle)。向きを二重に掛けない。開いた縦は端末自体が横向きというのが見本の前提。開閉だけで一律に 90 度加算しない。撮影後に姿勢を変えたら元の向きと縦横比で新しい枠に fit する。真下を向けた時、左右両向き、半開き、開閉中の実際の角度・EXIF・表示と見本の一致は実機で照合。食い違えば原本を切らずに PM へ返す。

### 写真を保護する書き方

1. `Application Support` に環境・本人別、撮影と受信別に品・写真 ID で保存。DB と原本は `completeUntilFirstUserAuthentication`。まず撮影情報 (ID、時刻、時差、その時点の位置、写真属性) を付随ファイルに、次に原本を書く。同一ボリュームで一時名→長さ・SHA-256・写真の全画素の復号確認→`F_FULLFSYNC` (非対応だけ `fsync`、実機で記録)→閉じて最終名へ原子的に移す。縮小版は対象外。範囲外の時差や不正な時刻帯・位置は、該当する値を空にして原本を保護する。
2. DB は `foreign_keys=ON, synchronous=FULL, fullfsync=ON` を接続ごとに確認。[SQLite](https://www.sqlite.org/pragma.html#pragma_fullfsync) と [電源断の限界](https://developer.apple.com/documentation/xcode/reducing-disk-writes) に注意。両ファイルと `drafts` の確定で保護済み。失敗時はメモリに保ち再試行は下書きまで。場所・切り替え・後着は `drafts` だけに版を上げて書く。画面と撮影からは、DB とファイルの読み書きをメインスレッドの外で直列に行う `RecordStorage` を呼ぶ。
3. 保存は原本を再照合し、版を条件に品・写真・対応・所属・場所と店・位置・`roll_jobs`・送信列と対象・下書き削除を一括確定。再押下は同じ結果。次に付随ファイルへ保存済みの記載を追記 (原子的置換)、中断時は起動時に DB から補う。撮り直しは `drafts.status=discarded` を確定して両ファイルを消し、最後に行を消す。下書きの確定前に失敗した撮影も対象にし、隔離先に同じ品・写真 ID があればそちらも片付ける。
4. **起動のたび**、本人の削除記録・破棄中を先に処理し、下書きと品の行がない原本を品・写真 ID で照合する。保存済みの原本のバイトは表示や送信の前に照合する。下書きの原本が破損・欠損していれば、ファイルを保って編集中の枠から外す。健全な下書きの付随ファイルが欠けていれば、DB の撮影情報とハッシュから補う。品・下書き・削除記録がない健全な原本は同じ ID の下書きに戻す。原本の改名直後に落ちても拾う。受信分・一時名は除く。通信前に下書きを開く。
5. DB を開くときに `PRAGMA quick_check(1)` で記録の表も調べる。使用中に SQLite の破損が分かった場合も含め、**DB 破損・消失時**は旧一式を隔離する。旧撮影フォルダを改名後に新 DB を開く。破損時は段 1 の `openLocal` で鍵から本人を戻し、**圏外でも撮影・保存**。鍵なし・DB 消失はログイン後。再起動でもこの分は 4 の対象外。新規分を上書きせず、つながれば読める旧 DB の削除記録を先に送り、本人の全件を受け直す。
6. 旧分は削除・破棄優先、既着なら照合した原本だけ結び直す。完全な送信列・下書きは元 ID で復帰。品も削除記録もなく原本だけ健全なら**保存済みの記載があっても同じ品・写真 ID の下書き**へ。場所の選択と食事は復元できず、写真追加も再実行しない。時刻・時差は付随情報→EXIF→更新日時と時差不明。旧 DB の下書きや送信列が壊れていても健全な原本を救出する。付随ファイルがないときは救出時のアプリの版、ビルド、インストール ID を持ち、救出時に補ったことを記録する。救出順は編集中の次から新しい順に 1 枚ずつ。新 DB 確定後に移動を完了し、中断時は同じ ID を照合。削除記録も失い消し残した写真は下書きに戻りうる。

### 空きと端末の保管量

[重要な書き込みに使える容量](https://developer.apple.com/documentation/foundation/urlresourcevalues/volumeavailablecapacityforimportantusage)を開く時、撮り直し、再試行、前面復帰で読み、押した時はその値を使う。押してから読むと、待つ間に画面を離れて写真を失い、止めたコマと撮れる写真もずれるため。読んだ後に足りなくなれば、保護の失敗として受ける。初期の 1 枚の見積もりは `max(24 MiB, 直近 20 枚の最大長)`。これの 2 倍と DB 等の 32 MiB、合計初期 80 MiB 未満で `camera-full`。縮小版を先に片付けて再判定。不明なら通常の空き容量でも試し、不明を 0 と扱わず実書き込みの失敗を受ける。`PrivacyInfo.xcprivacy` の [DiskSpace 理由 E174.1](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) を宣言し、容量・派生値を送らない。

表示用は長辺 256 と 1024 px、拡大は原本から画面解像度へ必要な分だけデコード。`Caches` に合計 256 MiB、超過時は最近使っていない順に 192 MiB まで。メモリ 48 MiB、警告で解放。キャッシュは再生成できる。**保存時に `needs_upload` を立て、一致する保存の確定応答か受信で解除**。未確認・下書き・再送対象・転送中・写真追加中・保留中は原本を守る。解放は現在の世代で R2 の長さと SHA-256 を照合した保存確定、原本取得、または `photos/prepare` の `verifiedLive=true` の応答があり、不足一覧の最後まで適用したことが条件。変更一覧や不足一覧に載らないことだけでは原本の確認に使わない。最近の 1 GiB を目安に残し、空き 512 MiB 未満なら古い順に解放。最新の食事分は最後にする。解放候補の根拠が古いか未取得なら、必要な容量に当たる分だけ、記録の送受信と写真の取得の後に 1 回の同期で 2 枚まで再確認する。新しい記録の同期や表示の要求が来れば再確認を中断する。未確認の古い原本は最初の再確認を待つ。再確認に失敗した原本は保持し、空けられる容量には数えず次へ進む。未試行を再試行より先に選び、再試行は写真ごとに間隔を空ける。`upload` は同じ原本・保存 ID の再送に回し、回せなければ再確認の失敗として扱う。欠けた時は見える写真を先に再取得し、破損したバイトで表示しない。

`records/head` の問い合わせ中は、答えを DB に反映するか通信失敗が決まるまで解放を待つ。失敗後は、現在の世代で一度完了した不足確認が有効なら解放を続ける。

R2 で原本が失われ、端末がその事実をまだ知らない間は、直前までの確認に基づいて端末の原本を解放しうる。

### カメラロール

[追加だけの許可](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app)を着地後かダウンロード時に聞く。写真・端末ごとに直列化し、先にダウンロードした処理に合流。成功済み・他端末受信分は自動追加しない。撮り直しても追加分は消さない。

1. `pending` で未依頼なら起動時に続ける。拒否は `denied`、ダウンロードだけ設定へ案内。依頼直前に `submitted=true` を確定。`PHPhotoLibrary.performChanges` 内で `PHAssetCreationRequest` に原本をコピー、`creationDate`、既知の `location`、27.3 以上の `timeZone` を設定。[仮の識別子](https://developer.apple.com/documentation/photos/phassetchangerequest/placeholderforcreatedasset) を得たら同じ変更ブロック内で `roll_jobs.local_id` に短く書き、DB ロック中に Photos を待たない。
2. 成功の返事だけ `written`。明示的失敗は `failed`、ダウンロードなら再試行、自動なら帯で知らせる。下書き分は保存時、以後は結果と同時に `roll` を積む。成功した端末だけ「カメラロールにあります」。その後の削除は不明。
3. `submitted=true` から結果記録までに終了したら `failed, uncertain=true`。仮 ID だけでは成否不明なので帯で知らせず、自動再追加もしない。仮 ID は端末だけに保つ。依頼直前の終了では追加が漏れうる。ダウンロードは保存前のプレビューだけ。保存後の拡大は閉じるだけで、品の「…」は「記録から外す」のみ。

## 同期とサーバー

原本の先行保護、同じ ID の再送、持ち主別の確定順、原文、削除記録は試作から採る。場所は `place` に独立させ、巻き戻す `undo` は廃止。監査ログと DB のレプリカは作らない。

### サーバーにだけ置く表

- `restore_state(singleton)` は `epoch uuid` 1 行。初期化・復元・切り戻しごとに新しい UUID v4。大小を比べない。
- `sync_heads(account_id)` は `high bigint default 0`。初回作成。同期の確定は本人の行で直列化。
- `record_changes(account_id,seq)` に `op, kind, save_id?, item_id?, meal_id?, photo_id?, body?, digest?, committed_at`。`(account_id,op)` 一意。本文は bytea。
- `photo_objects(account_id,photo_id)` に `item_id, save_id?, object_key, sha256?, byte_count?, media_type?, state, expires_at?, verified_at?, retired_at?, erased_at?`。`reserved/live/missing/corrupt/retired/erasing/erased`。キー一意。状態と期限、本人・状態・写真 ID に索引。`reserved` の期限なしは R2 の物が見つかったか、まだ不在と確認できていない予約。定時消去は期限の付いた予約だけを対象にする。

`app` は段 2 の全表に SELECT (使い方は本人・イベント ID・期限の列だけ)、`restore_state` 以外に INSERT。UPDATE は `sync_heads.high`、`record_changes(kind,body,digest)`、`photo_objects(save_id,state,expires_at,verified_at,retired_at)`、`place_decisions.seq` のみ。DELETE は共有表のうち削除記録以外だけ。消去専用ロールは写真の対応と `photo_objects` の参照、後者の状態・期限・消去時刻の更新だけ、使い方の期限処理は API の `app` で行の削除、`backup_reader` は参照。復元表の更新は復旧担当だけ。実ロールで許可・拒否を試験。

### 通信の契約

[共通のヘッダと認証](../../tech/server.md#共通のヘッダと答え)、`/v1/`、原則 POST。本人・最低ビルド・`owner` と `epoch` (初回 head のみ省略) を検査。成功 JSON は `200, owner, epoch, high` と以下。`packages/api` の routes、errors、Schema、例、Swift 生成を同時更新。

- `records/head`　`cursor, anchor, afterPhotoId?` → 末尾と `needPhotoIds, more` (本人の missing・corrupt、写真 ID 昇順で指定 ID より後の 64 件)。
- `records/changes`　`after, anchor, through` → `entries[], more`。開始時の high まで昇順、応答 512 KiB 以内で改ページ。空のページは `more=false`。
- `records/commit`　`operations[]` (1〜2 件) → 要求と同じ件数・順で操作ごとの結果を返す。`op` は重複させず、2 件なら `save` または `locate` と対になる `place` に限る。
- `photos/prepare`　`itemId, saveId, photoId, sha256, byteCount, mediaType` → `ready/upload`。現存する対応がある `live` の場合に限り、R2 の全バイトを読み直して照合できた `ready` に `verifiedLive=true` を付ける。
- `PUT photos/content` は写真 ID・保存 ID と原本、`POST photos/read` は写真 ID → 原本。PUT は `X-HONOME-Owner/Epoch/Photo-Id/Save-Id` (各名に接頭辞)、原本応答も同じヘッダ。PUT と原本応答は `Content-Type` と `Content-Length` も検査する。PUT は予約した原本を保存操作の確定前に送れる。転送先変更禁止。
- `usage/events`　最大 50 件 → `accepted, rejected` の ID 配列。

**応答**

- commit の 200 は確定 (`committed`・`purged`・`voidRemove`・`alreadySaved`・`removed`) または未確定の `needPhoto` (写真 ID)・`emptyMeal`。`removed` は先に確定した削除記録を返し、要求と別の `entry.op` でも要求の送信行を解決する。`purged` と `voidRemove` の `entry.kind` は結果と同じ、`alreadySaved` は `save`、`removed` は `remove`。PUT は 201 成功、412 既存 (本文は空)。どちらも commit で確認。
- 409 は `sync_reset`、`request_mismatch`、`retired`、`busy` (予約・破損確認・消去中)。`sync_reset` は現在の小文字の `epoch` を返す。世代の違い、`anchor` の不一致、末尾の後退、`through > high` が対象で、同じ `epoch` が返っても照合に入る。操作に起因する commit の 409 と 422 は該当の `op` を添える。
- 400 は形式、403 の `owner_mismatch` はログイン中の本人と要求の持ち主の不一致、404 の `record_not_found` は対応なし・他人の記録、413 の `payload_too_large` は上限、422 の `content_mismatch` は内容不一致。写真の取得は、本人の写真の欠落を `photo_missing` (404)、破損を `photo_corrupt` (409)、消去済みを `photo_erased` (410) で返す。401・その他の 403・429・503 は共通。

`RateLimiter` に本人別の毎分枠を追加。head・changes 合計 240、commit・prepare 240、写真転送 120、使い方 10。429 は `Retry-After` を返す。

`entry={seq,op,kind,body,digest}`。本文は持ち主、`op, kind, changedAt, saveId?` と下記の値 (列名を lowerCamelCase) の JSON 文字列。UTF-8 で最大 64 KiB、`digest` はその SHA-256。型・重複キー・範囲・本人・対応を検査し、本文の文字列やキーに NUL や対にならないサロゲートがあれば断る。受信した本文に未知の列挙値があれば、その 1 件を原文とともに保留する。本文に `seq` を入れず、確定順は外側の `entry.seq` に持つ。再送は原文のまま。消去後は `purged`、本文と digest は null。

- `save`　`item, photo, link, membership, location, pairedPlaceId?`。各表のキーと属性。`choice=kept` で見ていた決定 ID があれば、その決定と必要な店の控えを同封。初めて見た食事にも追加できる。
- `place`　`decision, shop?`。同じ ID の店なら同じ登録時の値を渡す。新規、選び直し、後着の決定は各 1 件。保存と同時なら共通の `saveId`、シートからは null。品が外れてもこの操作を取り消さない。
- `locate`　`itemId, saveId, location, pairedPlaceId?`。保存時の pending を終える。品の位置はこれだけで、食事を自動で補う時は別の `place` を対にする。
- `roll`　`photoId, saveId, installId, state, localId?, cloudId?, finishedAt`。記録済みの本人の写真だけ。
- `remove`　`itemId, removedAt, photoId?`。食事全体を対象にしない。元の保存 ID も写真本体も不要。
- `voidRemove`　`owner, op, kind, changedAt, itemId`。運用の誤削除を無効にする受信専用の本文。

**確定。** `save/locate` と同時の `place` は別 ID、同じ書き込み・送信で両側とも一括確定。ページをまたげば両方そろって表示。シートの変更は単独。全品に効く変更は対象集合に全品を入れる。`locate, roll` は保存後。後続品は決定の控えから店と食事を先に作れ、再選択扱いにしない。

写真はロック外で照合。停止中に DB を切り替えるため epoch は SELECT ([FOR SHARE は UPDATE が必要](https://www.postgresql.org/docs/17/sql-select.html))。本人の head、対象の `photo_objects` の順で FOR UPDATE し認証・世代・予約・照合値を再確認。**無効な remove に voidRemove → 削除記録 → 消去済み op に purged → 同じ op の本文比較** (同値は前の結果、相違は request_mismatch) → 新規の順。業務表・操作と `high+1` を同時確定する。

**同じ下書きを別々に保存。** 同じ品・写真・ハッシュの別保存は他方の予約が有効なら busy、確定後は後発の保存も場所も受理せず `alreadySaved` と先着の保存を返す。別原本は不一致で保留。返事・受信のどちらでも後発の保存と対の場所を送信列から `superseded` へ移し、所属を先着にそろえ、写真追加結果・未解決の位置を採用 ID に結び直す。**食事 ID が同じ時だけ**後発の手選択を元の原文のまま単独の `place` として一度積む。`saveId`、決定 ID・親・深さを保ち通常の勝敗に従う。後続の品が同封する控えと同じ決定なので、届く順によらず照合できる。食事 ID が違えば控えだけ。後発の仮表示も解く。以上を一括確定。

**外す。** 両側で削除記録、非表示、対応解除と送信待ちか確定番号を一括確定。保存前でも受け、削除記録はアカウント削除まで保存・測位・写真追加に優先。品の送信と未開始の写真追加を止め、転送中は中断を試みる。食事の `place` は単独で送る。送信の開始を記録してから送る。一度でも送り始めた操作の原文は保持し、未送信の本文を変える場合は操作 ID も新しくする。後発の保存が受理されなかった場合も、一緒に送った場所の原文を保ち、場所の操作だけを送る。現存品なしの `emptyMeal` は手元の未送信品を送り再試行。なければ全件受信後に片付ける。別端末の品が後着すれば同封の控えから戻せる選択だけ戻す。

決定の親子と確定番号、店の名前は端末に残す。あとから届いた品の控えが古い決定を指していても、その食事の勝った決定と店名を戻すため。現存品、送信待ち、編集中・控えの下書きが使わなくなった店は、控えの座標を片付ける。

### 保存と対の場所を確定する決まり

- 保存と対で送った `place` は、保存が `alreadySaved` なら受理しない。保存が `removed` なら、食事に現存品があれば `place` を受理し、なければ `emptyMeal` を返す。保存が `needPhoto` なら両方とも確定しない。
- 単独の `place` は、`saveId` が未知か外した保存を指していても、食事に現存品があれば受け、なければ `emptyMeal` を返す。送り始めた `place` は対の保存がなくても `save_id` を保ったまま単独で送る。親の決定が未着でも受け、親が届いたら食事と深さを検査し、決定の順を決め直す。
- 店の控えは `shop.saveId` が外した保存を指しても受け取る。端末とサーバーは、位置のある控えで空の座標を埋める。座標が入っていればその値を維持し、サーバーは登録時に座標があった店についても、座標が空の控えを受ける。
- サーバーの復元では、座標の片付けで原文をなくした `place` を元の操作 ID で送り直す対象から外す。原文のある操作と品を照合・再送してから、現存品のある食事の場所を照合する。端末に残した勝ち決定が復元先に欠けており、復元先の勝ち決定がその祖先であるか、まだ決定がない場合は、場所の値を新しい単独の `place` で補える。復元先の勝ち決定を親にし、決定がなければ、手の決定は深さ 1、自動の地域は深さ 0 とする。店は元の登録 ID と店名を使い、座標は空で送る。操作 ID と原文は送信前に固定する。復元先に同じ場所がある場合や、祖先と確認できない別の決定が勝っている場合は補わない。復元先に現存品が届いたときに照合できるよう、食事が空の間は端末の決定と店名を保持する。

### 読み取り、再試行、未送信

1. 起動・再ログイン・前面/通信復帰・端末確定・シート表示と前面中 60 秒ごとに同期。処理中の要求は次回にまとめる。
2. `head` で復元を検査。空の端末は `strip-restoring`。番号順で through まで受けてから手元の新規分と統合。写真だけ新しい順に見えるものから取り、長さと SHA-256 一致後に移す。
3. `anchor` (最後に読んだ番号の操作 ID、本文消去後も不変) と連番を確認。ページごとに原文、適用、番号と anchor を一緒に書く。欠番・壊れた外枠は再取得。未知の種類や壊れた本文は個別に原文と理由を保留して進む。依存先到着時・解読版更新時に再適用し、削除を常に優先する。未知欄を失う全件上書きはしない。外した品への解読済みの変更が依存先を待っていた場合は保留を終え、同じ一覧では削除を取り消したときの再取得に必要な番号を残す。
4. 通常は削除、保存と対、単独の場所、後着、原本再送の順。一覧障害中も送れる。復元時は後述。`op,digest` 一致の返事で `accepted_seq` を設定 (cursor 不変)。返事の前後を問わず一覧から `inbox` に原文を書く時に送信行を消す。削除は品 ID 一致で解消、場所は維持。`purged` は原文も破棄。
5. 通信失敗、5xx、想定外は 2、5、15、30、60 秒、以降 5 分間隔 (±20%)。400、403、404、409、413、422 は 1 分、5 分、以後 15 分。429 は `Retry-After` 以降。401 は `SessionManager.authorized(ticket:)` で 1 度更新、失効なら本人待ち。古い版は停止。sync_reset は復元手順、retired は削除を受信して解決。時計後退で最大間隔を超えたら補正。更新と再接続時もサーバー指定待ち以外は再試行。
6. 写真の送信係は prepare と PUT を 2 枚まで並行で行い、終わった結果を同期の本線へ渡す。本線は受信、削除、確定、取得、解放前の再確認を行う。削除や場所の変更、表示中の写真の取得、送信の終わった保存の確定は、ほかの写真の PUT を待たない。確定は直列で、品の中の依存と復元時の再送順を守る。送信枠は prepare と PUT を実行中の写真が使う。枠が空いたら、再試行時刻を迎えた先頭の写真も送れる。送信中と確定待ちは合わせて最大 3 件まで持つ。枠が埋まって先頭の再試行が来たら、確定待ちの結果を 1 件手放し、元の送信待ちの行と写真から後で照合する。送信と取得は各 2 枚、合わせて最大 4 枚。PUT が時間切れになったら送信を 1 枚ずつにし、回線の種類が変わったら 2 枚へ戻す。同じ回線のまま送信が成功しても 1 枚を保ち、低速回線で 2 枚同時の時間切れが続くのを防ぐ。PUT は原本ファイルから送り、取得の空き容量は取得する 2 枚分で確認する。送信が 2 枚とも止まっても表示中の写真を取得でき、各方向で一度に読み書きする量を 2 枚分に抑えられるため。
7. 送信係は各写真の [実行延長](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time) を持つ。画面が非アクティブになっても進行中の送信を続け、実行延長の期限までは裏でも本線を起こして確定まで続ける。送信係は、本線が自分の実行延長を取ってから延長を返す。裏で新しい写真の送信を始めるのは、本線と送信係の実行延長がある間に限る。延長の期限では取り消して転送行を片付け、前面に戻ったら再開する。転送行は prepare と PUT の間だけ持ち、確定までは送信待ちの行と原本を保つ。返事が途絶えた試みは元の ID と原文で照合し、失敗した写真は間を空ける。[background セッション](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)は転送先変更を断れず期限とログアウトの制御にも不向き。

`setOnline` は通信可否が変わったときに反映する。回線の種類は `setNetworkInterface` に渡す。初回の値と同じ知らせの繰り返しは登録だけで、種類が変わったときは進行中の PUT を取り消す。回線の変更や期限による取り消しは失敗回数に数えない。

**品数**は `outbox.accepted_seq` が null の操作の `outbox_items` と原本再送対象の和集合。場所だけなら全対象、削除待ちは全体にだけ数える。下書き、使い方、受信待ちは対象外。帯・シートはその食事の現存品に限り、最初の未確定からオンライン 8 秒、圏外なら即時。再試行で時計を戻さない。ログアウトは全件を即時に数える。

## 写真の受け渡しと消去

**写真用 Worker が [R2 に直書き](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/)**。[署名付き URL](https://developers.cloudflare.com/r2/api/s3/presigned-urls/) は発行後も期限まで使え、途中で止められないので使わない。署名鍵・追加依存・MD5 も不要。

Miniflare 5.20261217.1、架空の 2,500,000 バイト。内部転送で `onlyIf` の Headers・`etagDoesNotMatch:"*"` とも 8 並行で 1 勝、重複は null、SHA-256 相違は例外で未作成。AWS CLI 同梱 SDK の署名でも 1 勝 7 件 412、条件欠落 403、内容違い 400。双方再取得で SHA-256 一致。[S3 の原子性](https://developers.cloudflare.com/r2/api/s3/conditional-operations/) と実際のバインディングは別に検証する。

1. 写真は非公開の Cloudflare R2 Standard だけに置き、バックアップは取らない (作り手の判断、2026-12-25)。[apac は希望](https://developers.cloudflare.com/r2/reference/data-location/)。環境別に `photos/<account_id>/<photo_id>`。キーは別内容に再利用しない。API が認証・予約確認後 [Service Binding](https://developers.cloudflare.com/workers/runtime-apis/bindings/service-bindings/http/) で非公開の写真用へ渡す。作成・照合・取得のみ。任意キー・メソッドの中継、アプリからの削除・上書き禁止。
2. `needPhoto` なら prepare で本人・品・保存・写真・検証値を予約。行がないか期限なしの `reserved` なら、R2 が不在と分かってから 24 時間の期限を付けて `upload` を返す。存在して長さ・SHA-256 が一致すれば期限なしのまま `ready`。期限なしでも commit は受け付け、同じ照合を行う。すでに期限のあるふだんの予約は、R2 に物があっても期限を外さない。期限切れは同じ品・原本だけ再予約可。旧予約を拒否。削除優先、erasing・corrupt は busy。未確定の値と食い違う既存物は 422 で保留。
3. PUT は有効な reserved か missing に限り 100,000,000 バイトまで。予約と型・Content-Length を照合し、既知長の本文を `put(key,body,{onlyIf:new Headers({"If-None-Match":"*"}),sha256})` に渡す。転送中は DB 接続を解放。PUT・読出しは本文完了までの上限を [Worker](https://developers.cloudflare.com/workers/platform/limits/#duration) 600 秒、端末 630 秒に延長。端末の読出しは [URLSession の要求タイムアウト](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/timeoutintervalforrequest) で、進みが 30 秒止まったときも打ち切る。PUT の待ちは 30 秒に、最初の 4,000,000 バイトまでを毎秒 16,000 バイトで送る時間を加える。送信バッファに入った後、相手が読み切るまでの時間を見込む。prepare のサーバー側は通常 12 秒で、R2 の全読みを始めたときだけ開始から 225 秒に延長する。上限の 100,000,000 バイトを 512 KiB/秒で読み、前後の処理に 30 秒を見込む。端末側の prepare は、保存前と受信後の破損確認では 30 秒で打ち切る。原本の解放前の再確認だけ 255 秒まで待ち、記録や表示の要求が来れば取り消す。切断時は再照合後に初めから。認証・予約を前後で確認。412・応答喪失も commit に戻り、長さと `checksums.sha256` (なければ [DigestStream](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/) で再読) 一致で live。取得は本人・現存対応・live に限りキャッシュ禁止。本文・鍵・ID 付き URL のログ禁止。
4. live の取得は応答前に R2 の長さと SHA-256 を照らす。不一致か取得した長さが違うときは再読。受信不一致で端末が prepare を呼んだ時もサーバーが再読。確定済みの長さ・SHA-256 と合えば維持、不在なら missing、読み切って不一致なら corrupt。通信失敗は再試行。
5. 各端末は high 不変でも head の不足分を確認。現存品の健全な原本があれば `needs_upload` を立て、元 ID で prepare → upload の時だけ PUT → 元の save を再送。既着でも commit で照合し、対応があれば live に戻す。再送時はその確定応答でのみ解除。**R2 で失った写真がどの端末にもなければ、品と対応は保つが写真は戻せない。**

**配布条件。** 開発環境で直書きの試験を再現し、内部転送前後の Content-Length と R2 の実長一致、途中切断で部分ファイルも live もなく、応答直前の切断でも再送後に完全な 1 枚だけになることを確認。長さを失う時は [FixedLengthStream](https://developers.cloudflare.com/workers/runtime-apis/request/#set-the-content-length-header) に予約長を指定して再試験。前面で 128 kbps・2.5 MB (片道理論値約 156 秒) の送受信完了、期限超過後の回線回復で未送信 0 も必須。

### 写真の消去

本番は [Cloudflare の定時実行](https://developers.cloudflare.com/workers/configuration/cron-triggers/) 専用 Worker を毎時 17 分に起動。R2 の権限が他社に要らず、失敗しても期限内に再試行できる。開発は手動。消去用に呼出経路を設けず、公開 API に R2 の鍵・バインディングを渡さない。

- 外す確定で自端末、ほかの端末は受信時に表示・転送を止め、最後の対応が外れた原本・縮小版・付随情報を消す。中断時は再起動で再開。カメラロールと端末バックアップは対象外。
- サーバーは受理時に品、位置、対応、追加結果、不要な店・空の食事の履歴、該当する同期本文を消す。受信原文も端末で同様。残る食事の決定と共有写真は保つ。最後の参照なら同時に retired、再リンク・新規取得を即時拒否。既に流れたバイトは回収できない。
- **R2 からは受理後 30 日以内に消去** (作り手の判断、2026-12-25)。DB 復元に備えて 29 日待ち、残り 1 日で再試行。本人の操作は取り消せない。毎日の DB の写しは 31 日で消え、事業者の物理消去期限は未確認。
- 期限順に 100 件ずつ、10 分で打ち切る。予約・確定・対応変更と同じく `photo_objects` を FOR UPDATE。参照ゼロで 29 日経過の retired か期限切れ reserved だけ erasing にし、転送を止める。
- erasing は転送上限を過ぎた次の回に参照ゼロを再確認し、[R2 から消して不在確認](https://developers.cloudflare.com/r2/reference/consistency/) 後 erased。corrupt は消去用が独立に再読し、一致なら live、不一致だけ消し、不在なら missing。どちらも処理前に `expires_at` で 20 分確保 ([実行上限](https://developers.cloudflare.com/workers/platform/limits/#duration) 超)。R2 操作はロック外、状態・期限一致時だけ結果を反映。中断は次回再開。不明物は消さず、期限切れ予約だけ再予約可。

- 期限切れの予約や使用を終えた写真を erasing にする最初の回は、`expires_at` を 20 分先にして転送終了を待つ。次の回で、参照がなければ再び 20 分確保して消す。使用終了時刻がない消去済みの期限切れ予約は、確定時に `needPhoto` を返し、同じ品と原本で再予約・転送・確定を受け付ける。
- R2 の取得・消去・不在確認はそれぞれ 30 秒で待つのをやめ、次の写真に進む。破損確認の全読みには 30 秒に 512 KiB/秒で読み切る時間を加える。応答が途絶えた写真は確保を残し、次の回でやり直す。
- 破損の判定は、原本の全バイトを読み切ってから行う。破損の確かめ中に記録が外れたときは、R2 に消去を送る直前に状態と確保時刻を確認する。すでに送った消去が取り消しと重なる場合に消えるのは、照合で不一致が確定したバイトだけ。復元・切り戻しは実行中の処理をすべて止めてから行う。

## ログアウト、引き継ぎと障害復旧

- 起動は段 1 の `launchDecision`。撮影中の失効・旧版判明は通信を止め、保存か撮り直し後に表示。設定・別アカウントからのログアウトは全未送信と下書きの有無 4 通りで確認し、止めない。
- `SessionTicket` の account・session・generation を各 await 前後と DB 適用時に照合。ログアウトで観測・転送を中止、写真と候補を画面とメモリから外す。直前の PUT は元の予約に限定。遅い返事を捨て再ログイン後に照合。全端末の全件消去は本人の削除依頼受理時だけ (段 20)。
- [iCloud バックアップ](https://support.apple.com/ja-jp/108770)には DB、下書き、未送信の原本を含める。再取得できる原本と縮小版は[除外](https://developer.apple.com/documentation/foundation/using-the-file-system-effectively)。別端末に鍵は移さず再ログイン後に削除記録と受理 ID を照合。端末専用の ID と DB の値が違えば新規分から `install_id` を更新。写真追加は再実行しない。写真と行がそろった下書き・未送信を戻し、欠けた原本は再取得できなければ保留。実復元は未確認。
- チーム変更は別アプリ。旧版の全端末・本人別に下書きを保存か破棄。撮影を止め、未送信・受信保留 0 と末尾一致を確認。新版と本人・全品 ID・食事・決定・削除記録・原本 SHA-256 が一致するまで旧版を保つ。手元用アカウントは移さない。

### サーバーを過去に戻したら

[戻す手順](../../tech/server.md#戻す手順) の再開後に、**iPhone の控えから不足分を自動で送り直す** (作り手の判断、2026-12-25)。照合を待つ間の端末紛失に備える。監査ログは作らない。

1. API・転送・定時処理を止め、終了後に別 DB へ戻す。全セッションを失効し epoch を更新。切り戻しも同じ。[復元時の SQL](../../../infra/db/restore-photo-reservations.sql) で古い `reserved` と使用終了時刻がない `erasing` を期限なしの `reserved` に戻す。使用終了時刻がある `erasing` の期限は外さない。行のない物も消さない。復元後の prepare は行のない物・期限なしの予約に、R2 の不在を確認するまで期限を付けない。消去期限の近い順に確認。
2. **再開前**に作り手承認の `db-restore` で、復元先にない本人を旧 DB かその写しから戻す。元 ID と Google `sub` の対応、同意一式と参照文書の版・ハッシュを確認し、競合がなければ `accounts → account_identities → consent_events` を元の ID で一括コピー。`consent_seq` と連番を照合。鍵は移さない。既存ログインを使い、専用表は作らない。証拠不足・別 ID と競合なら結ばない。`account_not_found` なら従来どおり「ようこそ」へ。旧記録は隔離し、新アカウントには見せず送らない (仕様書の同期 9 の例外)。
3. 運用の誤削除だけは誤りの前に戻し、作り手が確証を得て指定した本人・品・削除 op を移行から除く。復旧担当が同じ op で `record_changes` に `voidRemove` (品 ID 付き、再復元でも継承) を確定。端末からの新規作成は禁止。再送にもこの行を返し、端末では一致する削除記録だけ解除し全件から品を再適用。本人の別の削除は必ず有効。
4. **旧 DB を読めれば再開前に有効な削除記録を移す**。不足分を元 op で再採番し、元の受理・使用終了時刻を継ぐ。旧 DB やその写しで元の受理時刻が分からなければ再受理から 30 日とし運用に通知。端末時計に遡らない。削除記録や時刻を失うと元の期限は保証できない。
5. 本人の再ログイン後、epoch 相違・anchor 不一致・末尾後退で古い応答を捨て、表示・撮影を維持。一括で `compare` にし inbox の原文を元 op で outbox に合流。旧 seq は `accepted_seq` と `replay_order` に保持し、返事だけ届いた分も同様。新 epoch を記録し、inbox・cursor・anchor を初期化。古い seq を勝敗には使わない。破棄・消去・無効化済みは再送しない。
6. **各端末が手元の削除記録を最初に再送** (受信分も元 op・本文)。写真 ID は既存対応と照合し、品がなくても使用終了を再建。その後全件受信し既着・削除済みを引く。照合中は帯・シート・ログアウトとも元の未送信と新規分だけ数える。完了時に不足分だけ対象集合を再建し、`accepted_seq` を空にして一括で数に加え `replay` へ。帯の 8 秒は不足判明から。
7. 不足分を **旧番号順** に元 ID・原文で送り直し、保存と場所などの対は一括。写真は prepare で照合。未採番はその後に通常順。削除は常に先、未知は保留。`emptyMeal` は保存後に再試行。末尾まで受信して通常に戻る。中断後は各段階から再開。再復元時は直前の確定分、残る旧番号順、未採番の順に保つ。旧 DB が読めず古い端末だけつながると、削除記録を持つ端末が来るまで外した品が戻りうる。

## 本番の用意と費用

[環境と鍵から作り手へのお願いまで](../../tech/server.md#環境と鍵) の差分。開発は main から自動、本番は作り手が承認した仕事だけ。自動のテスト、エージェント、開発版は本番に触れない。

- **配備。** R2・DB・接続先・Google ログインは環境別。`server-dev` は DB→写真用→API→写真消去用。`server-prod` は同じ成果で隔離した DB を移行して試す。失敗時は定時処理を止め Worker を戻す。
- **使い方。** 本人確定後の `appOpen, cameraOpen, shutter, save, retake, placeChange, remove, download, permission` 限定。詳細は `shop/home/region` (場所なしは null) か許可の種類と結果。回答時、端末確定時、ダウンロード成功時に採り ID で重複排除。余分な欄 (自由入力・座標・写真・品や店の ID・URL 等) は行ごと拒否。低優先、500 件・7 日超で古い順に破棄。発生 (未来なら受信) から 365 日で失効し毎日消す。復元時も適用。期限処理は API の日次処理に含め、ほかの片付けとは別の取引で成否も別に記録する。受付時の同意と配備の境目は [サーバーの使い方の記録](../../tech/server.md#使い方の記録)。
- **通知。** 対象なしを含む正常終了が、写真の定時消去で 3 時間、日次の片付けと使い方の期限処理でそれぞれ 26 時間なければ知らせる。写真の消去期限まで 12 時間で未完の時と、欠落・破損の発見時は件数だけ通知。commit・prepare・転送の拒否 (通常の 412 等を除く 4xx) は同じ code が連続 3 つの 15 分枠で発生したら件数と code だけ通知。Google Cloud からメール・スマホ両方への到着を故障注入で試す。
- **戻す練習。** 本番の架空の 2 人・同意・2 食・共有写真・外した品を時点指定と DB の毎日の写しから隔離先へ戻す。宛先は替えず鍵失効・権限・同意・連番・所属・対応・原本・削除・epoch・再送順を確認。毎週の DB 復元でも対応を検査。
- **本物の記録の前に** PlanetScale のバックアップと Google Cloud 東京への毎日の DB の写し (各 30 日保持) を自動で 1 回通し、復元を試す。PM が [7 項目](../../tech/server.md#仮のプライバシーポリシーに足すこと) と仕様書の書き足し、消去期限と復元時の限界を明記。`legal_documents, consent_bundles` とアプリを同時改版。旧文での作成を止め、新しい同意を確認。**作り手の本番アカウント作成直後**に毎日の DB の写しを手で 1 回流し、本人対応と同意が戻せることを確かめてから使い始める。

**月額の見積もり (米ドル、税別)。** [Workers](https://developers.cloudflare.com/workers/platform/pricing/) と [PlanetScale PS-5](https://planetscale.com/docs/postgres/pricing) は各環境で各 $5 から。合計 $20 に Google Cloud の仕事などの実費。東京の契約画面の確定額、実行料、監視、リクエスト、通信、バックアップ超過分は未確認。[バックアップ](https://planetscale.com/docs/postgres/backups)は 30 日の設定と追加料金を契約時に確認する。

**[R2 Standard の保管料](https://developers.cloudflare.com/r2/pricing/)**。1 日 3 枚 × 2.5 MB (仮) × 365 日 = 1 人 2.7375 GB を 1 か月保管。1 人だけなら無料枠内。月 $0.015/GB、2027-01-01 以降の新規・再契約、既存は 03-15 から $0.0185。無料枠・丸め前は 1 人あたり月約 4.1 → 5.1 セント。1,000 人は 2,737.5 GB から全体の無料 10 GB を引き切り上げて 2,728 GB、月 $40.92 → 約 $50.47。基本分込み約 $61 → $70 に上記の実費。削除操作は無料。

## 作る順とテスト

番号内も矢印ごとに分け、試験を付けて順に main に入れる。待つ番号が済めば並行可。途中の入口は開発用だけ。毎回 `task check` と担当の型・テスト、通信の変更では配布済みの契約と Swift 生成を確かめる。

- **1** (先行可)　`packages/domain/cases` と Swift の共有試験。朝 5 時、時差・夏時間、時差なし、3 時間と距離の両端 ±1、精度、途中の下書き、時計差の勝敗。
- **2** (先行可)　`packages/api` の型・例、エラー、生成器。未知の内容を前後に挟む。
- **3** (先行可)　GRDB v2 → 原本保護と下書き復旧。配った全版から移行し、圏外で状態とバイトを比較。容量不足と途中終了。
- **4** (先行可)　開発環境 → 自動配備。アプリ接続前に [本物の環境の確認](../../tech/server.md#本物の環境で確かめること) を通す。写真の実物は 8 で試す。
- **5** (先行可)　固定画像と枠 → カメラ入力 → 開閉と向き。実機で画角、姿勢、撮影時間を測る。
- **6a** (先行可)　測位と `region(location) → Region?` の固定応答。**6b** (着手可。同梱は決定済み)　境界辞書と実判定。町境・島・水面・国外・概略位置を圏外で試す。
- **7** (1,2,3 の後)　送り待ちを含む保存 → 位置と店 → 外す → カメラロール。原本前後、確定前後、許可中に終了。
- **8** (2,4 の後)　Postgres の確定順と取得 → 写真の予約・照合 → 操作の確定。`task test:server:postgres`、他人・二重 PUT・不一致・切断・最大長・取消後の取得拒否。
- **9** (8 の後)　定時消去。公開 API からの削除・上書き拒否、参照、期限、再開を検査。
- **10** (7,8 の後)　受信と復元検出 → 転送と確定 → 再送と再認証。原本の退避と、再取得できる原本を iCloud バックアップから外す設定も作る。試作の固定乱数 128 種 × 60 手を新しい削除で流し直し、2 台とサーバーの内容を比較。
- **11** (5,6a,7 の後)　飛ぶ層の試験 → 帯とカメラ → プレビューと保存 → 場所の変更。同じ id で比較。
- **12** (6b,10,11 の後)　実辞書に替えてシートと拡大 → 外す → ログアウトと復帰。前の食事、削除だけ未送信、2 台での競合を通す。
- **13** (2,4 の後)　使い方の受付と期限 → 収集とログ検査 → 同意の改版。記録を止めないことを確認。
- **14** (9,10,13 の後)　本番配備と監視 → 2 通りの復元・再送。作り手の承認と操作で実行。
- **15** (12,14 の後)　先行版と上書き版を両実機で確認。`spec.md` の受け入れ全項目を通して毎日使う版へ。

**作り手の手が要る時。** 今は無料資料の取得と計測だけ。配布判断は報告後。[Cloudflare の先行登録](https://developers.cloudflare.com/fundamentals/account/create-account/)・Apple Developer Program・復旧コードは範囲タブで確認。[お願い](../../tech/server.md#作り手へのお願い) の 2・3 は工程 4 の前、4〜7 は 14 の前、8 は別アカウント試験前。支払い・本番承認は都度。実機工程までに同意・復元・通知の日付・版・所要時間・成否を記録 (未実施)。

### 失敗と境目

開発版の `-route /developer` の「撮影と保存」「同期」で次の 1 回だけ失敗させる。端末の差し替えと開発の `X-HONOME-Fault` を分け、本番から除く。

- 仕様書の失敗表全件、撮影中断・位置遅着・拒否・空き不足・写真追加失敗。原本と保存・削除・場所変更の DB 書き込み前後で例外と強制終了。
- 400/403/404/409/413/422/429/500、壊れた本文、返事消失、認証切替、番号飛び、未知の変更、削除中の遅い PUT、複数回の復元。合格は再接続後の品・写真の全バイト・所属・決定・店・削除記録の一致、重複 0、未送信 0。確定返事直後の復元、R2 にだけ原本あり、削除記録の先着・後着、purged の再送、元アカウント消失も試す。
- 送信列が読めない DB 破損・圏外で新規保存し再起動。接続後、保存済みの記載だけの旧原本が下書きに戻り、新規分・既着分・外した品が混ざらない。原本改名直後の終了も試す。測位期限の内外、写真追加直後の終了は残り時間と帯の有無を検査。
- 同じ下書きの後発が別の食事で店を選んでも先着の 3 品の店は不変。同じ食事なら元の親で競合。復元は削除記録→旧番号順 (保存の後に店を変えた例)、照合前後の品数、無効な削除記録の再送と別の正当な削除、予約の引き継ぎを試す。
- R2 の欠落・同長破損で別端末から再送し全バイト一致。健全な原本なしなら品は維持。確定前の端末原本を解放せず、通信断・虚偽の申告で消さず、共有中や 29 日未満は期限消去せず、中断後も 30 日内に不在を確認。
- `INTERNAL` の `LaunchRoute` に `/strip, /camera, /preview, /place, /meal, /settings/sign-out` を追加。`mock.groups` 全 106 件を `recordScenes.ts` と同じ path・固定値で描画。実通信・タイマー・書き込みなし。描画後 `PatternShown.txt` を出し `task stage:shoot-ios -- 2` で比較。許可は見本と実機で試す。
- 16 Pro と Duo、低電力の有無、初回許可の待ちを分け、100 回で中央値・p95・最大を記す。撮影を選ぶ→押せる、シャッター→静止プレビュー、→保護、保存→確定、→帯の着地、撮り直しの × → 撮れるまでの p95 目標は順に 1 秒、250 ms、1.5 秒、200 ms、750 ms、500 ms。未実測。遅ければセッション構成を再利用し、プレビュー中は止める。発熱、電池、容量、撮影失敗数も記録。一皿、定食の盆、2 人分の卓で標準カメラの 1 倍と枠の四辺を同じ位置から見比べる。読み上げ、文字の小さい 3 段から 1.35 倍、開閉時の入力と写真も確認する。
- 作り手の 10 分の前に [段 1 の持ち越し](../../tech/ios-account.md#実機で確かめていないこと) を別枠で通す。iCloud からの復帰と実際の入れ直しは見本の状態と区別する。

## 作り手に決めてほしいこと

技術は OK。サーバーを戻したあとは、外した品の記録を先に送ってから、足りない記録を iPhone から自動で送り直す。使わなくなった写真は 30 日以内に消す (どちらも作り手の判断、2026-12-25。[答え](stage.json))。

## 前の決めごととのずれ

- 食事のまとまりのうち、**見て保存した所属と場所の決定は元のデータ**。作り直すのは候補と表示だけ。段 1 のログイン時の判定より撮影途中の写真の保護を優先する。
- 見本の全面 cover、穴の固定値、名前による店の一致、最新食事だけの検索、削除待ちを含まないログアウト数は本番で上記のとおりに替える。
- 本体の 2 押し目での保存は見送る。カメラロールの「まだ」は OS への依頼前に限る。場所変更や削除待ちだけでも「この iPhone にだけ」と言う問題、結果不明時に「写真も消え」と言い切る問題は PM に渡し、文はここでは変えない。
