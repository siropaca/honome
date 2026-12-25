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
- `撮影`　`at, offset_min?, zone?, clock_source`。±840 分、IANA 名、`capture / exif / file`。時差は押した瞬間の端末の設定から取る。出先で設定が違えばずれる。EXIF に現地の時刻だけあれば `wall_time?` に保持し、UTC の代用はファイル日時と明記。
- `位置`　`lat, lon, accuracy_m?, measured_at?, source, reduced`。緯度 ±90、経度 ±180、精度は非負。`device / photo`。端末からの値は測定時刻必須。位置全体がない時は全列 NULL。0 で穴埋めしない。
- `地域`　`dataset_year, area_code, level, original_name, label, dictionary_version`。コードは先頭の 0 を保つ文字列。町、町のまとまり、市区町村を区別。表示名は当時の辞書の控え。照合のキーは年・段階・コード。

### 両方に置く表

括弧内は主キー。操作 ID `op` は発生ごと、`save_id` は保存ボタン 1 回を結ぶ ID (保存操作の `op` と同じ)。シャッターで品と写真に採番し、撮り直しで両方を替える。食事の新規 ID は新しい食事を表示する間固定する。送信や復元で採番し直さない。

- `items(item_id)`　`save_id` 一意、撮影、`saved_at, method=camera, platform=ios, app_version, build, install_id`。撮影時の版と保存時刻を分ける。
- `photos(photo_id)`　撮影、`sha256` (小文字 64 桁)、`byte_count, media_type, pixel_w, pixel_h, orientation` (EXIF 1〜8)。寸法は向きの適用前。原本を DB に入れない。
- `item_photos(item_id, photo_id)`　両表を参照、`ordinal, save_id`、品内の順を一意にする。段 2 の保存では 1 対 1、表は多対多。写真 0 枚は対応 0 行、範囲や食事だけとの対応は後で別に足す。
- `meals(meal_id)`　ID のみ。最初の品やその保存を必須の親にしない。順不同で所属か決定を受けた時に用意する。
- `memberships(item_id, op)`　`meal_id, save_id, action=new/add, basis=automatic/switchNew/switchJoin/otherPlace, rule, day_key?, shown_decision_id?, choice=selected/automatic/kept, decided_at`。品と食事を参照。段 2 では品に 1 行。移動は段 6 に操作を足す。
- `item_locations(item_id, op)`　`save_id, state=pending/fixed/denied/unavailable, 位置?, 地域?, resolved_at?`。`fixed` は位置必須、地域不明可。検索中は位置既知でも `pending`。保存と後着 1 回を別行にする。
- `shops(shop_id)`　`name, created_at, created_op, save_id?, 位置?`。打った名前とその時の位置を不変にする。既存店の再選択で元の値を替えない。実際の店への対応は段 10 に別表。
- `place_decisions(decision_id)`　`meal_id, save_id?, kind=shop/home/region/none, shop_id?, 地域?, origin=user/auto, surface=camera/preview/sheet/location, selected_at, previous_id?, depth, seq?`。`decision_id` は場所操作の `op`。店なら店 ID だけ、地域なら地域だけ必須。家、場所なしに付加値なし。食事と店を参照。
- `removed_items(item_id)`　`op, removed_at, accepted_at?, photo_id?`。対象が届く前にも作れる。品への外部キーは張らない。最初の印を採り、最後の対応が外れた写真 ID も保持。
- `roll_results(photo_id, install_id, op)`　`save_id, state=written/denied/failed, local_id?, cloud_id?, finished_at`。行なしは未確定。済みのときに得た `PHAsset.localIdentifier` を持つ。`cloud_id` は予約列で取得しない。
- `usage_events(event_id)`　`name, occurred_at, detail?, answer?, build`。端末は送り待ちだけ、サーバーには `received_at` も持つ。記録とは結ばない。

後着する `previous_id`、見ていた決定、場所の `save_id` に削除連鎖を付けない。保存・変更は追記、消去・同期状態は別。索引は持ち主の次に `memberships(meal_id,item_id)`、`items(at DESC,item_id)`、`item_photos(photo_id,item_id)`、`place_decisions(meal_id,origin,depth,seq)`、`place_decisions(shop_id)`。

### 端末だけの表と移し替え

- `drafts(item_id)`　`photo_id, revision, metadata, status`。復帰用。撮影の値、写真の属性、手で選んだ場所と出どころ、見ていた食事、切り替え、保護状態。アカウント当たり編集中 1 枚。壊れたものは別に保留。
- `local_photos(photo_id)`　`path, hash_checked_at?, copied_at?, needs_upload, last_use, state`。保護中、取得待ち、手元にあり、破損、片付け待ちを区別。下書きから同じ原本を指す。
- `roll_jobs(photo_id,install_id)`　`intent=download/save, state=pending/written/denied/failed, submitted, uncertain, local_id?, finished_at?`。下書きでも持つ。他端末での成功はこの表を更新しない。
- `outbox(op)`　`kind, save_id?, meal_id?, body, enqueued_at, attempts, next_at, build, last_code?, accepted_seq?`。送る UTF-8 の原文を BLOB で固定。`outbox_items(op,item_id)` は未送信の対象集合。外す操作は品の行に依存しない。
- `sync_state` (持ち主ごと)　`epoch?, cursor, anchor?, mode, decoder_version, initial_done`。`mode=normal/replay`。最初は番号 0、印なし。
- `inbox(seq)`　`op, kind, raw?, reason?, applied`。操作 ID も一意。未読の内容を失わないため原文を保持。消去後は ID と番号だけ。
- `transfers(photo_id)` は方向、作業 ID、セッション世代、開始時刻。`superseded(op)` は同じ品の後発の保存本文と採用先 ID。送信対象外、品を外したら消す。

`v1.sql` とその検査値は固定。`HONOMEStore/Migrations/v2.sql` を追加し、`SQLiteAccountDatabase.migrations` と `migrations.lock.json` に追記。既存 5 表のデータを変えず、空の記録表と索引を `DatabaseMigrator` の 1 回のトランザクションで追加する。ログインの有無にかかわらず起動時に行い、初回の本人の同期で `sync_state` を作る。古いアプリは新しい DB を開かない。

容量不足、ファイル保護、SQL 失敗は旧 DB 一式と鍵を保ち再起動か修正版を待つ。段 1 の `migrationFailed → unreadable → quarantine` に一律に流さず、破損だけ隔離し後述の救出へ。ログアウトしない。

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

画面は `revision, meal_id, action, basis, rule, count, place, shown_decision_id, choice` の組を描き、同じ組を保存ボタンへ渡す。画面の更新と押下を直列化し、直前の受信で対象が空なら再表示してから押せるようにする。自動候補、本人が押した切り替え、場所の選択を分ける。位置の到着で候補が替われば食事と自動の場所を同時に描く。**保存時に候補を再計算しない。**

- 自動は足せれば食事の場所を引き継ぎ、空なら地域で補う。店・家が未定なら手で選んだ地域も含め、場所は保存時に全品に適用。店・家があり手で別の場所を選べば新規。店は ID で判定、家同士は同じ。
- 新規は場所を選ぶ前にも切り替え可。場所を選び直しても維持し、初期値は表示中の場所。足す方へ戻したら決定済みの店・家を復元、未定なら選んだ場所に全品を変更。シートからの変更は即時確定し、分けない。
- 撮り直しには本人の場所と明示した新規だけ引き継ぎ、店の位置は撮り直した品のもの。カメラの × で破棄。

### どの場所を使うか

- 手で選んだ店、家、地域、場所なしは同じ強さ。自動と同値の再選択も `user`。選ばず保存したら `kept` と当時の決定 ID を持ち、新たな選択にしない。新規へ切り替えて店を引き継いだら新しい食事での決定にして `switchNew` で区別。
- 手の決定は見ていた同じ食事の `previous_id` と親の `depth+1` (初回 1、自動 0)。深い方、同じなら小さい `seq` が勝つ。未採番は確定分の後。未送信同士は手元の確定順、同封の控えだけなら決定 ID 昇順で仮表示し本体到着時に再計算。親の食事と深さは後着時も検査し、不整合は関連だけ保留。
- 同じ親から A と B が選び、時計が 6 時間進む A が遅く届いても B を奪わない。A が先着すれば A。互いに見ていない選択の実際の新旧は分からない。受信後の選び直しは必ず勝つ。復元後も端末時計で順を補わない。
- 手の決定がない場合だけ最初に確定した自動の地域を使う。なければ現存品の測定中は調べている表示、終了後は場所なし。品を外す前に確定した食事の場所は自動でも保つ。
- 店名は Unicode の前後の空白だけを外して原形で保存。内部の空白、全半角、大小、かなを変えない。空、NUL、改行を許さない。入力は確定済みの UTF-16 で最大 256 単位、変換中を切らず、超過入力は受けずに直前の確定値を保つ。TS と Swift で同じ空白集合 (`String.trim`) とコード単位の比較を試す。
- 以前の店は、**現存する品の食事で今その店を指すもの**だけ。現在の撮影位置 (シートでは食事の最新の既知位置) があれば、店の登録位置、なければその店で最後に位置が分かった品を使い、`max(250, min(1000, 精度の和))` m 以内を近い順。同距離は最近順、次は ID。精度不明は基準の 250 m。位置なし・測定中・おおよその位置だけなら全店を最近順。過去の手選択の履歴そのものを候補にしない。
- 上の集合を部分一致で絞り、完全一致がなければ追加行を出す。候補を選べば既存の ID。完了は表示中に完全一致があれば先頭の一致、なければ新規。離れた同名店は新規 ID。シートから追加する時は食事の位置を使い、今いる別の場所を測らない。選ばずに閉じた文字は持たない。

## 位置と地域名

### 許可と計測

`NSCameraUsageDescription, NSLocationWhenInUseUsageDescription, NSPhotoLibraryAddUsageDescription` を生成。カメラは「写真を撮る」で映像だけ、位置の[使用中の許可](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestwheninuseauthorization%28%29)は未決定なら最初のプレビューで聞く。1 度の許可が戻っても同じ。問いを重ねない。

- 許可済みなら撮れるカメラを開く時と**シャッターごと**に `CLLocationManager` を [kCLLocationAccuracyNearestTenMeters](https://developer.apple.com/documentation/corelocation/cllocationmanager/desiredaccuracy)、距離フィルタなしにする。開いた直後は 25 m 以内か 6 秒で 100 m 相当・移動 25 m ごとに下げる。前面復帰で測り直す。[概略位置](https://developer.apple.com/documentation/corelocation/cllocationmanager/accuracyauthorization)なら reduced のまま。帯や裏では新規に測らない。
- 全品で撮影前 10 秒以内の有効値 (精度非負) を使える。前面で連続した直近 2 点の差が 25 m 以内、移動の兆候なしなら 60 秒前まで仮採用。古い値しかなければ撮影後も測る。精度 25 m 以内の新鮮な値で終了、なければ前面で計 15 秒。撮影前後 10 秒の値、次に他の候補の順で、各群は高精度、同精度なら撮影に近いものを採る。
- 初回の説明、許可待ち、設定往復、裏の時間は 15 秒に含めない。ただし別の場所を付けないよう `measured_at` は撮影後 2 分まで。移動が分かる場合 (撮影時の位置と精度円が重ならず 75 m 超) は後の値を捨てる。拒否は `denied`。同じプレビューで設定から期限内に許可して戻れば再開する。時刻の飛びや期限切れで有効値なしは `unavailable`。初回の移動は誤りうる。許可をゆっくり読む例と店を出る例で調整する。
- 保存を待たせず測位か地域検索中は `pending`。時刻と計測残量を品別に持ち、前面で測位を共有、終了・再起動でも期限を守る。後着は `locate`、手で選んでいない空の食事には `place` も送る。前の食事でも所属は動かさない。移動履歴は保存しない。

### 全国の町名を初回の圏外から使う

**令和 2 年国勢調査の町丁・字等境界を加工して同梱**する。地名のために座標を外に送らない。初回に落とす案では、入れた直後の圏外で町名を出せない。最寄りの代表点は隣町を指しうる。

1. [境界データ](https://www.e-stat.go.jp/help/view-on/map/boundary_data)の世界測地系・緯度経度を使う。[定義書](https://www.e-stat.go.jp/help/data-definition-information/downloaddata/A002005212020.pdf)の `KEY_CODE, PREF, CITY, S_NAME, KIGO_E, HCODE` 等を文字で保持。`8101` の陸域候補だけ、`8154` の水面調査区を除く。飛び地は別の図形として同じコードにひも付ける。重複フラグをそのまま別の町にしない。座標系、文字コード、欠落、島・穴を取り込み時に検証する。海岸の形があいまいな所は決めない。
2. [統計センターの公表値](https://www.nstac.go.jp/files/20230630_jSTAT_MAP.pdf#page=3)は約 22 万区分。仮に 50〜100 頂点ずつ、緯度経度各 4 バイトで座標だけ約 88〜176 MB。加工後の予算は平均 30〜60 頂点 × 22 万 × 差分 4〜6 バイトで約 26〜79 MB、辞書・索引を 1 区分 100 バイトと見て約 22 MB、合計約 48〜101 MB。いずれも仮定からの概算。合計・圧縮率・追加条件は未確認。**了解後に無料で取得できる分だけ計測**。同梱は増分の報告後。
3. 作成時に共有する辺を 1 回だけ簡略化。交点と端を固定し、元の線から最大 3 m、緯度経度を 10⁻⁶ 度単位に丸め、誤差の合計を 4 m 以内に検査。自己交差、穴の消失、隣とのずれ、小島・細い町の消失があれば元の辺に戻す。整数の差分を可変長で書き、外接矩形と 0.01 度格子で候補を引く。地域ごとのブロックを必要な時だけ開く。アプリ内ファイルは読み取り専用。追加依存なしで生成と検査を分ける。
4. 内外判定は複数の輪と穴を含める。半径 `max(10, 水平精度) + 4` m の円を含む町が一意ならその名前。丁目だけが違い同じ市区町村・同じ町の連続した範囲に円が収まれば町までまとめる。末尾の丁目番号だけを外し元名も保つ。別の町をまたぐ時、精度 100 m 超、正確な位置情報オフは、市区町村までで円が収まる時だけ出す。精度不明、海・国外・複数自治体・空白・境界の矛盾は名称なし。[実際の境界・名称とは異なる場合](https://www.e-stat.go.jp/sites/default/files/pdf/gis/notes/00200521.pdf)があり、測位誤差も確定の範囲ではない。
5. 年、加工版、出典 URL、原本と成果の SHA-256 を固定。配布版で照合し、失敗時は名前を出さず位置は持つ。更新は公開年の追加時に差分を検査し、アプリ更新で一式を入れ替える。保存済みの地域と手の選択は書き換えない。代表県で元形状と加工版の判定を比較し、誤判定 0、端末の検索 p95 50 ms 以内、同梱 110 MB 以内を目標とする。超えたら索引と圧縮を見直し、精度を落とす変更は PM に戻す。

[GIS 利用規約 6 条](https://www.e-stat.go.jp/gis-terms)が準用する [e-Stat 利用規約](https://www.e-stat.go.jp/terms-of-use)は商用利用、加工、複製、公衆送信を認め、出典と加工の明示を求める。一般条件に記録の保持期限は見当たらない。設定から開く既存の規約の末尾とデータの説明に「総務省統計局『令和 2 年国勢調査 町丁・字等境界データ』（政府統計の総合窓口 e-Stat）を HONOME が加工して作成」と出典 URL を付ける。背景地図は使わない。個別ファイルの権利表示・追加条件は未確認。取得後に全件確認し、使える根拠のない部分は配布しない。

## カメラと写真

### 撮影の経路

iOS 27.0 以上。Xcode 27.3 (27C47) の iPhoneOS 27.3 SDK で `AVCaptureDevice.h`、`AVCaptureSession.h`、`AVCapturePhotoOutput.h`、AVKit の `AVCaptureDeviceDirectionCoordinator.h`、`AVCaptureEventInteraction.h`、UIKit の `UIView.h` と `UIViewReservedRegion.h` を照合した。[Apple のカメラの例](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)に沿って SwiftUI の画面とセッションの管理を分ける。

1. 権限と空きを並行で確認。専用の直列実行環境で `AVCaptureSession` を構成・開始・停止。映像 1 入力に `AVCapturePhotoOutput` と `AVCaptureVideoDataOutput`。録音入力なし。フラッシュは開くたび off、音は OS に任せる。
2. **近接時もピントを優先**。背面 `builtInTripleCamera → builtInDualWideCamera → builtInWideAngleCamera` の順。仮想機は構成が超広角→広角なら [切替倍率](https://developer.apple.com/documentation/avfoundation/avcapturedevice/virtualdeviceswitchovervideozoomfactors) の先頭を 1 倍の基準にし、取得不能・範囲外なら物理広角の 1。`.photo` の全画角、映像の安定化による切り抜きなし。連続 AF・自動露出、構成切替は自動を許し、接写時は対応機の超広角への切替を妨げない。物理広角固定だと最短距離より寄れない。ピンチは基準 × 1〜6 (機器の上限まで)、読み上げは 1 倍刻み。
3. `activeFormat.supportedMaxPhotoDimensions` の 4:3、4032×3024 以下の最大を開始前の出力と毎回の [撮影設定](https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/maxphotodimensions) に指定。保存は実寸。該当なしなら機種別に再検討。5712×4284 は遅延処理が要り、直後に原本を守れないので外す。
4. HEVC 対応時は HEIC、ほかは JPEG。暗所の細部を優先し、開始前の [maxPhotoQualityPrioritization](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/maxphotoqualityprioritization) と要求を `.quality`、対応時はゼロシャッターラグ有効。押した時刻と最終フレームを固定し、`uniqueID` で結んだ `fileDataRepresentation()` を再圧縮・回転・位置付加なしで保存。同じ枠で表示。完了で停止、撮り直しで再開。中断中は暗くして押下不可、失敗・解除で再開、メディアサービス再起動で再構成。

16 Pro・Duo で物理と仮想、`.balanced` と `.quality` を比較。各レンズの `minimumFocusDistance` (mm、−1 は不明) を読み、小鉢、グラス、握り 1 貫に明暗各 10 回、遠くから限界前後まで寄る。薬味や縁の合焦数、ノイズ、切替時の構図の跳び、実画素、遅延と保護時間を記録。標準 1 倍と四辺が合い通常距離で劣らず近接の成功が多い方、同等なら物理。暗所で改善がなく、または末尾の保護目標を超えれば balanced。両方未達は PM と実写を確認。

**外の暗い所**は同じ映像の延長。最新の未回転フレームだけを `CIContext` と `MTKView` で描く。内側は向きを適用し等比、外側は縁をクランプし縮小してぼかし、`rgba(14,12,10,0.86)` の暗幕を掛ける。プレビューも同じ。開いた Duo の枠外は暗い地だけ。超広角との同時撮影は近い器で視差が出る。全面 cover は 1 倍の範囲を失う。

**本体のボタンは撮影のみ。** 撮れる時だけ `onCameraCaptureEvent`、`.ended` で 1 枚。2 押し目の保存は [撮影用途の制限](https://developer.apple.com/documentation/avkit/avcaptureeventinteraction) と、待つためだけの電池・発熱・使用中表示から外す。停止後は [音量変更やカメラ起動](https://developer.apple.com/videos/play/wwdc2025/253/?time=337) になりうる。両音量とカメラコントロールで試し、戻っても保護済み写真と選択が同じで保存はされないことを確認。

### 端末ごとのカメラと向き

`fullScreenCover` をタブの上に出す。写真の面は `ignoresSafeArea`、ボタンは別の座標層。キーボードやエラーで写真枠を縮めない。`captureLayout.ts` と同じ 1 つの計算で撮影、プレビュー、飛び始めを決める。以下は pt。上の行 52、左右 16、場所 44、保存 52、シャッター径 72。保存とシャッターは同じ列を使う。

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

1. `Application Support` に環境・本人別、撮影と受信別に品・写真 ID で保存。DB と原本は `completeUntilFirstUserAuthentication`。まず撮影情報 (ID、時刻、時差、その時点の位置、写真属性) を付随ファイルに、次に原本を書く。同一ボリュームで一時名→長さ・SHA-256・写真のデコード確認→`F_FULLFSYNC` (非対応だけ `fsync`、実機で記録)→閉じて最終名へ原子的に移す。縮小版は対象外。
2. DB は `foreign_keys=ON, synchronous=FULL, fullfsync=ON` を接続ごとに確認。[SQLite](https://www.sqlite.org/pragma.html#pragma_fullfsync) と [電源断の限界](https://developer.apple.com/documentation/xcode/reducing-disk-writes) に注意。両ファイルと `drafts` の確定で保護済み。失敗時はメモリに保ち再試行は下書きまで。場所・切り替え・後着は `drafts` だけに版を上げて書く。
3. 保存は原本を再照合し、版を条件に品・写真・対応・所属・場所と店・位置・`roll_jobs`・送信列と対象・下書き削除を一括確定。再押下は同じ結果。次に付随ファイルへ保存済み印を追記 (原子的置換)、中断時は起動時に DB から補う。撮り直しは `drafts.status=discarded` を確定して両ファイルを消し、最後に行を消す。
4. 通常は通信前に本人の下書きを再開し、保存・削除・破棄済みは除く。**DB 破損・消失時だけ**旧一式を隔離して送信を止める。本人で全件再受信し、読める削除・未送信・下書き、撮影ファイルと ID を照合。削除優先、既着は補修だけ。完全な未送信は元 ID で再開。削除を先に処理。保存済み印だけなら下書きにせず隔離。未照合で印のない健全な撮影原本だけ新しい順に 1 枚ずつ下書きへ。時刻・時差は付随情報→存在する EXIF→更新日時と時差不明。GPS は期待しない。受信分・一時名は復帰させない。DB と印を同時に失えば選択や保存判定は戻せない。

### 空きと端末の保管量

[重要な書き込みに使える容量](https://developer.apple.com/documentation/foundation/urlresourcevalues/volumeavailablecapacityforimportantusage)を開く時、押す直前、再試行、前面復帰で読む。初期の 1 枚の見積もりは `max(24 MiB, 直近 20 枚の最大長)`。これの 2 倍と DB 等の 32 MiB、合計初期 80 MiB 未満で `camera-full`。縮小版を先に片付けて再判定。不明なら通常の空き容量でも試し、不明を 0 と扱わず実書き込みの失敗を受ける。`PrivacyInfo.xcprivacy` の [DiskSpace 理由 E174.1](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) を宣言し、容量・派生値を送らない。

表示用は長辺 256 と 1024 px、拡大は原本から画面解像度へ必要な分だけデコード。`Caches` に合計 256 MiB、超過時は最近使っていない順に 192 MiB まで。メモリ 48 MiB、警告で解放。キャッシュは再生成できる。**原本は下書き、送信中、再送対象、別会社で未照合、写真追加処理中、保留中なら退避対象外**。本人が外した写真の消去は後述。ほかは最近の 1 GiB を目安に残し、空き 512 MiB 未満なら古い順に解放。最新の食事分は最後にする。欠けた時は見える写真を先に再取得し、破損したバイトで表示しない。

### カメラロール

[追加だけの許可](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app)を着地後かダウンロード時に聞く。写真・端末ごとに直列化し、先にダウンロードした処理に合流。成功済み・他端末受信分は自動追加しない。撮り直しても追加分は消さない。

1. `pending` で未依頼なら起動時に続ける。拒否は `denied`、ダウンロードだけ設定へ案内。依頼直前に `submitted=true` を確定。`PHPhotoLibrary.performChanges` 内で `PHAssetCreationRequest` に原本をコピー、`creationDate`、既知の `location`、27.3 以上の `timeZone` を設定。[仮の識別子](https://developer.apple.com/documentation/photos/phassetchangerequest/placeholderforcreatedasset) を得たら同じ変更ブロック内で `roll_jobs.local_id` に短く書き、DB ロック中に Photos を待たない。
2. 成功の返事だけ `written`。明示的失敗は `failed`、ダウンロードなら再試行、自動なら帯で知らせる。下書き分は保存時、以後は結果と同時に `roll` を積む。成功した端末だけ「カメラロールにあります」。その後の削除は不明。
3. 依頼済みで返事未記録のまま終了したら `failed` の理由を不明として区別。追加だけでは照会できず、仮 ID の有無で断定せず重複防止のため自動再追加しない。仮 ID は手元にだけ置き、段 8 の照合の手がかりにする。依頼直前の終了では追加漏れになりうる。

## 同期とサーバー

原本の先行保護、同じ ID の再送、持ち主別の確定順、原文、削除の印は試作から採る。場所は `place` に独立させ、巻き戻す `undo` は廃止。監査ログと DB のレプリカは作らない。

### サーバーにだけ置く表

- `restore_state(singleton)` は `epoch uuid` 1 行。初期化・復元・切り戻しごとに新しい UUID v4。大小を比べない。
- `restore_candidates(subject)` は元の `account_id` (一意、復旧担当だけが投入、次の復元で空にする)。`app` はこの表に SELECT・DELETE のみ。
- `sync_heads(account_id)` は `high bigint default 0`。初回作成。番号・食事・写真の変更は本人の行で直列化。
- `record_changes(account_id,seq)` に `op, kind, save_id?, item_id?, meal_id?, photo_id?, body?, digest?, committed_at`。`(account_id,op)` 一意。本文は bytea。
- `photo_objects(account_id,photo_id)` に `item_id, save_id, object_key, sha256?, byte_count?, state, expires_at?, verified_at?, copied_at?, copy_generation?, retired_at?, erased_at?`。`reserved/live/repair/retired/erasing/erased`。キー一意。状態と期限に索引。

上の候補以外で `app` は段 2 のサーバー全表に SELECT、復元表以外に INSERT。UPDATE は `sync_heads.high`、`record_changes(kind,body,digest)`、`photo_objects(state,expires_at,verified_at,retired_at)`、`place_decisions.seq` のみ。DELETE は共有表のうち削除印・使い方以外だけ。写真担当の定時処理は参照と写真状態・照合結果・消去時刻の更新、期限処理は使い方の削除、`backup_reader` は参照。復元表の更新は復旧担当だけ。実ロールで許可・拒否を試験。

### 通信の契約

[共通のヘッダと認証](../../tech/server.md#共通のヘッダと答え)、`/v1/`、原則 POST。本人・最低ビルド・`owner` と `epoch` (初回 head のみ省略) を検査。成功 JSON は `200, owner, epoch, high` と以下。`packages/api` の routes、errors、Schema、例、Swift 生成を同時更新。

- `records/head`　`cursor, anchor` → 末尾。
- `records/changes`　`after, anchor, through` → `entries[], more`。開始時の high まで昇順、応答 512 KiB 以内で改ページ。
- `records/commit`　`operations[]` (1〜2 件) → 操作ごとの `entry`。例外は下表。
- `photos/prepare`　`itemId, saveId, photoId, sha256, byteCount, mediaType, missingLocal` → `ready/upload/repairing`。
- `PUT photos/content` は写真 ID・保存 ID と原本、`POST photos/read` は写真 ID → 原本。PUT は `X-HONOME-Owner/Epoch/Photo-Id/Save-Id` (各名に接頭辞)、原本応答も同じヘッダ。転送先変更禁止。
- `photos/status`　本人の写真 ID 最大 64 件 → `waiting/copied/needsUpload/repairing/removed` とハッシュ。DB 参照だけ。
- `usage/events`　最大 50 件 → `accepted, rejected` の ID 配列。

| HTTP                  | 意味                                                                                |
| --------------------- | ----------------------------------------------------------------------------------- |
| 200                   | 確定・削除印・`purged`・`alreadySaved`、未確定の `needPhoto` (写真 ID)・`emptyMeal` |
| 201 / 412             | PUT 成功 / 既存。いずれも commit で確かめる                                         |
| 409                   | `sync_reset` (新 epoch)、`request_mismatch`、`retired`、`busy` (予約・消去中)       |
| 400 / 404 / 413 / 422 | 形式 / 対応なし・他人 / 上限超 / 内容不一致                                         |
| 401 / 403 / 429 / 503 | 認証 / 権限 / 制限 / 停止・再試行                                                   |

`RateLimiter` に本人別の毎分枠を追加。head・changes・status 合計 240、commit・prepare 240、写真転送 120、使い方 10。429 は `Retry-After` を返す。

`entry={seq,op,kind,body,digest}`。本文は持ち主、`op, kind, changedAt, saveId?` と下記の値 (列名を lowerCamelCase) の JSON 文字列。UTF-8 で最大 64 KiB、`digest` はその SHA-256。型・重複キー・範囲・本人・対応を検査。再送は原文のまま。消去後は `purged`、本文と digest は null。

- `save`　`item, photo, link, membership, location, pairedPlaceId?`。各表のキーと属性。見ていた場所を引き継ぐ場合はその決定と店の控えを同封。初めて見た食事にも追加できる。
- `place`　`decision, shop?`。同じ ID の店なら同じ登録時の値を渡す。新規、選び直し、後着の決定は各 1 件。保存と同時なら共通の `saveId`、シートからは null。品が外れてもこの操作を取り消さない。
- `locate`　`itemId, saveId, location, pairedPlaceId?`。保存時の pending を終える。品の位置はこれだけで、食事を自動で補う時は別の `place` を対にする。
- `roll`　`photoId, saveId, installId, state, localId?, cloudId?, finishedAt`。記録済みの本人の写真だけ。
- `remove`　`itemId, removedAt, photoId?`。食事全体を対象にしない。元の保存 ID も写真本体も不要。

**確定。** `save/locate` と同時の `place` は別 ID、同じ書き込み・送信で両側とも一括確定。ページをまたげば両方そろって表示。シートの変更は単独。全品に効く変更は対象集合に全品を入れる。`locate, roll` は保存後。後続品は決定の控えから店と食事を先に作れ、再選択扱いにしない。

写真照合はロック外。停止して別 DB へ切り替えるので epoch は通常の SELECT ([FOR SHARE は UPDATE が必要](https://www.postgresql.org/docs/17/sql-select.html))。本人の head を FOR UPDATE し、認証・世代・予約・照合値を再確認。**削除印 → 同じ op が消去済みなら purged を確定として返す → 同じ op の本文比較** (同値は以前の結果、相違は request_mismatch) → 新規の順。業務表・操作と `high+1` を同時確定する。

**同じ下書きを別々に保存。** 同じ品・写真・ハッシュで別の保存なら、予約中は先着の確定か期限まで busy。確定後は `alreadySaved` と採用した保存を返す。受信でも同じ扱い。後発を `superseded` に退け、所属・関連待ちを採用側に統合。写真追加結果・未解決の位置は採用 ID に結び直す。後発の手選択だけは採用先の食事に新しい `place` として一度積む (元の親が違えば採用先の決定を親にする)。一括処理し再起動で増やさない。異なる原本なら不一致で保留。

**外す。** 両側で印、非表示、対応解除と送信待ちか確定番号を一緒に書く。保存より先でも受け、印はアカウント削除まで。遅い保存・測位・写真追加より印が勝つ。品への送信と未開始の写真追加は止め、転送中は中断を試みる。食事の `place` は単独で送り、店を入れた品を外してもほかの品には店が付く。現存品なしの `emptyMeal` は手元の未送信品を送り再試行。なければ全件受信後に片付ける。別端末だけにあった品が後着すれば同封の控えで再構成。どの品にも伝わらなかった選択は戻らない。

### 読み取り、再試行、未送信

1. 起動、本人の再ログイン、前面・通信復帰、端末の確定直後、シートを開いた時、前面で 60 秒ごとに同期する。重複はまとめ、処理中の要求は次の一巡へ。
2. `head` で復元を検査。空の端末は `strip-restoring`。番号順で through まで受けてから手元の新規分と統合。写真だけ新しい順に見えるものから取り、長さと SHA-256 一致後に移す。
3. `anchor` (最後に読んだ番号の操作 ID、本文消去後も不変) と連番を確認。ページごとに原文、適用、番号と印を一緒に書く。欠番・壊れた外枠は再取得。未知の種類や壊れた本文は個別に原文と理由を保留して進む。依存先到着時・解読版更新時に再適用し、削除を常に優先する。未知欄を失う全件上書きはしない。
4. 外す印を最優先し、場所、保存、後着、補修へ。一覧だけの障害なら通常時は送信可。`op,digest` が一致する返事で `outbox.accepted_seq` を設定し未送信から除外。cursor は進めず、一覧で原文を `inbox` に書くのと同時に送信行を消す。一覧が先でも同じ。削除印は品 ID 一致で解消、場所の操作は落とさない。`purged` は原文も破棄。
5. 通信失敗、5xx、想定外は 2、5、15、30、60 秒、以降 5 分間隔 (±20%)。400、403、404、409、413、422 は 1 分、5 分、以後 15 分。429 は `Retry-After` 以降。401 は `SessionManager.authorized(ticket:)` で 1 度更新、失効なら本人待ち。古い版は停止。sync_reset は復元手順、retired は削除を受信して解決。時計後退で最大間隔を超えたら補正。更新と再接続時もサーバー指定待ち以外は再試行。
6. 写真 2 枚まで並行、メタデータは直列。低電力でも前面は即時。保存・送信前に [実行延長](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time) を取り、`URLSession` の ephemeral とファイル PUT で裏でも確定まで続ける。期限で新規着手を止め、作業 ID を残して中断。全経路で延長を返し、次の前面で照合・再開。[background セッション](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)は転送先変更を断れず期限とログアウトの制御にも不向き。

**品数**は `outbox.accepted_seq` が null の操作の `outbox_items` と原本再送対象の和集合。場所だけなら全対象、削除待ちは全体にだけ数える。下書き、使い方、写し・受信待ちは対象外。帯・シートはその食事の現存品に限り、最初の未確定からオンライン 8 秒、圏外なら即時。再試行で時計を戻さない。ログアウトは全件を即時に数える。

## 写真の受け渡しと消去

**写真用 Worker が [R2 バインディング](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/) で直接受ける。** 失効待ちの取得 URL がなく、PUT の署名鍵・追加依存・MD5 が不要。[署名付き URL](https://developers.cloudflare.com/r2/api/s3/presigned-urls/) は転送を分離できるが、取得済みの URL が期限まで使えるので見送る。`server.md` の署名方式からの変更案。

既存 Miniflare 5.20261217.1 で一時バケットに架空の 2,500,000 バイト。内部呼び出しで `onlyIf` に Headers と `etagDoesNotMatch:"*"` を別々に試した。どちらも 8 並行中 1 件だけ成功、再 PUT は null、SHA-256 不一致は例外で未作成。手元の AWS CLI 同梱 SDK で署名した S3 互換側も 1 勝 7 件 412、条件欠落 403、内容違い 400。両方式で再取得の SHA-256 一致。[S3 の原子性](https://developers.cloudflare.com/r2/api/s3/conditional-operations/) と本番のバインディングは分け、開発の実物でも同じ検査を通すまで配らない。

1. 非公開 R2 Standard ([apac は希望](https://developers.cloudflare.com/r2/reference/data-location/)) と GCS 東京 Standard。環境別に `photos/<account_id>/<photo_id>`。キーは別内容に再利用しない。API は認証と予約確認後に [Service Binding](https://developers.cloudflare.com/workers/runtime-apis/bindings/service-bindings/) で公開口のない写真用へ渡す。呼べるのは固定の作成・照合・取得だけ。バインディングは削除もできるため任意キー・メソッドの中継禁止。アプリの鍵で削除・上書き不可。
2. commit が `needPhoto` なら prepare で本人・品・保存・写真・検証値の組を 24 時間予約。削除印・使用終了を先に検査。**行がなくても** R2 にあれば実体と長さ・SHA-256 を照合し一致なら ready。端末に原本なしなら prepare の `missingLocal=true` で repair にし `repairing` を返す。GCS にあれば定時処理で同じ検査後に条件付きで R2 へ戻し既着扱い。行なしは通知だけ。再発見分には期限を付けない。
3. upload は [上限](https://developers.cloudflare.com/workers/platform/limits/) 内の 100,000,000 バイトまで。予約と Content-Length・型を合わせ、既知長の本文を `put(key,body,{onlyIf:new Headers({"If-None-Match":"*"}),sha256})` に直送。PUT/読出しは DB 接続を解放して転送し、転送だけサーバー 120 秒・端末 150 秒に延長。認証・予約を前後で再確認。412・応答喪失も commit に戻る。R2 の長さ・検証済み `checksums.sha256` (なければ [DigestStream](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/) で再読) を照合し初めて live。破損は隔離・通知。読み出しは毎回本人・現存対応・live を確認しキャッシュ禁止。写真や本文、鍵、ID 入りの URL をログに出さない。
4. 前面復帰と前面中 15 分ごとに未照合分を status で確認。写す前に失えば needsUpload。端末が再予約・転送し元の save を再送。repair は確定済みでも commit で再照合して live に戻す。双方と端末に原本がなければ復旧不能として知らせ、勝手に対応を消さない。

### 写しと消去

本番は毎時 1 回の Cloud Run job で写し・補修・消去、毎日初回に一覧照合。開発は手動。同時実行は DB の専用接続で advisory lock を取り 1 本に限定、接続喪失で中止。100 件ずつ処理し、外部通信中はトランザクションを持たない。個々の実行期限列は置かない。

- live を R2 読取専用鍵で読み、GCS の[作成専用権限](https://docs.cloud.google.com/storage/docs/access-control/iam-roles) と [ifGenerationMatch=0](https://cloud.google.com/storage/docs/request-preconditions) で写す。別権限で同じ世代を再読、長さと SHA-256 一致、現存確認後に世代と完了時刻を確定。中断・既存時も同じ。写真に長期ロック・版管理なし、[ソフト削除](https://docs.cloud.google.com/storage/docs/soft-delete) は明示的に切る。
- 毎日両社のキー・長さと GCS 世代を DB と比較。写しだけ欠ければ再作成。毎週の写真全量再読はやめる。同じ長さの破損は取得時まで気づけないことがある。DB の毎週の復元練習は維持。
- 外す確定で自端末、ほかの端末は受信時に表示・転送を止め、最後の対応が外れた原本・縮小版・付随情報を消す。中断時は再起動で再開。カメラロールと OS の写しは対象外。
- サーバーは受理時に品、位置、対応、追加結果、不要な店・空の食事の履歴、該当する同期本文を消す。受信原文も端末で同様。残る食事の決定と共有写真は保つ。最後の参照なら同時に retired、再リンク・新規取得を即時拒否。既に流れたバイトは回収できない。
- **両社の原本は受理から 30 日以内** (問いの推し)。誤処理に備え 29 日待ち、残り 1 日を再試行に充てる。運用の誤りと確認できれば消去前に対象を止め DB と写真を戻せる。利用者が外した印は必ず優先し、誤った削除印も伝播済みなら単純な復元では戻らない。本人の操作の取り消しはない。DB の保持 30 日とそろえるが、毎日の写しの消滅は 31 日、事業者の物理消去期限は未確認。
- 自動消去は retired と期限切れ reserved だけ。本人の head 下で参照ゼロ・時刻を再確認し erasing に固定。新規転送を止め、転送上限を超えてから消す。[R2 はキー](https://developers.cloudflare.com/r2/api/s3/api/)、GCS は世代指定で消し、不在確認まで再予約禁止。中断時は同じ処理を再開。以後 erased、期限切れ予約だけ同一内容の再予約可。遅着・不明物は通知し、行なしや誤復元の疑いがあれば運用で由来を確かめる。

## ログアウト、引き継ぎと障害復旧

- 起動は段 1 の `launchDecision` のまま。本人のタブが開ければ通信前に下書きへ。セッション失効・古い版を撮影中に受けたら通信を止め、写真の保存か撮り直しまで画面の切り替えを遅らせる。設定と前と違うアカウントからのログアウトで、全体の未送信と下書きの有無を読み、両方、片方ずつ、なしを出し分ける。未送信があっても止めない。
- `SessionTicket` の account、session、generation を各 await の前後と DB 適用時に照合。ログアウトで観測・転送を中止し、前の持ち主の写真と候補を画面とメモリから外す。直前の PUT は元の所有者の予約にしか入らない。古い返事を捨て、同じ本人で入り直して照合する。アカウント削除画面は段 20。本人の求めをサーバーが受理した時だけ全端末でその人の全件を消す。認証エラーや通信失敗を削除と見なさない。
- [iCloud バックアップ](https://support.apple.com/ja-jp/108770)には DB、下書き、未送信の原本を含める。再取得できる原本と縮小版は[除外](https://developer.apple.com/documentation/foundation/using-the-file-system-effectively)。端末専用の鍵は引き継がない。別端末では本人の再ログイン後、まず外した印と受理済み ID を照合。元の `install_id` は過去の行にだけ保ち、新規撮影は新しい ID にする (端末専用のインストール印と DB が不一致なら更新)。旧端末の写真追加を再実行しない。写真と行がそろった下書きと未送信だけ復帰。欠けた原本はサーバーから照合し、なければ保留。バックアップの時点外や対象外のものは戻せない。実際の復元は未確認。
- チーム変更は別アプリ。旧版の各端末・各アカウントで下書きを本人が保存か破棄し、削除・場所を含む未送信、補修、写し待ち、受信保留がすべて 0、末尾一致を本人の移行前点検で確認する。旧版の新規撮影を止め、新版で同じアカウント・全品 ID・食事・決定・消した印・原本の SHA-256 を照合。差があれば旧版を残す。段 1 の手元用アカウントを本番に写さない。

### サーバーを過去に戻したら

[戻す手順](../../tech/server.md#戻す手順) に追加。**本人の端末から不足分だけ自動再送**を推す。停止中に端末を失う危険を減らすため。監査ログからの自動復元はしない。従来の「自動では書き戻さない」に近いので、作り手の OK までは未決定。

1. API・転送・定時処理を止め、処理終了後に別 DB へ復元。全セッションを失効し epoch を新しくする。**旧 DB が読める時は再開前に**作り手承認の復旧作業で不足する削除印を移し、操作番号を振り直して適用。元の受理日時と写真の使用終了を継承。復元した古い予約からは消去せず、行なしの実体には触れず、古い予約の期限を外す。消去期限が迫る物から確認。切り戻しも同じ。元の削除受理時刻を失った場合は、端末の受領控えか外した時刻まで遡り、期限不明は即時に運用へ通知。印自体を全箇所で失うと期限を保証できない。
2. 端末は本人の再ログイン後、epoch 相違・anchor 不一致・末尾後退で古い応答を捨て `replay` を永続化。表示と新規撮影は維持。一括で inbox 原文を元 op で送信列に合流、accepted_seq を解除し、旧 inbox と cursor を初期化。対象集合を再建し未確認分を未送信に戻す。古い seq で場所を競わせない。破棄済み・消去済みの内容は戻さない。
3. **全端末がまず手元の削除印を再送**。受信した印も元 op と本文を保つ。印の受理後、番号順で全件受信し既着・削除済みを差し引く。不足分だけ元 ID・原文で対も再現し自動再送。写真 ID 付き削除は既存対応と照合し、親行が戻らなくても使用終了を再建。原本は prepare で照合。未知の本文は保留。末尾に追いつき通常へ戻す。中断・再復元でも退避済みの分を消さず繰り返す。旧 DB が読めず古い端末が先なら外した品が再び見えうる。印を知る端末が来なければ戻ったままになる。
4. **アカウント自体が消えた場合**は別。`account_not_found` で端末の旧データは隔離保全し、別 ID に送らない。作り手承認で旧 DB 等の確かな ID と Google `sub` の対応だけ復旧候補に置く。既存の「ようこそ」から現行文に再同意し、`auth/attempts.ts` で検証済み sub の一致、元 ID・sub の空きを確認できた時だけ、候補を消費し元 ID・本人対応・新同意を一括作成。申告だけでは復元しない。証拠消失・別 ID 作成済みなら自動復帰不可。旧記録を表示できない例外とようこそへの導線は PM 確認。

## 本番の用意と費用

[環境と鍵から作り手へのお願いまで](../../tech/server.md#環境と鍵) の差分。開発は main から自動、本番は作り手が承認した仕事だけ。自動のテスト、エージェント、開発版は本番に触れない。

- **配備。** 写真用 Worker、R2、GCS、DB、接続先、Google ログインを環境別にする。`server-dev` は DB→写真用→API。`server-prod` は同じ成果を使い隔離した写しで移行を試す。失敗時は両 Worker を前版に戻しデータ・番号は戻さない。
- **使い方。** 本人確定後の `appOpen, cameraOpen, shutter, save, retake, placeChange, remove, download, permission` 限定。詳細は `shop/home/region` (場所なしは null) か許可の種類と結果。回答時、端末確定時、ダウンロード成功時に採り ID で重複排除。自由入力・座標・写真・品や店の ID・URL 等の余分な欄は行ごと拒否。低優先で 500 件・7 日、古い順に破棄。発生から 365 日で失効、毎日消す。未来時刻は受信時に丸め、復元にも期限適用。
- **通知。** 写し待ち・仕事の成功なし 3 時間、消去期限前 12 時間で未完、欠落・不一致、行なし、日次照合失敗で通知。commit・prepare・転送の拒否 (通常の 412 等を除く 4xx) は同じ code が連続 3 つの 15 分枠で発生したら件数と code だけ通知。Google Cloud からメール・スマホ両方への到着を故障注入で試す。
- **戻す練習。** 本番で架空の 2 人、同意、2 食、共有写真、外した品を用意。時点指定と毎日の写しから隔離先へ戻す。宛先は切り替えず、鍵失効・権限・同意・連番・所属・対応・原本・削除・epoch と再送順を確認。毎週の DB 復元練習にも対応検査を足す。
- **本物の記録の前に** DB の自動バックアップ、別会社への DB と写真の写し、復元練習を通す。PM が [7 項目](../../tech/server.md#仮のプライバシーポリシーに足すこと) と仕様書の書き足し、消去期限と復元時の限界を明記。`legal_documents, consent_bundles` とアプリを同時改版。旧文での作成を止め、新しい同意を確認。

**月額の見積もり (米ドル、税別)。** [Workers](https://developers.cloudflare.com/workers/platform/pricing/) と [PlanetScale PS-5](https://planetscale.com/docs/postgres/pricing) は各環境で各 $5 から。合計 $20 に Google Cloud の仕事などの実費。東京の契約画面の確定額、実行料、監視、リクエスト、通信、バックアップ超過分は未確認。[バックアップ](https://planetscale.com/docs/postgres/backups)は 30 日の設定と追加料金を契約時に確認する。

1 人 1 日 3 枚、1 枚 2.5 MB (仮) を 365 日ためると 2.7375 GB。1 人なら写真保管の増分は月約 $0.06。1,000 人なら [R2](https://developers.cloudflare.com/r2/pricing/) は 10 GB 無料を引き月約 $41 ($0.015/GB)、改定後は約 $50.5 ($0.0185、2027-01-01 以降の新規、既存は 03-15 から)。[GCS 東京 Standard](https://cloud.google.com/storage/pricing) は約 2,550 GiB × $0.023 で約 $59。基本分込みで月約 $120、改定後約 $130 に上記の実費。写しの再読、取り戻す時の転送も別。約 10 TB で取り出し頻度を測り保管区分を再検討。[Cloud Run jobs](https://cloud.google.com/run/pricing) は 1 回最低 1 分。1 vCPU で毎時 1 回なら 30 日で最低 43,200 vCPU 秒。無料分は課金先で共有し、月額確定前に測る。

## 作る順とテスト

番号内も矢印ごとに分け、試験を付けて順に main に入れる。待つ番号が済めば並行可。途中の入口は開発用だけ。毎回 `task check` と担当の型・テスト、通信の変更では配布済みの契約と Swift 生成を確かめる。

- **1** (先行可)　`packages/domain/cases` と Swift の共有試験。朝 5 時、時差・夏時間、時差なし、3 時間と距離の両端 ±1、精度、途中の下書き、時計差の勝敗。
- **2** (先行可)　`packages/api` の型・例、エラー、生成器。未知の内容を前後に挟む。
- **3** (先行可)　GRDB v2 → 原本保護と下書き復旧。配った全版から移行し、圏外で状態とバイトを比較。容量不足と途中終了。
- **4** (先行可)　開発環境 → 自動配備。アプリ接続前に [本物の環境の確認](../../tech/server.md#本物の環境で確かめること) を通す。写真の実物は 8 で試す。
- **5** (先行可)　固定画像と枠 → カメラ入力 → 開閉と向き。実機で画角、姿勢、撮影時間を測る。
- **6a** (先行可)　測位と `region(location) → Region?` の固定応答。**6b** (計測の了解と結果報告後)　境界辞書と実判定。町境・島・水面・国外・概略位置を圏外で試す。
- **7** (1,2,3 の後)　送り待ちを含む保存 → 位置と店 → 外す → カメラロール。原本前後、確定前後、許可中に終了。
- **8** (2,4 の後)　Postgres の確定順と取得 → 写真の予約・照合 → 操作の確定。`task test:server:postgres`、他人・二重 PUT・不一致・切断・最大長・取消後の取得拒否。
- **9** (8 の後)　別会社への写し → 補修 → 消去。途中で仕事を止め、参照と再開を検査。
- **10** (7,8 の後)　受信と復元検出 → 転送と確定 → 再送と再認証。試作の固定乱数 128 種 × 60 手を新しい削除で流し直し、2 台とサーバーの内容を比較。
- **11** (5,6a,7 の後)　飛ぶ層の試験 → 帯とカメラ → プレビューと保存 → 場所の変更。同じ id で比較。
- **12** (6b,10,11 の後)　実辞書に替えてシートと拡大 → 外す → ログアウトと復帰。前の食事、削除だけ未送信、2 台での競合を通す。
- **13** (2,4 の後)　使い方の受付と期限 → 収集とログ検査 → 同意の改版。記録を止めないことを確認。
- **14** (9,10,13 の後)　本番配備と監視 → 2 通りの復元・再送。作り手の承認と操作で実行。
- **15** (12,14 の後)　先行版と上書き版を両実機で確認。`spec.md` の受け入れ全項目を通して毎日使う版へ。

**作り手の手が要る時。** 今は国の無料資料の取得と計測だけ。大きさを報告後に配布を判断。範囲タブの [Cloudflare の先行登録](https://developers.cloudflare.com/fundamentals/account/create-account/) (追加アカウントには登録から 7 日以上などの条件)、個人の Apple Developer Program、復旧コードの保管は同じ欄で進捗を確認し、重ねて頼まない。4 の直前に [作り手へのお願い](../../tech/server.md#作り手へのお願い) の 2、3、14 の前に 4〜7、別アカウント試験の前に 8。支払いと本番承認はその都度。実機工程までに同意、復元、通知の各結果を日付・版・所要時間・成否で記録する。現時点は未実施。

### 失敗と境目

開発版の `-route /developer` に「撮影と保存」「同期」を足す。次の 1 回の失敗を選び、適用後に解除。端末の差し替えと開発環境の `X-HONOME-Fault` を分け、毎日使う版から除く。実際の障害を本番データで起こさない。

- 撮影中断、位置の遅着・拒否、空き不足、ファイル書き込み、保存・削除・場所変更の DB 失敗、写真追加の失敗。`camera-full` から `meal-place-failed` まで仕様書の失敗表に合わせる。書く直前・直後を例外だけでなくプロセス終了で試す。
- 400/403/404/409/413/422/429/500、壊れた本文、返事消失、認証切替、番号飛び、未知の変更、原本破損、写し前後の消失、削除中の遅い PUT、複数回の復元。合格は再接続後の品・写真の全バイト・所属・決定・店・外した印の一致、重複 0、未送信 0。確定返事直後の復元、写真だけ GCS、印の先着・後着、purged の再送、同じ下書きの二重保存、元アカウント消失も試す。
- `INTERNAL` の `LaunchRoute` を `/strip, /camera, /preview, /place, /meal, /settings/sign-out` に広げ、`mock.groups` の全 106 件を同じ path から生成。モックの `recordScenes.ts` と同じ固定写真、時刻、位置、明暗、文字、通信状態。OS の問いだけを見本に置き換え、実際の許可も実機で別に試す。実通信・タイマー・書き込みなしで描画後 `PatternShown.txt` を出し、`task stage:shoot-ios -- 2` で比較する。
- 16 Pro と Duo、低電力の有無、初回許可の待ちを分け、100 回で中央値・p95・最大を記す。撮影を選ぶ→押せる、シャッター→静止プレビュー、→保護、保存→確定、→帯の着地、撮り直しの × → 撮れるまでの p95 目標は順に 1 秒、250 ms、1.5 秒、200 ms、750 ms、500 ms。未実測。遅ければセッション構成を再利用し、プレビュー中は止める。発熱、電池、容量、撮影失敗数も記録。一皿、定食の盆、2 人分の卓で標準カメラの 1 倍と枠の四辺を同じ位置から見比べる。読み上げ、文字の小さい 3 段から 1.35 倍、開閉時の入力と写真も確認する。
- 作り手の 10 分の前に [段 1 の持ち越し](../../tech/ios-account.md#実機で確かめていないこと) を別枠で通す。iCloud からの復帰と実際の入れ直しは見本の状態と区別する。

## 作り手に決めてほしいこと

技術の OK を 1 として、2 は本人の端末からの再送、3 は写真を 30 日以内に消去。両方とも [a を推す](stage.json)。作り手の判断待ち。

## 前の決めごととのずれ

- 技術の前提で作り直せるとした食事のまとまりのうち、**見て保存した所属と場所の決定は元のデータ**。作り直すのは候補と表示だけ。段 1 のログイン時の判定より撮影途中の写真の保護を優先する。
- 見本の全面 cover、穴の固定値、名前による店の一致、最新食事だけの検索、削除待ちを含まないログアウト数は本番で上記のとおりに替える。許可拒否時のピンは「場所なし」も選べるモックと仕様書の場所の節を採る。OS の許可表の「店の名前と家だけ」との差は PM へ返す。
- 本体の 2 押し目での保存は見送る。カメラロールの「まだ」は OS への依頼前に限る。場所変更や削除待ちだけでも「この iPhone にだけ」と言う問題、結果不明時に「写真も消え」と言い切る問題は PM に渡し、文はここでは変えない。
