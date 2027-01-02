# apps/ios

HONOME の本番の iOS のアプリ (SwiftUI)。段 0 の骨組み (タブ、いまの食事の帯、ロゴ、紙面) と、開発用の仕組み (`-route`、版の履歴、落ちたときの記録) までがある。この文書は動かし方 (コマンドと手順) を書く。作りの決まりと理由は [`docs/tech/ios.md`](../../docs/tech/ios.md)。

## ビルドして動かす

Mac と Xcode (版は [`.xcode-version`](../../.xcode-version)) が要る。依存のパッケージは GRDB (端末のデータベース) だけで、Xcode がはじめて開いたときに取ってくる。

- Xcode で `HONOME.xcodeproj` を開き、スキーム `HONOME Dev` (開発用の版) か `HONOME` (毎日使う版) を選んで動かす
- シミュレータなら署名は要らない。実機に入れるときは、`Config/Local.example.xcconfig` を `Config/Local.xcconfig` に写し、チームの ID とバンドル ID の頭を書く (`Local.xcconfig` は git に入れない。リポジトリは公開のため)

| コマンド                                | 内容                                                                                                                                                                                                          |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `task build:ios`                        | 構成 × 行き先の 4 つを、シミュレータ向けに署名なしでビルドする。`CONFIGURATIONS="Release-Development Release-Production"` で構成を絞る                                                                        |
| `task test:ios`                         | Swift のパッケージのテストを流す (共有の事例、居場所、窓の始まりと向き、`-route`、版の履歴と落ちたときの記録、書体、文字の拡大)                                                                               |
| `task test:ios:ui SIM="<端末の名前>"`   | UI テストをシミュレータで流す (iPhone の向き、Duo の開け閉め、居場所の復元)。開発用の版ですべてを、毎日使う版で居場所の復元を流す。既定は `iPhone 17`                                                         |
| `task build:ios:tests`                  | UI テストまでを、`.xcode-version` の Xcode (`/Applications/Xcode_<版>.app`) で組む (流さない)。CI の Xcode でのコンパイルの誤りに、手元で気づくため。その Xcode がなければ、いまの Xcode で組み、その旨を出す |
| `task check:ios`                        | 下の 2 つを流す                                                                                                                                                                                               |
| `task check:ios:format`、`task fix:ios` | Swift のコードを swift-format (`.swift-format`) で検査する、整える                                                                                                                                            |
| `task check:ios:literals`               | 言葉と色の直書きがないかを確かめる (下の「書き出す」)                                                                                                                                                         |
| `task ios:install -- <版の種類> <端末>` | 版を作って作り手の iPhone に入れる。端末は並べられる (下の「作り手の iPhone に入れる」)                                                                                                                       |
| `task stage:shoot-ios -- <段> [id ...]` | 段のパターンのスクショを、このアプリからシミュレータで撮る (下の「段のスクショを撮る」)                                                                                                                       |

## 構成と行き先

ビルドの構成は、構成 (Debug、Release) × 行き先 (Development、Production) の 4 つ。設定はプロジェクトのファイルに書かず、`Config/` の xcconfig に置く。

| 構成の名前            | スキーム     | 中身                                      |
| --------------------- | ------------ | ----------------------------------------- |
| `Debug-Development`   | `HONOME Dev` | 開発用の版を Xcode から動かす。最適化なし |
| `Release-Development` | `HONOME Dev` | 開発用の版を最適化して入れる。dSYM を作る |
| `Debug-Production`    | `HONOME`     | 毎日使う版を Xcode から動かす             |
| `Release-Production`  | `HONOME`     | 毎日使う版を最適化して入れる。dSYM を作る |

| 行き先        | バンドル ID | ホーム画面の名前 (読み)   | アイコン                               | `INTERNAL` |
| ------------- | ----------- | ------------------------- | -------------------------------------- | ---------- |
| `Production`  | `<頭>`      | HONOME (ほのめ)           | `AppIcon.icon`                         | なし       |
| `Development` | `<頭>.dev`  | HONOME 開発 (ほのめ 開発) | `AppIconDevelopment.icon` (下に朱の帯) | あり       |

- 2 つの行き先は、同じ iPhone に並べて入れられる。`<頭>` は `HONOME_BUNDLE_ID_PREFIX` (既定は署名なし用の `dev.honome.unsigned`。実機は `Local.xcconfig` で決める)
- `Config/Local.xcconfig` に API の宛先、Google のクライアント ID、戻り先のスキームを、末尾が `_DEVELOPMENT` と `_PRODUCTION` の 2 組で書く。キーの書き方は `Config/Local.example.xcconfig` を参照する。各行き先の xcconfig とインストールの道具は、その版の 1 組を選ぶ。
- 開発用の仕組み (`-route`、開発用の画面、わざと落とす) は、`#if DEBUG` ではなく `INTERNAL` の旗の中に書く。開発用の言葉 (`HONOME/Generated/Development.xcstrings`) は、毎日使う版のビルドから外す (`Production.xcconfig` の `HONOME_DEVELOPMENT_ONLY_FILES`)。決まりと理由は [`docs/tech/ios.md`](../../docs/tech/ios.md) の「構成 × 行き先」
- ホーム画面の名前と読みは `packages/copy` から `Config/Generated/AppNames.xcconfig` に書き出し、`Config/Info.plist` の `CFBundleDisplayName`、`CFBundleSpokenName` で使う

### ビルドの設定で上書きできるもの

| 設定                      | 既定      | 中身                                                                 |
| ------------------------- | --------- | -------------------------------------------------------------------- |
| `CURRENT_PROJECT_VERSION` | `1`       | 版の番号 (`CFBundleVersion`)。入れる道具が main のコミットの数を渡す |
| `HONOME_COMMIT`           | `unknown` | もとのコミットの SHA (Info.plist の `HONOMECommit`)                  |
| `HONOME_BUNDLE_ID_PREFIX` | 上の表    | バンドル ID の頭。ふつうは `Local.xcconfig` に書く                   |
| `DEVELOPMENT_TEAM`        | 空        | チームの ID。`Local.xcconfig` に書く                                 |

例: `xcodebuild build -project HONOME.xcodeproj -scheme "HONOME Dev" -configuration Release-Development CURRENT_PROJECT_VERSION=$(git rev-list --count main) HONOME_COMMIT=$(git rev-parse HEAD)`

## ようこその映像を焼く

トースト、紅茶、スープの順に動画を渡す。器を置く前の卓は、スープの動画の頭のコマ (`welcomeFilm` の `quietTable.at`) から取る。別に撮った卓の画像を使うときは、4 つ目に渡す。素材の動画は、共有の [`welcomeFilm`](../../packages/design/src/welcomeFilm.ts) にある記録の瞬間と、その前後の区間を含むようにする。スープと卓は同じ構図にする。いまの素材は Pexels の動画で、元の動画は [トースト](https://videos.pexels.com/video-files/5463646/5463646-hd_720_1280_25fps.mp4)、[紅茶](https://videos.pexels.com/video-files/14461052/14461052-hd_720_1280_25fps.mp4)、[スープ](https://videos.pexels.com/video-files/5950767/5950767-hd_720_1280_30fps.mp4)。

```sh
mise exec -- task film:ios -- toast.mp4 tea.mp4 soup.mp4
```

パスはこのチェックアウトのルートからの相対パスか絶対パスで渡す。道具は向きを適用した素材を縦長の 720 × 1280 に切り、緩みを 60 fps で焼き込む。色は、モックの CSS のフィルターと同じ式で、sRGB の値のまま整える (`Scripts/film/FilmGrade.swift`)。区間の頭はキーフレームになる。映像の最初のコマ、記録の瞬間の 3 枚、卓を HEIC にし、音声のない `welcome-cards.mp4` とともに `apps/ios/Film/` に置く。新しいファイルをすべて読み直し、音声、時刻、キーフレーム、メタデータを検査してからフォルダを入れ替える。素材と出力は git に入れない。

コマ番号を埋め込んだ試験素材で確かめるときは、新しい一時フォルダを渡す。映像のコマと静止画を作って読み直し、共有の `welcomeFrame` の事例と照合し、地の色がモックの式の値になっているかも確かめる。

```sh
mise exec -- task film:ios -- --self-test "$(mktemp -d)"
```

通常のビルドは、`Film/` にある映像と静止画をアプリに入れる。映像が読めないときは静止画を、静止画もなければ墨の地を表示する。画面は `WelcomeFilmTiming` の `frame` と `filmAvailable` を渡す。`layout` にはロゴと下に留めた部分の実測値を渡し、本の形では左のページに映像を置く。止まった写真から始めるときは `stillOnly` を指定する。開発用のパターンでは、求める時刻の `frame` の各 `plays` を `false` にし、`onReady` を受けてからスクショの目印を書く。

## 圏外で使う地域辞書を作る

リポジトリのルートで `task regions:ios` を流す。Python 3 の標準ライブラリと Xcode の Clang が要る。e-Stat の ZIP 47 件とデジタル庁のアドレス・ベース・レジストリ（ABR）の ZIP 49 件を、取得一覧の SHA-256 で照合する。自動取得した ZIP は `apps/ios/Scripts/regions/.build/` の `archives/` と `abr-archives/` に置く。

原本が手元にあれば、次のように e-Stat の `01.zip` から `47.zip` を入れたフォルダと、ABR の `mt_*.csv.zip` を入れたフォルダを渡せる。e-Stat の 1 県分の取得と照合だけを行う例は `task regions:ios -- --fetch-only --prefecture 04`。

```sh
task regions:ios -- --archives "$CENSUS_ARCHIVES" --abr-archives "$ABR_ARCHIVES"
```

ABR の現行形式は [2027 年 1 月 27 日ごろの切替](https://www.digital.go.jp/policies/base_registry_address/csv-format-change)後に更新が止まる。配布元のファイルが変わったり提供が終わったりすると、自動取得から作り直せなくなる。配布に使った完成辞書と両方の原本 ZIP の写しを手元に保管する。

同梱先の辞書が固定した SHA-256 と一致する場合、`task regions:ios` はその辞書を使う。原本から照合し直す場合は `task regions:ios -- --rebuild` を流す。辞書の道具を変えたときは、コミットの前に手元で `--rebuild` を流し、固定した SHA-256 と一致することを確かめる。CI は辞書を作らない (理由は [`docs/tech/ios.md`](../../docs/tech/ios.md) の「CI」)。

完成した辞書は `apps/ios/Regions/regions.hnr` に置く。原本、作業ファイル、辞書は git の対象外。ビルド時に辞書の SHA-256 を照合してアプリに入れる。辞書が欠けるか照合に失敗すると、Debug は地域辞書を省いてビルドでき、Release と `task ios:install` は停止する。CI だけは `HONOME_OMIT_REGIONS=YES` で、シミュレータ向けの Release を辞書なしで組む (実機向けには効かない)。`--commit` を使う場合は、指定したコミットの辞書を実行元に置く。

全国の性能と判定差を測る場合は、配布用と同じ簡略化版、簡略化前の版、比較点を手元に用意する。以下の例では取得済みの原本を再利用する。

```sh
task regions:ios -- --output apps/ios/Scripts/regions/.build/simplified.hnr --samples apps/ios/Scripts/regions/.build/samples.tsv
task regions:ios -- --no-simplification --output apps/ios/Scripts/regions/.build/original.hnr
task test:ios:regions:national
```

`--audit <CSV>` を加えると、図形ごとの照合結果と人口を集計用に書き出す。道具と辞書の形式、出典は [地域辞書の README](Scripts/regions/README.md) を参照。

## 作り手の iPhone に入れる

`task ios:install -- <版の種類> <端末> [<端末> ...]` で、コミットした状態から版を作り、iPhone に入れる (道具は `Scripts/install-ios.ts`。決まりと理由は [`docs/tech/ios.md`](../../docs/tech/ios.md) の「版を作って入れる道具」、申し込みの前と後でできることは同じ文書の「作り手の iPhone に入れる道」)。

| 引数                        | 中身                                                                                                                                                |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<版の種類>`                | `daily` は毎日使う版 (`Release-Production`)、`dev` は開発用の版 (`Release-Development`)                                                             |
| `<端末>`                    | iPhone の名前か UDID。`xcrun devicectl list devices` で見る。並べると、1 回作った版をすべてに入れる                                                 |
| `--commit <ref>`            | 作るコミット。既定は `main` の先。`main` にあるコミットだけ                                                                                         |
| `--simulator <名前か UDID>` | `<端末>` の代わりに書く (並べられる)。シミュレータに署名なしで入れて開き、版の履歴の最後の行がこの版になるのを待つ。iPhone なしで道具を確かめるため |

例: `task ios:install -- daily "iPhone 16 Pro"`、`task ios:install -- dev "iPhone Duo" --commit 1a2b3c4`、`task ios:install -- daily --simulator "HONOME iPhone 16"`。iPhone の名前が重なるときは、Xcode の Device Hub でそれぞれの UDID を確認し、名前の代わりに渡す。

- `ios:install` は、実行元のチェックアウトの `apps/ios/Film/` から焼き込み済みの 5 ファイルを取り、新しいビルド用の worktree に写す。足りなければ端末に触る前に止まる。焼き直したときは、同じコミットでも版を作り直す。
- Mac では、Xcode の「Settings → Apple Accounts」で Apple Account にサインインする。`Config/Local.example.xcconfig` を `Config/Local.xcconfig` に写し、チームの ID とバンドル ID の頭を書く。ないときと、見本のままのときは、書き方を出して止まる。worktree から動かしたときは、元のチェックアウトの `Local.xcconfig` を使う
- iPhone ごとに、Mac につないでロックを解除し、「このコンピュータを信頼」を許可する。Xcode の Device Hub でペアリングを確認し、iPhone の「設定 → プライバシーとセキュリティ」でデベロッパモードをオンにする。再起動後に求められたらオンにする操作を確定する。初めて入れたあとに求められたら、「設定 → 一般 → VPN とデバイス管理」で開発元を信頼する
- 道具は、実機向けに版を作る前に Apple の中間証明書（WWDR G3）が「ログイン」か「システム」のキーチェーンにあることを確認する。なければ止まるので、[AppleWWDRCAG3.cer](https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer) を入手し、キーチェーンアクセスの「ログイン」キーチェーンに追加してからやり直す。開発用の証明書の作成・更新と、必要な端末の登録は Xcode の自動署名で行う
- 作業ツリーのコミットしていない変更は、版に入らない。版の番号はコミットの数で、`--commit` で古いコミットを選んで番号が戻るときは、ビルドの前に止まる。同じコミットと映像の版が残っていて署名が 1 日以上残っていれば、作り直さずに入れる (道具の動きと理由は [`docs/tech/ios.md`](../../docs/tech/ios.md) の「版を作って入れる道具」)
- 道具が止まって、足りない端末と Xcode での確認手順を出したときは、端末をつないで Xcode でプロジェクトを開き、その端末を行き先にして自動署名を確認する
- 版は `~/Library/Developer/HONOME/builds/<版の番号>/<版の種類>/<UUID>/` に、アーカイブ (`HONOME.xcarchive`。.app と dSYM) と `build.json` (番号、コミット、版の種類、構成、バンドル ID、作った日時、UUID、署名の切れる日時、映像のハッシュ) で残る。UUID はアプリのバイナリの UUID で、MetricKit の記録の `binaryUUID` と同じもの。`<版の種類>/build.json` は、最後に入れたアーカイブのもの。シミュレータの版は `<版の種類>-simulator/` に分ける
- 落ちたときの記録は、MetricKit の記録の `binaryUUID` の名前のフォルダの dSYM を使い、`xcrun crashlog` か `atos` で読む
- 上書きで入れたあとは、開発用の画面の版の履歴に、前の版の行が残っていることを見る

## 段のスクショを撮る

`task stage:shoot-ios -- <段> [id ...] [--to mock|impl]` で、段のパターン (`docs/stages/<段>/stage.json`) を、このアプリからシミュレータで撮り、`docs/stages/<段>/shots/<mock|impl>/<id>.jpg` に置く。出力先の既定は `impl`。デザイン工程で撮るときは `--to mock` を指定する。道具は `Scripts/shoot-ios.ts`、撮り方はスキル `stage-flow` の「置き場と道具」、道具の動きと理由は [`docs/tech/ios.md`](../../docs/tech/ios.md) の「パターンを id で開く方法」。数分かかる。

- 開発用の版を Release でビルドし (`--no-build` で前のビルドを使う)、パターンの道筋を `-route` で開いて撮る
- iPhone Duo の閉じ方と開き方、ホーム画面のアプリのアイコンへの移り方は、UI テスト (`HONOMEUITests/ScreenshotTools.swift`) で行う。これらのテストは、道具が環境の値を渡したときだけ動き、ふだんの UI テストでは飛ばす
- 名前に HONOME を付けた撮影専用のシミュレータを毎回作り、終了時や機種の切り替え時に削除する。同時に 1 台だけ起動し、ほかのセッションの撮影中は始めない

## 開発用の版でだけ使えるもの

### 段 2 のカメラと測位を確かめる

- `task test:ios` は、画面の組みと撮影設定、位置の候補選び、許可・期限・取り消しを Mac で確かめる。
- 開発版の UI テストでは `CameraModelTests` と `CameraTests/testFixedCaptureAndRetake` が通常どおり流れる。前者はアプリのカメラモデルを試験用のセッションで動かし、後者は固定画像で撮影・フラッシュ切り替え・撮り直しを確かめる。
- Duo の `CameraTests/testDuoFrames` は、撮影用に用意した Duo で `TEST_RUNNER_HONOME_CAMERA_DUO=1` を `xcodebuild` に渡す。閉・開縦・開横と、撮影後の向きの切り替えを確かめる。
- 許可の `CameraTests/testLocationPermissionStartsAtPreview` は、位置情報の許可が未決定の撮影用シミュレータで `TEST_RUNNER_HONOME_CAMERA_LOCATION=1` を渡す。条件付きの 2 件は、条件がなければ理由付きのスキップとして結果に出る。
- シミュレータの開発用入口に `-s2-camera-export-fixture` を渡すと、比較に使った固定画像をアプリの一時フォルダの `s2-camera-fixture.jpg` に出す。同じ画像をモックで表示して画素を比べる。

### `-route` で画面を開く

起動の引数 `-route "<道筋>"` で、段のパターンの道筋の画面 (見本の画面)を開く。`-route` で開いたときは、前の居場所を戻さず、書きもせず、動きを止める (スクショを撮るため)。道筋が違うときと、問いに表にないキーがあるときは落ちる (違う画面を撮らないため)。

| 道筋                               | 画面                                                           |
| ---------------------------------- | -------------------------------------------------------------- |
| `/`                                | 日々の最初のページ                                             |
| `/library`                         | ライブラリの最初のページ                                       |
| `/friends`                         | 友だちの最初のページ                                           |
| `/search`                          | 検索の最初のページ                                             |
| `/launch`                          | 起動の画面 (紙面の真ん中に横組みのロゴ)                        |
| `/developer`                       | 開発用の画面                                                   |
| `?t=1800`、`?nofilm=1`             | ようこその見本を指定時刻 (ミリ秒) で止める、または静止画にする |
| `?grain=0`                         | 紙の肌理を消す (`/?grain=0` のように道筋に付ける)              |
| `?device=…`、`?theme=…`、`?text=…` | 読み飛ばす (撮る道具がシミュレータの側で整える)                |

例: `xcrun simctl launch <端末> <頭>.dev -route "/?grain=0"`。明暗と文字の大きさは、OS の設定で変える (`xcrun simctl ui <端末> appearance dark`、`content_size accessibility-extra-large`、UI テストなら `-UIPreferredContentSizeCategoryName`)。

段 6 と段 7 の見本は `-route-stage 6 -route /days/detail-arrange`、`-route-stage 7 -route /days/detail-slip` のように開く。設定の見本は `-route-stage 7 -route /settings/sync-waiting-slip` で開く。段 8 の写真の選択は `-route-stage 8 -route /pick/trip` と `-route-stage 8 -route /days/pick-menu` のように開き、OS の選択画面は代わりの絵を出す。`task stage:shoot-ios -- 7 <id> ...` は段番号も渡す。見本の生成は `node apps/ios/Scripts/gen/days-scenes.ts`。まだ開けない見本は、必要な画面の名前を診断に出して起動を中止する。

作成済みの専用シミュレータで撮るときは、`HONOME_SHOT_SIMULATOR` に起動済み端末の UUID、`HONOME_SHOT_DERIVED_DATA` にビルド先を渡せる。撮影するパターンと機種をそろえ、撮影後は呼び出し元で端末を片付ける。

### 開発用の画面

アイコンを長押しして「開発用の画面」を選ぶか、`-route /developer` で開く。画面の中にもスクショにも入口は出さない。

- この版: 版の番号とコミット
- 版の履歴: 初めて開いた日時と、開いた版ごとの番号、コミット、初めて開いた日時
- 落ちたときの記録: MetricKit が渡した報告 (落ちた、固まった など)。押すと JSON を見られる
- 履歴や記録が読めないときは、読めなかったことと理由を出す
- わざと落とす: 確かめてから落とす。報告が届くかを実機で確かめるため

### 端末に書くファイル

アプリのコンテナの `Library/Application Support/HONOME/` に置く。シミュレータは `xcrun simctl get_app_container <端末> <バンドル ID> data`、実機は `xcrun devicectl device copy from --domain-type appDataContainer` で取り出す。

| ファイル            | 中身                                                                                                                                                           |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `BuildHistory.json` | 版の履歴。開いた版が前と違うときに 1 件足す。読めないときは `BuildHistory.unreadable-<UTC の時刻>.json` に移し、新しく始める                                   |
| `Diagnostics/`      | MetricKit の報告を、届いたらすぐ 1 件 1 ファイルの JSON で書く (`<落ちた時刻>-<種類>-<id>.json`)。50 件までで、古いものから消す。iCloud のバックアップから外す |
| `PatternShown.txt`  | 開発用の版を `-route` で開いたときだけ、最初の描画のあとに道筋を書く。撮る道具が、パターンが出たことを知るため                                                 |

## 書き出す

| コマンド               | 内容                                                                                                                                                                                                                                                                      |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `task gen:ios`         | すべてを一時のフォルダに書き出してから、書き出すフォルダを入れ替える (途中で落ちても、半分だけ書き出したものが残らない)。記号を面にするのに Mac と Xcode が要る。書体はワークスペースの npm のパッケージからうつすので、`pnpm install` をワークスペースの全体に流しておく |
| `task gen:ios:check`   | 作業ツリーには何も書かない。stage した中身を一時のフォルダに出し、そこで記号と書体のほかを書き出し直して、index と比べる。記号は入力のハッシュ、書体は `type.ts` の SHA-256 と比べる。ずれていれば落ちる (コミットの前のフックと CI)                                      |
| `task gen:ios:measure` | SF Symbols の `circle` の線の太さを測り直し、記号の太さの表 (`Scripts/symbol-weights.json`) を書き直す。Xcode を上げて太さが変わったとき                                                                                                                                  |

- `packages/` の色、言葉、記号、ロゴ、肌理、トークンを直したら、`task gen:ios` を流し、書き出したファイルも同じコミットに入れる。書き出したファイルは手で直さない
- 道具は Node 24 の型の取り除きでそのまま動き、依存を足さない。記号の線を面にする所だけ、Swift のスクリプト (`Scripts/symbols.swift`、Apple の標準の枠組みだけ) を呼ぶ
- 記号は、macOS の版で形が細かく揺れうるので、`gen:ios:check` では書き出し直さない。代わりに、元の線、太さの表、道具のハッシュ (`Symbols.xcassets/inputs.sha256`) を比べる。合わなければ、Mac で `task gen:ios` を流す
- 欧文の書体 (Cormorant Garamond) は、プロトタイプが読む `@expo-google-fonts/cormorant-garamond` から、使用許諾 (OFL) と一緒に `HONOMEDesign/Generated/Fonts/` にうつす。iOS は `type.ts` の `bundledFonts` の PostScript の名前で呼ぶ (`fontFamilies` の Expo の名前はプロトタイプのもの)。パッケージを上げて書体のファイルが替わると、SHA-256 が合わず落ちる。新しいファイルを見てから、`bundledFonts` の SHA-256 と PostScript の名前を直す
- 画面に出す言葉と色は、Swift のコードに書かない。言葉は `Localizable.xcstrings` の記号 (`Text(.tabsDays)`)、色はアセットの記号 (`.gold`) で呼ぶ。足りない言葉は `packages/copy` に足して書き出し直す
- `task check:ios:literals` (`Scripts/check-literals.ts`) が、書き出したフォルダの外の Swift のコードに、次の直書きを見つけたら落とす。決まりの全部は道具の頭のコメント
  - 言葉: アプリのコード (`HONOME/` と `Packages/<パッケージ>/Sources/`) では、かな、漢字、全角の文字を含む文字列は、どこにあっても (変数、三項、既定の引数、`#Preview("…")` も)。アプリは日本語だけを話すので、そうした文字列は人に見せる言葉のため。テストのコードは持ってよい。どのコードでも、言葉を出す部品と修飾子の引数 (`Text("…")`、`Button("…")`、`.navigationTitle("…")`、`.accessibilityLabel("…")`、`String(localized: "…")` など)、`title:` や `message:` のような名前の引数、`label.text =` のような代入に書いた文字列
  - 色: 成分から作る色 (`Color(red:…)`、`Color(.sRGB, red:…)`、`UIColor(white:…)`、`#colorLiteral(…)` など)。`Color.clear` や `.black` のような名前の付いた色は見ない
  - アセット: 文字列で名前を呼ぶ色と画像 (`Color("gold")`、`Image("paperGrain")`、`UIImage(named: "…")` など)。Xcode が作る記号 (`Color.gold`、`Image(.paperGrain)`) で呼ぶ。SF Symbols (`Image(systemName:)`) は見ない
  - コメントと、文字列と正規表現の中は読まない。人が見も聞きもしない文字列は、見つかった行に `// check-literals: allow <理由>` を書くと通る。理由のないものは落とす

## CI とコミット前のフック

- CI (`.github/workflows/ios.yml`) は、`apps/ios/` や `packages/` が変わったときに、GitHub Actions の macOS で流す。流すもの、流す条件、ランナーのシミュレータのための手当てと理由は、[`docs/tech/ios.md`](../../docs/tech/ios.md) の「CI」
  - Xcode は `.xcode-version` の版を使う。手元の Xcode より古いことがあり、その版で組めない書き方をしたら、CI だけ落ちる。手元では `task build:ios:tests` で、その版で組んで確かめる
  - UI テストは端末と試験の組ごとに同時に流し、最後の `iOS` ジョブで全組の結果を確かめる。落ちた組の結果 (スクショとログ) は `ui-tests-*` の成果物に 14 日残る
  - Duo の開け閉め (`XCUIDevice.hinge`) を使うコードは、`#if canImport(XCUIAutomation, _version: 25517)` の中だけで組む (`HONOMEUITests/Hinge.swift`)。CI の Xcode が 27.3 より古いと、ヒンジのテストは「needs Xcode 27.3 or later」で飛ぶ
  - TypeScript の側 (`.github/workflows/ci.yml`) は、push と pull request のたびに `task check`、`task typecheck`、`task test` を流す
- コミット前のフック (`lefthook.yml`) は、stage した Swift のファイル (`HONOME/`、`HONOMEUITests/`、`Packages/`) を `swift format lint --strict` と直書きの検査で、書き出しの元 (`packages/copy`、`packages/design`、`pnpm-lock.yaml`)、書き出しの道具 (`Scripts/gen-ios.ts`、`Scripts/gen/`、`Scripts/symbols.swift`、`Scripts/symbol-weights.json`)、書き出したフォルダ、アイコンを stage したときは書き出しのずれ (`gen-ios.ts --check`) を確かめる。どれも書き直さず、落とすだけ。書き出しのずれで落ちたら、`task gen:ios` で書き出し直し、書き出したものを stage する

## UI テスト

UI テストの決まり (シミュレータだけで流す、日々のタブから始める、裏へ回すときは設定のアプリを前に出す) と理由は、[`docs/tech/ios.md`](../../docs/tech/ios.md) の「テスト」。

記録の同期を通す UI テストは、開発版を `build-for-testing` で組んでから、専用のシミュレータの UUID と結果の保存先を渡す。

```sh
node apps/ios/Scripts/test-record-sync.ts --ui <開発版のxctestrun> <シミュレータのUUID> <結果のxcresult>
```

ループバックの空きポートで手元の API、PGlite、メモリ上の写真置き場を起動し、終了時に止める。Google の代わりは試験用の発行元で、HONOME のログインと記録 API は通常の経路を使う。端末ごとに試験用の保管場所を分ける。通常の UI テストでは、この組を飛ばす。

- テストを書くときは、`Launching.swift` で日々のタブから始める。Duo かどうかは、シミュレータの機種 (`SIMULATOR_MODEL_IDENTIFIER`) で見る。開き具合はラジアンで渡す (閉じて 0、開いて π)

### 段 2 の記録

`HONOMEUITests/RecordScreenTests` は、シミュレータ専用の固定写真と、テストごとに用意した端末のデータベースを使う。帯の ＋ から、保存、撮り直し、場所の変更、プロセス終了後の下書きの復帰までを操作する。圏外と空き不足はテストの起動引数で再現する。Duo の開閉と回転は、Duo でだけ流れる。

開発用の版では `-route /strip/now`、`-route /camera/joining`、`-route /preview/whole`、`-route /place/recorded` のように、段 2 のモックと同じ経路で画面を開ける。スクショは `task stage:shoot-ios -- 2 <id> ...` で撮る。モックと同じ写真を使うときは、`HONOME/Internal/RecordPatterns.json` の `photo` と `meal.dishes[].photo` を見て、`packages/fixtures/src/photos.ts` の `samplePhotoUri(photo, 'whole')` が指す JPEG を `HONOME/Internal/scratchpad/record-fixture-<key>.jpg` に置く。帯の写真は `samplePhotoUri(photo, 'print')` が指す正方形の JPEG を同じ場所に `record-fixture-print-<key>.jpg` として置く。帯の JPEG がなければ全体の写真を、全体の写真もなければ開発用カメラの固定写真を使う。

## つくり

| 場所                                                      | 中身                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| --------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `HONOME.xcodeproj`                                        | プロジェクト。フォルダの同期で `HONOME/` と `HONOMEUITests/` を読むので、ファイルを足してもプロジェクトのファイルは変わらない                                                                                                                                                                                                                                                                                                                      |
| `Config/`                                                 | ビルドの設定 (`Base.xcconfig` が共通、構成 × 行き先の 4 つ、ターゲットの `HONOME.xcconfig`)。`Info.plist` は生成する Info.plist に足すキーだけ                                                                                                                                                                                                                                                                                                     |
| `HONOME/App`                                              | アプリの入口、向き (決まりは `HONOMEShell` の `WindowOrientations`。窓の幅か高さが compact なら縦だけ) を UIKit に渡す所、ファイルの置き場                                                                                                                                                                                                                                                                                                         |
| `HONOME/Shell`                                            | 窓ごとの居場所、4 つのタブ、いまの食事の帯                                                                                                                                                                                                                                                                                                                                                                                                         |
| `HONOME/Pages`、`HONOME/Paper`                            | タブの最初のページとロゴ、起動の画面、紙面 (紙の色と肌理)                                                                                                                                                                                                                                                                                                                                                                                          |
| `HONOME/Diagnostics`                                      | MetricKit の報告の受け取りと、版の履歴の書き込み                                                                                                                                                                                                                                                                                                                                                                                                   |
| `HONOME/Internal`                                         | 開発用の版だけのもの (`-route`、アイコンの長押し、開発用の画面)                                                                                                                                                                                                                                                                                                                                                                                    |
| `HONOMEUITests`                                           | UI テスト。画面の言葉は、言葉の元と同じ `Localizable.xcstrings` の記号で確かめる。`ScreenshotTools.swift` は段のスクショの道具が使う                                                                                                                                                                                                                                                                                                               |
| `Scripts/install-ios.ts`                                  | 版を作って入れる道具                                                                                                                                                                                                                                                                                                                                                                                                                               |
| `Scripts/shoot-ios.ts`、`Scripts/shoot-ios-image.swift`   | 段のスクショの道具と、撮った画像をモックの大きさの JPEG にする所 (Apple の標準の枠組みだけ)                                                                                                                                                                                                                                                                                                                                                        |
| `Scripts/lib/`                                            | 道具が共に使う所。コマンドの実行と、止められたときの片付け (`run.ts`)、Xcode のコマンドの読み方 (`xcrun.ts`)                                                                                                                                                                                                                                                                                                                                       |
| `Scripts/check-literals.ts`                               | 言葉と色の直書きの検査                                                                                                                                                                                                                                                                                                                                                                                                                             |
| `Packages/HONOMEKit`                                      | Swift のパッケージ。`HONOMEDesign` (トークン、書体、文字と余白の拡大)、`HONOMEDomain` (決まりの処理)、`HONOMEShell` (居場所、窓の始まり、向きの決まり)、`HONOMEDiagnostics` (版の履歴、落ちたときの記録の保存)、`HONOMEStore` (端末のデータベース)、`HONOMEAPI` (サーバーとの通信)、`HONOMEAccount` (ログインとアカウント)、`HONOMEInternal` (`-route` の読み方。開発用の版だけが使う)。`HONOMESharedCaseTests` が `packages/*/cases` の事例を流す |
| `Scripts/gen-ios.ts`、`Scripts/gen/`                      | 書き出しの道具 (`@honome/ios`)                                                                                                                                                                                                                                                                                                                                                                                                                     |
| `Scripts/symbols.swift`、`Scripts/symbol-weights.json`    | 記号の線を CoreGraphics で面にする。`circle` を太さ 9 段 × 大きさ 3 段で測った線の太さ (記号の太さの元)                                                                                                                                                                                                                                                                                                                                            |
| `HONOME/Generated/Assets.xcassets`                        | 色 (`Colors/`。明暗 × 高コントラストの 4 通り)、テキストロゴ (`logoWordmark`。ベクターのまま、テンプレートで描く)、起動の画面の横組みのロゴ (`logoLockup`。ベクターのまま、紙面ごとの金で明暗 × 高コントラストの 4 通り。Info.plist の `UILaunchScreen` が出す)、紙の肌理 (`paperGrain`。@2x と @3x)                                                                                                                                               |
| `HONOME/Generated/Symbols.xcassets`、`Symbols.swift`      | カスタムシンボル (`honome.tab.*`、`honome.group.*`。静的なテンプレートで、太さ 9 段 × 大きさ 3 段) と、その名前の一覧 (`CustomSymbol`)                                                                                                                                                                                                                                                                                                             |
| `HONOME/Generated/Localizable.xcstrings`                  | 言葉 (`packages/copy`)。キーは `tabs.days` のような id で、Xcode の記号の生成で `.tabsDays` と呼べる                                                                                                                                                                                                                                                                                                                                               |
| `HONOME/Generated/Development.xcstrings`                  | 開発用の版だけの言葉 (`packages/copy` の `developmentCopy`)。`.Development.title` のように呼ぶ。毎日使う版には入らない                                                                                                                                                                                                                                                                                                                             |
| `Packages/HONOMEKit/Sources/HONOMEDesign/Generated/Fonts` | 欧文の書体と使用許諾 (OFL)。`BundledFonts` が初めて使うときに登録する                                                                                                                                                                                                                                                                                                                                                                              |
| `Config/Generated/AppNames.xcconfig`                      | 行き先ごとのホーム画面の名前と読み (`packages/copy`)                                                                                                                                                                                                                                                                                                                                                                                               |
| `HONOME/AppIcon.icon`、`AppIconDevelopment.icon`          | アイコン。層 (`Assets/` の皿と箸、開発用は朱の帯も) は書き出し、重ね方の `icon.json` は手で持つ。墨の地は層にせず `icon.json` の `fill` にする (明暗、色付き、クリアで OS が扱えるように)。`fill` が `logo.ts` の墨の地と合うかは書き出しの確かめで見る                                                                                                                                                                                            |

書き出す先のフォルダ (`HONOME/Generated`、`HONOME/*.icon/Assets`、`Config/Generated`、`Packages/HONOMEKit/Sources/HONOMEDesign/Generated`) は、書き出すたびに消して作り直す。ほかのファイルを置かない。
