# 段 1 技術仕様 (ログインとアカウント)

エンジニアが仕様書 (`spec.md`) を受け取って詰めた、この段の作り方。カルテの「技術」(`tech.html`) は、この要点を平易に書いたもの。前提は [`docs/tech/README.md`](../../tech/README.md)。iOS の作りの決まりは [`docs/tech/ios.md`](../../tech/ios.md)。実装は、この文書だけを読んで推し量らずに作れるように書く。

## 要点

- アカウントは Google の識別子 (`sub`) だけで見分け、同じ `sub` に HONOME のアカウントを 1 つだけ作る。アカウントの ID はサーバーが 1 度だけ作る UUID で、のちの購入にも使う (決めてほしいことの 1)。ログインは OS の `ASWebAuthenticationSession` で OpenID Connect (認可コードと PKCE) を自前で組み、求めるのは `openid email` だけ。ログインの 1 回ごとに、サーバーが短い間だけ有効な「試み」と一度限りの `nonce` を出す。答えが届かなかった送り直しには、同じアカウントの新しいセッションを返し、アカウントと同意は二重にしない
- ログインしているかは、端末の中 (端末のデータベースとキーチェーン) だけで決める。ログイン、鍵の更新、ログアウトは端末の 1 つの管理役が受け持ち、ログインごとに世代を持つ。前のアカウントの通信の答えは、世代が違えば捨てる。ログインの途中で閉じたら、次に開いたときは閉じる前の画面を出し、続きを引き継がない。書く順と起動のときの判断だけで、ログアウトしたのにログイン済みに戻ることをなくし、操作の記録 (ジャーナル) は持たない
- 鍵は、アクセストークン (1 時間) と、リフレッシュトークン (使うたびに替わる) の 2 つ。リフレッシュトークンの使い回しを見つけたら、そのセッションを取り消す。答えが届かずに前の鍵で送り直したときは、次の鍵がまだ使われていなければ通す (猶予)。ログアウトでは、リフレッシュトークンを送って取り消し、電波がなければ送れるときに送る
- 同意は、ようこそで見せた文と、使い道ごとの文書のバージョンの組を 1 つのまとまり (同意のまとまり) にし、サーバーがまとまりから 4 件を 1 度に作る。止めた使い道は、入り直しても戻らない
- サーバーは Cloudflare Workers (TypeScript)、データベースは PlanetScale の Postgres (東京。本番も開発も 1 台。作り手の判断、2026-12-22)、写真の置き場は R2。Google Cloud には、ログインの設定、外からの見張り、別の会社への毎日の写しを置く。本番と開発で月 約 $21 から (決めてほしいことの 2)。データベースが故障すると、復旧するまでログインと同期が止まり、アプリはタブのまま動く
- データベースは時点を指定して戻せる。戻した時点よりあとの変更 (アカウントの作成、同意を含む) は失い、自動では書き戻さない (作り手の判断、2026-12-22)。監査ログ (データベースと別の会社に、誰がいつ何をしたかを持つ仕組み) は作らない (作り手の判断、2026-12-22)。毎日の写しは誰にも消せない形で 30 日持つ (決めてほしいことの 3)
- 本番を変える鍵は役ごとに分け、GitHub からは、このリポジトリの main の、承認したワークフローだけが入れる。エージェントと自動のテストは開発の鍵しか持たない。実装の最初の作業で、開発の鍵の置き場を `.gitignore` に入れる
- API は `/v1` で、足すだけにする。古いアプリは最低のビルド番号で止める。落ちたときの記録は、落ちたときにログインしていたアカウントにだけ結び付けて送る。有料の入口は 1 か所に置き、いまは全部「使える」と答える。同期と写真の置き場は、開発用のビルドの隠れた画面で試し、段 2 のデザインの OK までに答えを出す。使い方の記録は、記録を始める段 2 で作る
- 小さな個人向けのアプリで一般的なところより作り込むものは、下の「一般的でない作り込み」に、要る理由と並べて書く。技術の OK は、その一覧を含めた OK にする ([`README.md`](../../tech/README.md) の「進め方の前提」)

## 作るもの

### 画面 (SwiftUI) と、パターンを id で開く方法

#### モジュールと置き場

段 0 の分け方 ([`ios.md`](../../tech/ios.md) の「プロジェクトの形」) に合わせる。パッケージ `HONOMEKit` には、Mac で `swift test` を流せる、OS の画面に寄らない処理だけを置く。画面と、OS に寄る処理 (Google のページを開く、キーチェーン、MetricKit、`UIApplication` の知らせ) はアプリの側 (`apps/ios/HONOME/`) に置く。

| 置き場                         | 中身                                                                                                                                                                                                                               |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `HONOMEKit` の `HONOMEStore`   | 端末のデータベース (GRDB)。移し替えと、その検査                                                                                                                                                                                    |
| `HONOMEKit` の `HONOMEAPI`     | `packages/api` から書き出した型 (`Generated/`) と、HTTP の送り手 (共通のヘッダ、待つ上限、エラーの読み分け)。`URLSession` だけを使う                                                                                               |
| `HONOMEKit` の `HONOMEAccount` | 鍵の管理役 (`SessionManager`)、起動のときの判断、キーチェーンとデータベースを書く順、同意のまとまり、機能を使えるかの入口 (`Entitlements`)、落ちたときの記録の持ち主の判断。キーチェーンと Google のページは、プロトコル越しに使う |
| アプリの `Account/`            | キーチェーンの実装、`ASWebAuthenticationSession` を開く役 (表示元の窓の管理)、ログインの道の組み立て、MetricKit の記録を送る役                                                                                                     |
| アプリの `Onboarding/`         | ようこそ (映像を含む)、規約とプライバシーポリシーのカード、ログインが切れた、前と違うアカウント、古いバージョン。下に留める部分は 1 つの部品 (`FootedPage`) にする                                                                 |
| アプリの `Shell/`、`Pages/`    | 既存のタブに、設定 (アカウントの節)、アカウントのページ、ログアウトの確かめ、帯の知らせを足す                                                                                                                                      |

- `HONOMEAccount` のテストは、キーチェーンとサーバーの代わり (メモリの中のもの) で、Mac で流す。本物のキーチェーンと Google のページは、シミュレータの UI テストと実機で確かめる
- 言葉と素材は、段 0 と同じく書き出したもの (`Localizable.xcstrings`、`Symbols.xcassets`) をアプリの側で使う。パッケージは言葉を持たない

#### 状態の持ち方

| 持つ所                                                      | 持つもの                                                                                                                                                                                  |
| ----------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| アプリ全体のモデル (`AppModel`。scene の外の `@Observable`) | 管理役から受け取った表示用の状態と世代、閉じた知らせの ID、ようこその間だけ生きるモデル (下)                                                                                              |
| ようこその間だけ生きるモデル (`WelcomeModel`)               | 規約のカードが開いているか、映像の時刻と止める理由。Duo を開け閉めして画面が作り直されても保つ。ようこそから外れたら捨てる                                                                |
| 画面ごとの `@State`                                         | 設定の開き方、選んだ行、アラートを出しているか。作り直されたら初めに戻ってよいもの                                                                                                        |
| 画面の復元 (`@SceneStorage`)                                | 段 0 のタブと経路。キーに世代を含め、同じ世代のときだけ戻す。ログアウトで世代が替わるので、前の経路は使われない。新しくログインしたら日々を開く。鍵、アドレス、アカウントの ID は入れない |

管理役は、試みの作成、Google での選択、HONOME のサーバー待ちを状態として渡す。止まった出来事には ID を付け、選び直しのキャンセルで元の画面に戻るときは、元の知らせの ID を保つ。表示の組み立ては `HONOMEKit` の `AccountPresentation` で行い、失敗の通知と再試行の操作を同じ状態から決める。

Duo の開いた縦と本の形は、段 0 の `DuoUnfoldLayout` で表示の領域から見分け、タブと帯は OS の部品のままにする。

#### アプリの段階 (`AppPhase`)

アプリの一番上は、次のどれか 1 つを出す。`update` は、ほかのどれよりも先に立つ。`update` の下では、元の画面の状態 (`AppModel` と `WelcomeModel`) を捨てずに持ち、止める設定が解けたら、規約や設定の途中に戻す。

```swift
enum AppPhase {
  case launching
  case welcome(WelcomeState)        // toast: none | signedOut | cancelled | failed | offline | lostConnection | serverDown
  case tabs(notice: SignInNotice?)  // signedIn(email) | created(email), with an id announced once
  case expired(ExpiredState)        // .default(remembered) | .otherAccount(remembered, chosenEmail), + the same toasts
  case update(UpdateState)          // channel: .store | .direct
}
```

iOS の土台では、`SessionManager` が保存済みのアカウント、世代、進行中の操作と画面に渡す状態を持つ。アプリ側の `AccountServices` から起動、ログイン、ログアウトを呼び、管理役の `updates()` から状態の変化を受け取る。状態の表示と復元は画面の実装でつなぐ。

#### 起動のときの判断

サーバーを待たず、端末の中だけで決める。データベースの移し替えとキーチェーンの読み出しは、画面を動かす流れ (main) の外で行い、その間は起動の画面のままにする。判断は共有の事例 `launchDecision` (下の「テスト」) で、のちの Android と同じにする。

| 端末の状態 (上から順に見る)                                                                                                       | 出すもの                                                                                                                                                                                                                                                                                                   |
| --------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 守られたデータをまだ読めない (再起動のあとロックを解く前。キーチェーンの `errSecInteractionNotAllowed`、ファイルの保護で開けない) | `launching` のまま待ち、`UIApplication.protectedDataDidBecomeAvailableNotification` のあとに、はじめから判断し直す。何も消さない                                                                                                                                                                           |
| データベースのファイルがない (はじめて、または入れ直し)                                                                           | キーチェーンの HONOME の項目 (`service = "honome.session"`) を中身を読まずにすべて消し、新しいファイルを作って `welcome`。キーチェーンがアプリの削除で消えるかは OS が約束していないので、消えた前提にも、残った前提にも頼らない                                                                           |
| ファイルを一時的に開けない (空きがない、権限や入出力の問題など)                                                                   | `launching` のまま待つ。ファイルとキーチェーンを保ち、前に戻ったときに開き直す。                                                                                                                                                                                                                           |
| ファイルが壊れた (`SQLITE_CORRUPT`、`SQLITE_NOTADB`)、または移し替えの中身の失敗                                                  | 新しく入れた扱いにしない。キーチェーンを消さない。ファイルを `honome.unreadable-<UTC の時刻>.sqlite` に脇へ移し、新しいファイルを作る。キーチェーンに持ち主の分かるセッションがあれば、そこから `signed_in_account` を作り直して下へ進む。なければ `welcome`。開発用の画面に、読めなかったことと理由を出す |
| ファイルがあり、キーチェーンの `session` の中身を読めない                                                                         | `session` だけを消し、取り消し待ちを保って下の判定に進む。                                                                                                                                                                                                                                                 |
| `app_status` に、いまのビルド番号で `too_old` が覚えてある                                                                        | `update`                                                                                                                                                                                                                                                                                                   |
| `signed_in_account` があり、キーチェーンの `session` の持ち主 (アカウント、セッション、世代) が同じ                               | `tabs`                                                                                                                                                                                                                                                                                                     |
| `signed_in_account` があり、`session` がない                                                                                      | `expired(.default)`。バックアップから戻した端末と、サーバーの取り消しで鍵を消したあとが、ここに来る                                                                                                                                                                                                        |
| `signed_in_account` があり、`session` の持ち主が違う                                                                              | その `session` は使わず、リフレッシュトークンを取り消し待ちに移して消す。端末の記録は消さず、送らない。`expired(.default)`。入り直しの途中で閉じたときもここに来る (下の「キーチェーンとデータベースを書く順」)                                                                                            |
| `signed_in_account` がなく、`session` だけがある                                                                                  | リフレッシュトークンを取り消し待ちに移して消し、`welcome`。ようこそからのログインの途中か、ログアウトの途中で閉じたときに、ここに来る                                                                                                                                                                      |
| どれでもない                                                                                                                      | `welcome`                                                                                                                                                                                                                                                                                                  |

判断のあと、裏で `GET /v1/app/status` と `GET /v1/me` を送る。つながらない、答えないときは何も出さず、次に前へ戻ったときに確かめる。前へ戻ったとき (`scenePhase` が `active`) にも、同じ 2 つを送る。

#### 画面ごとの作り

- **ようこそ**: 映像 (下の「ようこその映像」)、縦組みのロゴ、添え書き、卓の一行、止めるボタン、Google のボタン、Apple のボタン、同意の文。押すものと読むものは `FootedPage` で下に留める。仕様書の「下に留める部分」の決まり (さらに大きな文字ではスクロールの終わりに入れる、ボタンだけで高さの約 3 割を超えたら全体をスクロール、境の罫、トーストが出ている間はページの頭を下げる、続きがあればスクロールバーを一度短く見せる) は `FootedPage` の中で決め、画面ごとに書かない
- **Google のボタン**: G の印は、Google が iOS 用に配る PNG の 4 倍画像から G の領域をアセットに入れる。配布 SVG は円すいグラデーションに SVG の外の要素を使うため、配布 PNG で色と形を保つ。日本語の文は OS の Medium の書体で組み、Apple のボタンの文字の描画サイズに合わせる。ようこそでは両方の高さをそろえる。G は公式素材の大きさと余白を保つ。読み上げはボタンの言葉だけ。[Google のボタンの素材と決まり](https://developers.google.com/identity/branding-guidelines)
- **Apple のボタン**: `ASAuthorizationAppleIDButton(type: .continue, style: .white)` を `UIViewRepresentable` で包み、押しても何もつながない。`SignInWithAppleButton` は押すと Apple のログインが始まるので使わない。明るい紙面で、起動の画面からつなぐ間 (紙面が見えている間) だけ、黒の縁取りの `.whiteOutline` のボタンを重ねて出し、紙面が引かれるのに合わせて消す (仕様書の「Apple のボタン」)。ボタンの形は作るときにしか決められないので、2 つを重ねて替える。暗い紙面では、はじめから白。読み上げは OS の「Appleで続ける」のまま
- **規約とプライバシーポリシー**: ようこその上のカード。言葉は `packages/copy` の `legal`。開いている間は、後ろを読み上げと操作から外す (`.accessibilityAddTraits(.isModal)`)。リンクのタップ領域と読み上げの位置をそろえるため、同意の 1 段落を TextKit で組む。カードを閉じたら、開いたリンクの要素にフォーカスを戻す。
- **ログインしている間**: 押したボタンのまとまりの真ん中に「ログインしています…」。動く印は、パターンを開いたときは止める
- **帯の知らせ**: `tabs(notice:)` のとき、帯に約 5 秒出して戻す。タブを替えても消さない。28 字を超えるアドレスの縮め方は、共有の決まり `noticeEmail` で作る
- **設定とアカウント**: アドレスは `signed_in_account` から出す (電波がなくても出る)。`/v1/me` が別のアドレスを返したら、世代が同じときだけ新しくする。折り返しは、まず @ の前で折る (`lineBreakStrategy` では足りないので、@ の前にゼロ幅の折り目を入れた文字列を作る)。ログアウトの確かめは OS のアラート (`.alert`)
- **ログインが切れた、前と違うアカウント**: 左上に横組みのロゴ。Google のボタンは「Google でログイン」で、明るい紙面ではダーク、暗い紙面ではライトのテーマ。ここでログインが止まったときは、ようこそと同じ言葉のトーストを、この画面に出す。前のアカウントのアドレスは出したままにする
- **古いバージョン**: すべての画面の代わり。閉じられない。`channel == .store` のときだけ「App Store でアップデート」を出し、`updateUrl` を開く。直接入れたビルドはボタンを出さない
- **トースト**: 画面の上。自動では閉じない。× で閉じるか、ボタンを押し直したときに消える。決まりは [`design/patterns.md`](../../design/patterns.md) の「トースト」

#### 読み上げ

- 知らせ (ログインしている間、トースト、帯の知らせ) は、出来事ごとに ID を持ち、`AccessibilityNotification.Announcement` で 1 度だけ、フォーカスを奪わずに読む。読んだ ID は `AppModel` に持ち、`onAppear` に頼らない。Duo の開け閉めで画面が作り直されても、2 度読まないため
- 段 0 の帯の文は読み上げから外している (`.accessibilityHidden(true)`)。帯の知らせは、縮める前のアドレスを含む全文を、上の知らせとして読む
- カード、アラート、OS の確かめが出ている間は、後ろを読まない・操作できないこと、閉じたら元のリンクやボタンに戻ることを、UI テストに加えて、VoiceOver を入れた実機で確かめる (読み上げの回数とフォーカスの移りは、UI テストでは確かめられないため)

#### ようこその映像

- **持ち方**: 3 品の映像を、品ごとの区間に分けて、緩み (記録になる瞬間に半分ほどの速さになる) まで時間を焼き込み、1 本の HEVC の映像 (`welcome-cards.mp4`。音の道を持たない) に、区間ごとに頭がキーフレームになるよう並べる。品と品の溶かしは焼かない。卓は動かない絵なので、静止画 (`welcome-table.heic`) にする
- **流し方**: 同じ映像を 2 つの `AVPlayer` で開き、2 つの `AVPlayerLayer` に出す。時刻表 (下の「時刻の元」) が次の品を出す少し前に、空いているほうを、その品の区間の位置へずれなし (`toleranceBefore` と `toleranceAfter` を 0) で頭出しして待たせ (`preroll`)、溶かしの始まりに `setRate(_:time:atHostTime:)` で流し始める。溶かしは 2 つの層の不透明度で行う。2 つが同時に動くのは溶かしの間だけで、ほかは 1 つ。1 巡の継ぎ目 (卓からトースト) も、品どうしと同じ替わり目として扱うので、頭出しのちらつきが出ない
- **時刻の元**: 秒、溶かしの長さ、緩む速さと、ある時刻にどの品がどの位置でどれだけ見えるかの計算 (モックの `film.ts` の `liveFrame`、`restEnd`、`frameAt`) を、`packages/design` の `welcomeFilm` に移し (下の「前の決めごととのずれ」の 2)、モックと iOS が同じ元を読む。Swift の側は同じ計算を書き、共有の事例 `welcomeFrame` で答えをそろえる。品の映像の位置は「その品が替わり始めるまでの残りの時間」で決まるので、初回 (トーストが起動の紙面の下で途中から始まり、3.5 秒で替わり始める) と 2 巡目から (12.3 秒の周期) の違いも、同じ計算から出る
- **文字の層**: 添え書き、卓の一行、ロゴの動き、紙面が引かれるつなぎは SwiftUI で描き、同じ時刻 (`CADisplayLink` の時刻) で `welcomeFrame` を引いて出し入れする
- **止める**: 止めた時刻 `tp` で、2 つの `AVPlayer` をその場で止め、それぞれの品の映像は `tp` の絵のまま持つ。溶かし、文字の出入り、起動のつなぎ、卓の一行は、`restEnd(tp)` まで進めてから止める (モックの `frameAt` と同じ)。もう一度流すと、モックの `pin` と同じく、止まった姿を時刻が追い付くまで保つ
- **止める理由**: 止める理由を集合で持ち、空のときだけ流す。理由ごとに、解けたときに勝手に流し直すかを分ける

| 理由                                                                                                                                                                            | はじめから止まった 1 枚にするか | 見ている途中で起きたら | 解けたら                                                         |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- | ---------------------- | ---------------------------------------------------------------- |
| 手で止めた (止めるボタン)                                                                                                                                                       | -                               | 止める                 | 再生のボタンを押したときだけ流す                                 |
| ログインを始めた (「Google で続ける」)                                                                                                                                          | -                               | 止める                 | 流さない (ログインが止まっても止まったまま)                      |
| 裏へ回った                                                                                                                                                                      | -                               | 止める                 | 続きから流す (ほかの理由がなければ)                              |
| 視差効果を減らす、読み上げ、2 回目からのようこそ、さらに大きな文字 (3 品を並べる組み)、映像が読めない (`nofilm`)                                                                | する                            | 止める                 | 流し直さない (その画面の間は止まった 1 枚のまま)                 |
| ビデオプレビューの自動再生がオフ (`UIAccessibility.isVideoAutoplayEnabled`)、低電力モード (`ProcessInfo.isLowPowerModeEnabled`)、本体が熱い (`thermalState` が `.serious` 以上) | する                            | 止める                 | 手で止めていなければ、続きから流す (熱は `.fair` 以下に戻ったら) |

- 止まっている間に再生のボタンを押したら、OS の理由 (下の 3 つ) があっても流す。利用者が選んだため。その理由は、次に変わるまで見ない
- **静止画**: 同じ撮影から、3 品の記録になる瞬間と、器を置く前の卓の 4 枚 (HEIC)。止まった 1 枚から始めるときと `nofilm` で使う
- **1 本にまとめる形を採る条件**: 実装の最初に試し、次をすべて満たしたら採る。満たせなければ、品ごとに別のファイルにして同じ 2 つの `AVPlayer` で流す形に替える (溶かしを焼き込む形は採らない。溶かしの最中に止めたとき、2 つの品の映像が 1 枚に混ざっていて、モックのように「映像はその場で止め、溶かしだけを終える」姿を出せないため)
  - `welcomeFrame` の事例の時刻 (`t` が 1800、4600、11200 ミリ秒、各替わり目の前後、2 巡目の頭、溶かしの最中・添え書きの出入りの最中・卓の一行が消え始めたあとに止めた姿、止めて流した直後) で、iOS の絵がモックのスクショと並べて合う
  - 替わり目と 1 巡の継ぎ目で、つかえ、ちらつき、黒いコマが出ない (実機の 16 Pro と Duo で、120 Hz の画面で見る)
  - ようこそを開いたまま 10 分置いて、本体が `.fair` を超えず、電池の減りが、同じ時間の動画の再生より目立って多くない (Xcode の Energy の計測)
  - 焼く前に、開いた Duo の縦と本の形で品が折り目に来ないこと、SE と閉じた Duo と開いた Duo の縦で品が添え書きより上に収まること (仕様書の「見本の映像」)、ふつうの文字でも卓の一行が収まらないときの 3 品を並べる組みを、モックで確かめる
- **焼き込みの道具**: `apps/ios/Scripts/film/` (Swift と AVFoundation)。`welcomeFilm` の値と素材の動画から、映像と静止画を作る。書き出したファイルに、位置や機種などのメタデータが入っていないことを、道具の最後に読み直して確かめ、入っていれば止まる。Pexels の素材を使う間は、素材の動画も、焼いた映像と静止画も、リポジトリに入れない。Pexels の規約は、色や大きさを変えただけのものを単独で配ることを禁じていて ([Pexels の規約](https://www.pexels.com/terms-of-service/) の 5)、公開のリポジトリに置くと、それに当たりうるため。焼いたものは git に入らない `apps/ios/Film/` に置き、ないとき (CI など) は、色だけの代わりの絵で組み、`nofilm` の姿で動く。`task ios:install` は、元のチェックアウトの `apps/ios/Film/` を写して組み、なければ止まる。撮り下ろしに替えたら、焼いたものをコミットする
- **音と裏**: 音の道を持たない映像にし、`AVAudioSession` に触れない (ほかのアプリの音を止めない)
- **素材のライセンス**: モックの素材は Pexels。[Pexels のライセンス](https://www.pexels.com/license/) は、商用の利用と加工を認め、表記を求めない。禁じているのは、加工しないまま売る・配ること、写った人や商標が勧めていると見せること。アプリに背景の映像として入れることは、ライセンスにも規約にも名指しでは書かれていない。規約は、組み合わせて新しい創作物になっていれば単独の配布に当たらないとするが、どこからそうなるかの線は書いていない (PM が 2026-12-22 に確かめた)。素材を何にするか (モックの素材か、撮り下ろしか) は、カルテの `impl.asks` で作り手に聞いている。焼き込みの道具は、どちらでも同じに動く

#### パターンを id で開く方法

段 0 の仕組み ([`ios.md`](../../tech/ios.md) の「パターンを id で開く方法」) に、段 1 の道を足す。`-route` は `INTERNAL` のビルドだけが受ける。パターンは、`AppModel` にメモリの中の見本を渡して開く。端末のデータベースとキーチェーン、サーバー、Google を呼ばないため、開発用のビルドの本物のログインに影響しない。ログインの操作を通す UI テストは、メモリの中のデータベースと `InMemorySecureStore`、差し替えの通信を使う。

| id                                                                                            | `-route`                                                 | 止める状態                                            |
| --------------------------------------------------------------------------------------------- | -------------------------------------------------------- | ----------------------------------------------------- |
| `welcome-default`、`welcome-drink`、`welcome-question`                                        | `/welcome?t=1800`、`?t=4600`、`?t=11200`                 | 映像と文字を、モックの時刻 `t` (ミリ秒) の姿で止める  |
| `welcome-nofilm`                                                                              | `/welcome?nofilm=1&t=11200`                              | 映像が読めない扱いで、静止画                          |
| `welcome-terms`、`welcome-privacy`                                                            | `/welcome/terms`、`/welcome/privacy`                     | カードを開いた状態                                    |
| `welcome-signing-in`                                                                          | `/welcome/signing-in`                                    | ログインしている間 (送らない。動く印は止める)         |
| `welcome-signed-out`、`-cancelled`、`-failed`、`-offline`、`-lost-connection`、`-server-down` | `/welcome/<状態>`                                        | トーストを出した状態 (映像は止まった 1 枚)            |
| `days-signed-in`                                                                              | `/signed-in`                                             | 帯の知らせを出したまま (5 秒で戻さない)               |
| `settings-default`、`account-default`                                                         | `/settings`、`/settings/account`                         | 見本のアカウント                                      |
| `account-sign-out`                                                                            | `/settings/account/sign-out`                             | ログアウトの確かめを出した状態                        |
| `account-long-email`                                                                          | `/settings/account/long-email`                           | 長いアドレスの見本                                    |
| `expired-default`、`expired-offline`、`expired-other-account`                                 | `/expired`、`/expired/offline`、`/expired/other-account` | 見本のアカウント (前と違うアカウントは、選んだほうも) |
| `update-default`、`update-direct`                                                             | `/update`、`/update/direct`                              | `channel` を `.store` と `.direct` に                 |

- `welcome-google` は撮らない。Google の本物のページで、読み込みの途中、通信の失敗、OS の確かめが混ざり、決まった姿にならないうえ、撮ると Google に送ることになるため。仕様書の「エンジニアに決めてほしいこと」が認めている「撮らずに `impl.notes` に書く」にし、実装の工程で `impl.notes` の `welcome-google` に「撮らない: Google の本物のページのため。実機の工程で確かめる」と書く。実機の工程の確かめでは、作り手の iPhone で Google のページを見てもらい、スクショは撮らない (アドレスと Google のアカウントの番号を公開のリポジトリに入れないため)
- クエリのうち、`t`、`nofilm`、`grain` (段 0) を読む。`device`、`theme`、`text` は、いまと同じく読み飛ばす。それ以外のキーは、いまと同じく止める。段 0 の道 (`/library?grain=0` など) はそのまま開け、段 0 と段 1 の両方を撮り直せることを確かめる
- 撮影では、自分で作った一時シミュレータを機種ごとに 1 台ずつ使い、撮り終えたものから消す。起動中の端末とほかの作業のアプリを保ち、古い端末のインストール情報による撮影時の待ち合わせを避けるため。
- Duo の開け閉めと向きは UI テストで切り替える。切り替え直後に XCTest が閉じた側の画面を指すことがあるため、撮影の道具が画面番号で撮り、向きと寸法を確かめる。
- `t` はモックの時刻。`welcomeFrame(t)` の姿で止める (初回のつなぎの途中も、2 巡目からの周期も、同じ計算)
- 目印のファイル (`PatternShown.txt`) は、最初の描画のあとではなく、映像の時刻の姿、カード、アラート、知らせが出そろってから書く。撮る道具は、そのあと同じ絵が続くのを待つ
- 見本のデータ (架空のアカウント 3 つ、表示するバージョン「0.1（478）」) は、モックの `apps/spec/src/mock/accounts.ts` から、共有のライブラリの新しいパッケージ `packages/fixtures` に移し、モックと iOS が同じ元を読む (`gen-ios` がアプリの `Generated/PatternFixtures.swift` に書き出す。見本は `INTERNAL` の旗の中だけで組む)。Google が見せる名前と色は、モックの Google のページの代わりにしか使わないので、iOS には書き出さない

### データの型と ID、移し替え

#### ID

| もの                                                   | 作る所         | 形                     | 理由                                                                                                                                                                                                                                                                                     |
| ------------------------------------------------------ | -------------- | ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| アカウント                                             | サーバー       | UUID v4 (乱数)         | アカウントは、`sub` が重ならないことを確かめるサーバーでしか作れない。端末で作ると、ほかの端末が先に作ったときに捨てる ID になる。作った時刻を ID から読めないよう、時刻を含まない v4 にする。1 度作ったら変えず、購入 (StoreKit 2 の `appAccountToken`) にも使う (決めてほしいことの 1) |
| ログインの試み (段 2 からは記録、写真、使い方の記録も) | 端末           | UUID v7                | 電波がなくても作れ、送り直しても重ならない ([`README.md`](../../tech/README.md) の「段 0 と段 1 で固めるもの」)                                                                                                                                                                          |
| 設定からの同意の変更などの操作 (段 9 から)             | 端末           | UUID v7                | 同じ操作の送り直しと、別の操作を見分けるため                                                                                                                                                                                                                                             |
| セッション、同意の行など                               | サーバー       | UUID v7 (時刻の順)     | 索引が時刻の順に並び、書き込みが散らない                                                                                                                                                                                                                                                 |
| 落ちたときの記録                                       | 端末とサーバー | 中身の SHA-256 (16 進) | 同じ記録を 2 度送っても 1 つにするため。サーバーは、受けた中身から計算し直す                                                                                                                                                                                                             |

UUID v7 は [RFC 9562](https://www.rfc-editor.org/rfc/rfc9562) の形で、TypeScript と Swift に自前で持つ (依存を足さない)。時刻と乱数を渡すと決まった文字列を返す共有の事例 `uuidV7` で、両方の答えをそろえる。

アカウントの ID は、StoreKit 2 の `appAccountToken` にそのまま渡せる UUID ([Apple のドキュメント](<https://developer.apple.com/documentation/storekit/product/purchaseoption/appaccounttoken(_:)>))。

#### サーバーのデータベース (Postgres)

列の型と制約は、最初の移し替え (`apps/server/migrations/0001_init.sql`) に、この形で書く。

```sql
create table accounts (
  id uuid primary key,                       -- v4, made by the server once
  created_at timestamptz not null default now(),
  consent_seq bigint not null default 0      -- the last consent_events.seq of this account
);

create table account_identities (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  provider text not null check (provider in ('google')),   -- 'apple' is added in stage 22
  subject text not null,                     -- Google's sub
  email text not null,                       -- the latest from Google; shown, and used to answer the user's inquiries; never used to tell apart
  email_verified boolean not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (provider, subject)
);
create index on account_identities (account_id);

create table legal_documents (               -- written by the deploy (migrator), never by the app
  doc text not null check (doc in ('terms', 'privacy', 'welcome_consent')),
  version text not null,
  ordinal integer not null,                  -- the order of the versions of one doc
  sha256 text not null,
  body jsonb not null,                       -- the words as packages/copy has them
  registered_at timestamptz not null default now(),
  primary key (doc, version),
  unique (doc, ordinal)
);

create table consent_bundles (               -- one welcome consent as shown: the sentence and the documents it points to
  id text primary key,                       -- 'welcome-draft-1'
  prompt_doc text not null check (prompt_doc = 'welcome_consent'),
  prompt_version text not null,
  terms_version text not null,
  privacy_version text not null,
  purposes text[] not null,                  -- {terms, privacy, photo_ai, improve}
  sha256 text not null,
  registered_at timestamptz not null default now(),
  foreign key (prompt_doc, prompt_version) references legal_documents
);

create table auth_attempts (
  id uuid primary key,                       -- v7, made on the phone
  secret_hash bytea not null,                -- SHA-256 of the secret only the phone keeps
  nonce text not null,                       -- given to Google; single use
  intent text not null check (intent in ('welcome', 'reauth')),
  expected_account_id uuid,                 -- reauth input may refer to an account lost on restore
  consent_bundle text references consent_bundles,        -- welcome only
  agreed_at timestamptz,                     -- when the button was pressed, by the phone's clock
  platform text not null check (platform in ('ios')),
  app_build integer not null,
  state text not null default 'open' check (state in ('open', 'completed', 'other_account', 'account_not_found')),
  subject text,                              -- the Google sub, once the token came
  session_id uuid,                           -- the latest session it made (a resend makes a new one)
  created_account boolean,                   -- this attempt made the account; createdNow for every resend
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,           -- created_at + 15 minutes; resends are taken until then
  check ((intent = 'welcome') = (consent_bundle is not null and agreed_at is not null)),
  check ((intent = 'reauth') = (expected_account_id is not null))
);

create table sessions (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  identity_id uuid not null references account_identities,  -- how this session signed in
  intent text not null check (intent in ('welcome', 'reauth')),
  platform text not null check (platform in ('ios')),
  app_build integer not null,
  oauth_client_id text not null,
  created_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  idle_expires_at timestamptz not null,      -- last refresh + 365 days
  revoked_at timestamptz,
  revoke_reason text check (revoke_reason in ('signout', 'reuse', 'superseded', 'operator', 'restore'))
);
create index on sessions (account_id);
create index on sessions (idle_expires_at);
create index on sessions (revoked_at) where revoked_at is not null;
alter table auth_attempts add foreign key (session_id) references sessions;
create index on auth_attempts (session_id);
create index on auth_attempts (created_at);

create table refresh_tokens (
  token_hash bytea primary key,              -- SHA-256 of the token
  session_id uuid not null references sessions,
  parent_hash bytea references refresh_tokens on delete set null,  -- the token it was exchanged from
  issued_at timestamptz not null default now(),
  used_at timestamptz,                       -- set when it is exchanged for the next one
  revoked_at timestamptz
);
create index on refresh_tokens (parent_hash);
create index on refresh_tokens (session_id);
create index on refresh_tokens (revoked_at) where revoked_at is not null;
create unique index refresh_tokens_active_child on refresh_tokens (parent_hash)
  where parent_hash is not null and used_at is null and revoked_at is null;

create table access_tokens (
  token_hash bytea primary key,
  session_id uuid not null references sessions,
  expires_at timestamptz not null
);

create index on access_tokens (session_id);
create index on access_tokens (expires_at);

create table consent_events (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  seq bigint not null,                       -- per account; the order of its consent changes
  purpose text not null check (purpose in ('terms', 'privacy', 'photo_ai', 'improve')),
  action text not null check (action in ('agree', 'withdraw', 'resume')),
  source text not null check (source in ('welcome', 'settings')),
  bundle_id text references consent_bundles,  -- welcome only
  doc text not null,
  version text not null,
  request_id uuid not null,                  -- the attempt (welcome) or the phone's operation (settings)
  device_time timestamptz not null,          -- when the button was pressed, by the phone's clock
  server_time timestamptz not null default clock_timestamp(),
  foreign key (doc, version) references legal_documents,
  unique (account_id, seq),
  unique (request_id, purpose),
  check ((source = 'welcome') = (bundle_id is not null))
);

create table remote_config (
  key text primary key,
  value jsonb not null,
  expires_at timestamptz,                    -- development overrides go back by themselves
  updated_at timestamptz not null,
  updated_by text not null
);
create table remote_config_history (
  id uuid primary key,
  key text not null,
  value jsonb not null,
  changed_at timestamptz not null,
  changed_by text not null
);

create table diagnostic_reports (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  report_hash text not null,                 -- recomputed by the server
  kind text not null check (kind in ('crash')),
  app_version text not null,
  app_build integer not null,
  os_version text not null,
  device_model text not null,
  occurred_at timestamptz not null,
  payload jsonb not null,
  received_at timestamptz not null default now(),
  unique (account_id, report_hash)
);

create index on diagnostic_reports (received_at);

create table schema_migrations (
  version text primary key,
  sha256 text not null,
  applied_at timestamptz not null default now()
);
```

- `auth_attempts.expected_account_id` は、端末から届いた ID を持つ。復元後にそのアカウントがなくても試みを作り、Google の確認後に `account_not_found` を返せるよう、外部キーを付けない。
- 外部キーに `on delete cascade` を付けない。アカウントの削除 (段 20) は、決めた手順で、表ごとに消す。段 1 では消す操作を作らない ([`data.md`](../../data.md) の「ためたものは利用者のもの」)
- 名前とプロフィールの写真の列は作らない
- `consent_events`、`account_identities`、`accounts` は、アプリのロールから消せない (下の「環境と鍵」のロール)
- 毎日の片付け (Workers の Cron Trigger、日本時間の 4 時): 期限から 1 日たったアクセストークン、作って 1 日たった試み、次の鍵も使われてから 30 日たったリフレッシュトークンと、取り消して 30 日たったリフレッシュトークン (次の鍵がまだ使われていない鍵は、答えが届かなかったときの送り直しに要るので消さない)、取り消すか切れて 30 日たったセッション (その鍵も一緒に)、365 日を過ぎた `diagnostic_reports` を消す。鍵が端末に届かなかったセッション (ログインの途中で閉じたなど) は、使われないまま 365 日で切れる

#### 端末のデータベースとキーチェーン

- SQLite を [GRDB.swift](https://github.com/groue/GRDB.swift) (MIT) で使う。ファイルは Application Support の `honome.sqlite`。ファイルの保護は、はっきり `completeUntilFirstUserAuthentication` にする (キーチェーンと同じく、ロックを解いた後なら裏でも読める)。iCloud のバックアップに含める (バックアップから戻した端末を見分けるのに使うため)。落ちたときの記録の JSON (段 0) は、いまの置き場のまま
- 段 1 の表 (移し替え `v1`):

```sql
create table install (            -- one row: this install of the app
  id integer primary key check (id = 1),
  install_id text not null,       -- UUID v4
  created_at text not null,
  first_build integer not null
);
create table auth_state (         -- one row
  id integer primary key check (id = 1),
  generation integer not null     -- +1 on every sign-in and sign-out
);
create table signed_in_account (  -- one row while signed in or expired; deleted on sign-out
  id integer primary key check (id = 1),
  account_id text not null,
  session_id text not null,
  provider text not null,         -- 'google'
  subject text not null,          -- Google's sub
  email text not null,
  signed_in_at text not null
);
create table sign_in_periods (    -- who was signed in when; the owner of a diagnostic report
  id integer primary key autoincrement,
  account_id text not null,
  started_at text not null,
  ended_at text                   -- null while signed in
);
create table app_status (         -- the last answer about this build
  id integer primary key check (id = 1),
  build integer not null,
  verdict text not null check (verdict in ('ok', 'too_old')),
  update_url text,
  checked_at text not null
);
```

- キーチェーンは `kSecClassGenericPassword`、`service = "honome.session"`、`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`、`kSecAttrSynchronizable` を付けない ([Apple のドキュメント](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly))。iCloud のキーチェーンで同期せず、バックアップからほかの端末に戻らない。項目は 2 種類
  - `session` (1 つ): アカウントの ID、セッションの ID、世代、`sub`、アドレス、アクセストークンとその期限、リフレッシュトークンを、保存形式の版 (`version: 1`) と一緒に 1 つの JSON にし、1 度に書き換える。版が付く前の形式も読める。知らない版は読めない項目として起動時に扱う
  - `revoke:<セッションの ID>`: 取り消し待ちの、そのセッションのリフレッシュトークン
- サーバーが取り消し (`session_revoked`、`session_expired`) を答えたら、`session` だけを消し、`signed_in_account` は消さない (「ログインしていたアカウント」と入り直しに使う)

#### キーチェーンとデータベースを書く順

キーチェーンの項目と SQLite は、1 度に確定できない。操作の記録 (ジャーナル) は持たず、書く順と、上の「起動のときの判断」だけで、どこで閉じても、閉じる前の画面か、ログアウトしたままの画面になるようにする。ログインの途中で閉じたときは、続きを引き継がず、閉じる前の画面を出す (仕様書の「ログインの途中でアプリを閉じたとき」)。引き継ぐ作りは、小さな個人向けのアプリでは一般的でないため。

**ログイン**

1. 試みの秘密 (32 バイトの乱数) をメモリに作り、`POST /v1/auth/attempts` を送る。秘密、Google の ID トークン、`sub`、アドレスは、メモリの中だけに持つ
2. Google のページ (下の「Google のログイン」)
3. `POST /v1/auth/google` の答えを受けたら、管理役が世代を比べ (下の「端末の鍵の管理役」)、キーチェーンの `session` を書く
4. **確定**: 1 つのトランザクションで、`signed_in_account` を書き (入り直しなら新しいセッションの ID にする)、`sign_in_periods` を開き、世代を 1 つ上げる

- 3 より前に閉じた: 鍵は端末に届いていないので、次に開くと閉じる前の画面を、トーストなしで出す。サーバーがセッションを作っていても、その鍵は使われず、365 日で切れる。もう一度押せば、新しい試みで同じアカウントに入り、アカウントは二重にできない
- 3 のあと、4 より前に閉じた: キーチェーンの `session` が `signed_in_account` と合わない (またはない) ので、起動のときの判断が、そのリフレッシュトークンを取り消し待ちに移し、閉じる前の画面を出す
- 4 で書けない (空きがないなど): 1 度だけ書き直し、だめなら、受けたリフレッシュトークンを取り消し待ちに移して `session` を消し、`welcome-failed` (入り直しならその画面のトースト)

**ログアウト** (確かめで「ログアウト」、`expired-other-account` の「ログアウト」)

1. **確定**: 1 つのトランザクションで、`signed_in_account` を消し、`sign_in_periods` を閉じ、世代を 1 つ上げる。そのあとに画面を `welcome-signed-out` にする
2. キーチェーンの `session` のリフレッシュトークンを `revoke:<セッションの ID>` に写し、`session` を消す (ログインが切れていて `session` がなければ、何もしない)
3. 裏で `POST /v1/auth/revoke` を送り、204 で `revoke:<ID>` を消す

- 1 のあと、2 を終える前に閉じた: 次の起動で、`session` だけが残っているので、起動のときの判断が 2 を済ませて `welcome` にする。ログアウトしたのにログイン済みに戻ること、ログインを延ばせる鍵が `session` に残ることはない
- 1 より前に閉じた: ログアウトの確かめを押した直後の一瞬で、ログアウトはまだ起きていない。もう一度ログアウトすればよい
- 電波がなくても、ログアウトは 1 と 2 で済む。取り消しは、別のアカウントでログインしたあとでも、開いたとき、前に戻ったとき、つながったときに送る (取り消しはセッションに付くもので、いまのアカウントの記録を送るのではないため)
- 確定後にキーチェーンの片付けが失敗したら、次の取り消しの送りのときに片付けからやり直す。ログアウトは確定した時点で成功とする。
- `install` と落ちたときの記録は消さない。落ちたときの記録の持ち主は、`sign_in_periods` で決める (下の「落ちたときの記録を送る」)

#### 移し替えの仕組み

- **サーバー**: `apps/server/migrations/NNNN_<名前>.sql` を番号の順に流す。流したものは `schema_migrations` に、ファイルの SHA-256 と一緒に記録する。移し替えの道具は `schema_migrations` を最初に用意し、トランザクション単位のアドバイザリーロックで同時起動を直列化する。この道具は Postgres に直接つなぐ。一度コミットした移し替えのファイルは書き換えない。`migrations.lock.json` (番号とハッシュの並び) と合わないとテストが落ちる。変更は「足す → 新しいコードを出す → 古い列を消す」の 3 回に分け、出ている 1 つ前のコードが、新しい形のデータベースでも動くようにする。移し替えは、開発のデータベースで流して確かめてから、本番に流す (下の「本番へ出す」)
- **端末**: GRDB の `DatabaseMigrator` に、名前を付けた移し替えを足していく。一度配った移し替えは書き換えない。`migrations.lock.json` (名前と SQL のハッシュ) と合わないとテストが落ちる。テストは、移し替えの先頭から n 個までを流し、その時点の見本の行を入れてから、あとの移し替えを流し、読めることを確かめる (n はすべて)
- **API**: 下の「API のバージョンと契約」

端末では、読めない SQLite 本体と、同じデータベースのジャーナルや WAL を同じ名前で脇に置く。脇へ移す途中で閉じたときも、次の起動で移し替えを再開する。新しい版で移し替え済みのファイルを古い版で開いたときは、ファイルを保って処理を止める。移し替え済みの版なら記録を読めるため。

#### 記録の元の層 (段 2 で表にする)

[`README.md`](../../tech/README.md) の「段 0 と段 1 で固めるもの」の元のデータを、次の形で受け取って持つことを、段 1 で決める。食事と品の組み (どの写真がどの品か) は段 2 の仕様が OK になってから決める。表と列の名前は、段 2 の技術で同期の試作の答えと一緒に決める。

| 元のデータ                      | 持ち方                                                                                                                                                                                                                                                                                                                                                             |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 撮ったままの写真                | 受け取ったバイト列をそのまま (形式、大きさ、埋め込まれた撮影時刻と位置も)。写真ごとに UUID v7、SHA-256、バイト数、形式、縦横の画素数。置き場の中の名前は 1 度決めたら使い回さない。表示用に縮めた写真は作り直せるものとして別に持つ                                                                                                                                |
| 撮った時刻と、撮った所の時差    | 時刻は UTC の瞬間 (ミリ秒) と、その所の時差 (分) の組。分かれば IANA の地域の名前も。時刻の出どころ (`capture` 撮った瞬間の端末の時計、`exif` 写真に埋め込まれた値、`file` ファイルの日時、`user` 利用者が入れた) を持つ。時差が分からない写真 (時差のない EXIF など) は、時差を空のまま持ち、空であることを出どころと一緒に持つ。端末の時刻帯で読み替えて持たない |
| 位置と精度と、どこから来たか    | 緯度、経度、水平の精度 (m)、位置を得た時刻、出どころ (`photo`、`device`、`meal`、`user`)。ないときは、ないまま                                                                                                                                                                                                                                                     |
| カメラロールに保存した写真の ID | `PHAsset` の `localIdentifier` (その端末のその写真ライブラリの中だけで効く) と、分かれば端末をまたぐ `PHCloudIdentifier`。どの端末の ID かを `install_id` で持つ                                                                                                                                                                                                   |
| 記録の仕方                      | `camera`、`library`、`noPhoto`                                                                                                                                                                                                                                                                                                                                     |
| 記録したアプリのバージョン      | 機種の OS (`ios`)、マーケティングのバージョン、ビルド番号                                                                                                                                                                                                                                                                                                          |
| 利用者が決めたこと              | 上書きせず、いつ何をしたかを足していく (同意と同じ形)。消したことも印 (tombstone) として持つ                                                                                                                                                                                                                                                                       |

- 決まった値の並び (出どころ、記録の仕方) は、知らない値が来ても捨てずに持つ (のちに値を足しても、古いアプリが壊さない)
- 元の層の行は、一度書いたら書き換えない。変えたい値は、利用者が決めたこととして別に足す
- `packages/domain` の `dayOf` は、いまも端末の時刻帯で日を決めている ([`README.md`](../../tech/README.md) の「正の実装を直す」)。撮った所の時差で決める形への修正と共有の事例を、段 2 で使い始める前に入れる

### サーバーと API

#### 置き場と作り

- 置き場は Cloudflare Workers。データベースは PlanetScale の Postgres (東京)。Workers から Postgres へは、Hyperdrive (データベースへのつなぎを束ねて近くに置く Cloudflare の仕組み) を通す。Hyperdrive の問い合わせの写し (cache) は切る (`caching.disabled = true`)。既定では読み出しを 60 秒写し持つので、ログインの判断が古い答えで動いてしまうため ([Hyperdrive のドキュメント](https://developers.cloudflare.com/hyperdrive/concepts/query-caching/))。Hyperdrive はトランザクションの間だけつなぎを貸す形なので、ロックはトランザクションの中のもの (`for update`) だけを使う
- Worker は、東京のデータベースの近くで動くよう、置き場所を指定する (Workers の Placement の地域の指定。使えなければ Smart Placement)。ログインの応答の時間と、データベースのつなぎの待ちを、開発の環境で測る (下の「実装で確かめること」)
- コードは `apps/server` (TypeScript、Node 24 と同じ構文)。形は次のとおり

```
apps/server/
  src/
    app.ts           # Hono app. Takes Deps; never touches Cloudflare bindings
    deps.ts          # Db, Clock, Random, GoogleVerifier, Config, Logger, RateLimiter
    routes/          # app.ts, auth.ts, me.ts, diagnostics.ts, health.ts, dev.ts, lab.ts
    auth/            # google.ts, attempts.ts, tokens.ts, sessions.ts
    consent/         # record.ts, bundles.ts
    db/              # client.ts (pg), migrate.ts
    errors.ts        # the outermost handler: every throw becomes a decided code
    log.ts           # the only logger; allowlisted fields
    workers.ts       # Cloudflare entry: builds Deps from env (Hyperdrive, R2, rate limit), fetch + scheduled
  migrations/        # 0001_init.sql …, migrations.lock.json
  scripts/           # verify-restore.ts, register-documents.ts
  test/
  wrangler.jsonc     # env.development, env.production. No secrets, no client IDs
packages/api/        # the contract: zod schemas, routes, error codes, remote config keys
infra/gcp/           # OpenTofu: projects' inside, jobs, monitoring, identity federation
infra/db/roles.sql   # Postgres roles and grants (pg_dump does not carry roles)
```

- `workers.ts` だけが Cloudflare に触れる。`app.ts` は Web の標準 (`Request`、`Response`、`fetch`、Web Crypto) と、渡された `Deps` だけを使う。テストは Node の上で `app.fetch(new Request(…))` を呼んで流す。Cloud Run などへ移すときは、Node の入口を 1 つ足すだけで済むようにするため (下の「移しやすくするために守る作り」)
- `wrangler.jsonc`: `compatibility_date` は実装を始める日の日付、`compatibility_flags: ["nodejs_compat"]` (Postgres の送り手 `pg` が使う)。`observability.logs.enabled = true`、`invocation_logs = false` (Cloudflare が自動で書く呼び出しの記録には、URL と要求のヘッダが入るため)。Cron Trigger は `0 19 * * *` (日本時間の 4 時。片付け) だけ。環境ごとの `DATABASE` への結び付けは、Hyperdrive の作成後に配備の設定から渡す
- 速さの制限 (Workers の Rate Limiting の結び付け): `/v1/auth/*` と `/v1/app/status` は IP ごとに 1 分 20 回、`/v1/diagnostics/*` はアカウントごとに 1 分 10 回。超えたら 429 (`rate_limited`、`Retry-After` 付き)
- 要求の本文は 1 MB まで。落ちたときの記録は 1 回 512 KB まで
- 一番外側の処理 (`errors.ts`) が、すべての例外を受け止め、決めた `code` の答えに変える。例外のメッセージ、SQL のエラーの詳しい中身 (制約に当たった値を含む)、スタックは答えに出さず、ログには `code` と道の型だけを書く。Workers の Issues に生の例外が届かないよう、例外を外へ投げ直さない
- App Attest (本物のアプリからの要求かを確かめる仕組み) は、この段では入れない。無料の枠のチームでは使えないため。公開の前に検討する。Google の ID トークンが示すのは、Google に登録したクライアントからのログインであることまでで、アプリが本物かは示さない

#### 共通のヘッダと答え

- 端末は、すべての要求に `X-HONOME-Platform: ios`、`X-HONOME-Build: <ビルド番号>`、`X-HONOME-Channel: direct | store`、`X-Request-Id: <UUID>` を付ける。サーバーは `X-Request-Id` が UUID の形でなければ振り直し、答えに返し、ログに書く
- 認証は `Authorization: Bearer <アクセストークン>`
- 時刻は、時差の付いた ISO 8601 の文字列。年は 0001〜9999、時差は UTC から最大で前後 14 時間まで受ける
- 値がないことを伝えるキーは、省かずに `null` にする (`updateUrl: null`)。あってもなくてもよいキー (省けば既定) は省く。1 つのキーに両方を許さない。書き出す Swift の型でも、`null` を `nil` として書き、省いたキーと区別する
- エラーは [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) の `application/problem+json` で、`type` は `urn:honome:error:<code>`、`title`、`status` と、拡張の `code` を入れる

| HTTP | `code`                        | いつ                                                                                              | 端末がすること                                                                                                 |
| ---- | ----------------------------- | ------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| 400  | `invalid_request`             | 形が合わない                                                                                      | ログインなら failed のトースト。ほかは開発用のビルドでだけ見せる                                               |
| 401  | `access_token_invalid`        | アクセストークンが切れた、知らない、取り消したセッションのもの                                    | 管理役で鍵を更新し、1 度だけ送り直す。更新が `session_*` を返したときだけ、入り直しを求める                    |
| 401  | `session_revoked`             | 鍵の更新で: 取り消した、使い回しを見つけた、知らない鍵                                            | `expired-default`                                                                                              |
| 401  | `session_expired`             | 鍵の更新で: 365 日使われなかった                                                                  | `expired-default`                                                                                              |
| 401  | `google_token_invalid`        | Google の ID トークンを受け付けない (`nonce` が試みと違うときも)                                  | failed のトースト                                                                                              |
| 403  | `email_not_verified`          | Google がメールアドレスを確かめていない                                                           | failed のトースト                                                                                              |
| 403  | `entitlement_required`        | 有料の入口で断った (段 1 では開発の環境でだけ起きる)                                              | 段 23 で決める。段 1 は開発用の画面に出すだけ                                                                  |
| 403  | `client_too_old`              | ビルド番号が最低より小さい。拡張に `minBuild` と `updateUrl`                                      | `update-*`。答えを `app_status` に覚える                                                                       |
| 404  | `attempt_unknown`             | 試みがない、試みの秘密が合わない                                                                  | failed のトースト。次は新しい試み                                                                              |
| 404  | `account_not_found`           | 入り直しで、覚えたアカウントがサーバーにない (データベースを戻した時点よりあとに作ったアカウント) | ログアウトと同じ手順で覚えたアカウントを消し、`welcome-default` (下の「戻した時点よりあとに作ったアカウント」) |
| 409  | `other_account`               | 入り直しで、前と違う Google のアカウント。拡張に `chosenEmail`                                    | `expired-other-account`                                                                                        |
| 409  | `request_mismatch`            | 同じ試みや操作の ID で、中身が違う (違う `sub` など)                                              | failed のトースト。次は新しい試み                                                                              |
| 410  | `attempt_expired`             | 試みの期限 (作ってから 15 分) を過ぎた。答えが届かなかった送り直しも、15 分まで                   | failed のトースト。次は新しい試み                                                                              |
| 422  | `unknown_document`            | 同意のまとまりを、サーバーが知らない                                                              | failed のトースト                                                                                              |
| 429  | `rate_limited`                | 速さの制限                                                                                        | ログインなら server-down のトースト。ほかは `Retry-After` のあとの機会に                                       |
| 5xx  | `server_error`、`unavailable` | サーバーの不具合、データベースにつながらない                                                      | ログインなら server-down のトースト。ほかは黙って次の機会に                                                    |

- トーストは、ようこそからならようこそに、ログインが切れた・前と違うアカウントからの入り直しなら、その画面に出す。入り直しの画面のアドレスはそのまま
- 待つ上限: ログイン (`/v1/auth/attempts`、`/v1/auth/google`) は 15 秒、`/v1/app/status` は 10 秒、ほかは 30 秒。超えたら server-down のトースト (ログインのとき)。通常の Worker は要求全体を 12 秒、`/v1/app/status` を 8 秒で打ち切り、503 `unavailable` を返す。DB 接続が切れるか応答の期限を超えたら接続を捨てる。コミット中に切れた場合は成否が不明なので、ログインの試みを使った送り直しで処理を確かめる
- 電波の読み分け: `URLError` の `.notConnectedToInternet`、`.networkConnectionLost`、`.dataNotAllowed`、`.internationalRoamingOff` は「切れた」。`.timedOut`、`.cannotConnectToHost`、`.cannotFindHost`、`.secureConnectionFailed`、`.badServerResponse` は「サーバーにつながらない」。ただし `NWPathMonitor` が「つながっていない」と言うときは、どれも「切れた」にする。この読み分けは共有の事例 `signInOutcome` で決める (下の「テスト」)

#### API

| 道                              | 認証           | 何をするか                                                                                                                                                          |
| ------------------------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `GET /v1/health`                | なし           | データベースに `select 1` を送り、`{ "ok": true }`。外からの見張りが使う                                                                                            |
| `GET /v1/app/status`            | なし           | このビルドが使えるか。ログインの前でも確かめられる。設定を写し持たずに読む                                                                                          |
| `POST /v1/auth/attempts`        | なし           | ログインの試みを作り、`nonce` を返す                                                                                                                                |
| `POST /v1/auth/google`          | 試みの秘密     | Google の ID トークンを受け、アカウントを作るか見つけ、HONOME の鍵を出す                                                                                            |
| `POST /v1/auth/refresh`         | なし           | リフレッシュトークンを、新しい組に替える                                                                                                                            |
| `POST /v1/auth/revoke`          | なし           | リフレッシュトークンで、そのセッションを取り消す。いつも 204                                                                                                        |
| `GET /v1/me`                    | アクセス       | アカウントの ID、アドレス、セッションの ID、使える機能                                                                                                              |
| `POST /v1/diagnostics/reports`  | アクセス       | 落ちたときの記録を受ける                                                                                                                                            |
| `/v1/dev/config/*`              | 開発の管理の鍵 | 開発の環境だけ。設定 (最低のビルド番号、有料の入口) を書き換える。ログインにも最低のビルド番号にも寄らない (下の「最低のビルド番号」)。本番では道そのものを足さない |
| ほかの `/v1/dev/*`、`/v1/lab/*` | アクセス       | 開発の環境だけ (下の「開発用のビルドの画面」「同期と写真の置き場の試作」)。本番では道そのものを足さない。最低のビルド番号の確かめの外に置く                         |

`/v1/health`、`/v1/app/status`、`/v1/dev/*` のほかは、最低のビルド番号より小さいビルドに 403 `client_too_old` を返す。

`GET /v1/app/status`

```json
{ "client": "ok", "minBuild": 470, "updateUrl": null }
```

`client` は `ok` か `too_old`。`updateUrl` は App Store の HONOME のページで、App Store に出すまでは `null`。

`POST /v1/auth/attempts`

```json
{
  "attemptId": "0193f2c4-…",
  "secretHash": "q8Z…",
  "intent": "welcome",
  "consent": {
    "bundle": "welcome-draft-1",
    "agreedAt": "2026-12-21T08:20:00+09:00"
  }
}
```

- `secretHash` は試みの秘密 (端末が作る 32 バイト) の SHA-256 の base64url。秘密そのものは、`POST /v1/auth/google` のときにだけ送る。答えが届かなかった送り直しを、同じ端末からのものと確かめるため
- `intent` が `reauth` のときは、`expectedAccountId` に覚えたアカウントの ID を入れ、`consent` は送らない (ログインが切れたからの入り直しは同意の文を出さないため)
- 200 の答えは `{ "nonce": "Q2x…", "expiresAt": "…" }`。同じ `attemptId` と同じ `secretHash` の送り直しには、同じ `nonce` を返す。同じ `attemptId` で中身が違えば 409 `request_mismatch`

`POST /v1/auth/google`

```json
{ "attemptId": "0193f2c4-…", "attemptSecret": "kP3…", "idToken": "eyJ…" }
```

200 の答え

```json
{
  "account": {
    "id": "6f1c…",
    "email": "someone@example.com",
    "createdNow": true
  },
  "session": {
    "id": "0193f2c5-…",
    "accessToken": "hnm_at_…",
    "accessTokenExpiresAt": "2026-12-21T09:20:00+09:00",
    "refreshToken": "hnm_rt_…"
  }
}
```

- 409 `other_account` の答えには、拡張の `chosenEmail` を入れる。サーバーは、試みに `other_account` と `sub` を書くほかは、何も書かない
- 404 `account_not_found` も、試みに `account_not_found` と `sub` を書くほかは、何も書かない (アカウントを作らない。新しく作るのは、ようこそから入ったときだけ)

`POST /v1/auth/refresh` は `{ "refreshToken": "hnm_rt_…" }` を受け、200 で `session` と同じ形を返す。`POST /v1/auth/revoke` は `{ "refreshTokens": ["hnm_rt_…"] }` を受ける (送れていなかった分をまとめて送れるように並びにする)。

`GET /v1/me`

```json
{
  "account": { "id": "6f1c…", "email": "someone@example.com" },
  "session": { "id": "0193f2c5-…" },
  "features": { "premium": true }
}
```

`features` は、サーバーが答える「使えるか」。段 1 では、有料の入口が閉じている (`paid_gate.enabled = false`) ので、いつも `true`。

#### Google のログイン (端末)

GoogleSignIn の SDK は使わず、`ASWebAuthenticationSession` で OpenID Connect を自前で組む。SDK は、こちらが求めなくても `email` と `profile` を付けて求めるので ([SDK のコード](https://github.com/google/GoogleSignIn-iOS/blob/main/GoogleSignIn/Sources/GIDScopes.m))、仕様の「求めるのは `openid` と `email` だけ」を守れないため。作りは、ネイティブのアプリの OAuth の決まり ([RFC 8252](https://www.rfc-editor.org/rfc/rfc8252)) に沿う。Google の手引きはデスクトップとモバイルを一緒に書いているので、iOS の実機で通ることを、実装の最初に確かめてから採る (下の「実装の順」の 1)。

1. ボタンを押したら、`NWPathMonitor` がつながっていないと言えば、Google のページを開かずに offline のトーストを出す
2. 管理役が試みを始める (上の「キーチェーンとデータベースを書く順」の 1)。`POST /v1/auth/attempts` が切れたら offline、時間切れや 5xx なら server-down のトーストで、Google のページは開かない
3. `state` (32 バイトの乱数)、`code_verifier` (32 バイトを base64url。43 字) を作り、`code_challenge` を S256 で作る ([RFC 7636](https://www.rfc-editor.org/rfc/rfc7636))。`nonce` はサーバーの返したもの
4. `https://accounts.google.com/o/oauth2/v2/auth` を開く。引数は `client_id` (iOS のクライアント ID)、`redirect_uri` (`com.googleusercontent.apps.<クライアント ID の頭>:/oauth2redirect`)、`response_type=code`、`scope=openid email`、`state`、`nonce`、`code_challenge`、`code_challenge_method=S256`。ようこそからと「アカウントを選び直す」は `prompt=select_account`。入り直しと「前のアカウントを選び直す」は `login_hint=<覚えた sub>` で、`prompt` は付けない ([Google の OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect))
5. `ASWebAuthenticationSession` は、`Callback.customScheme(<逆さのクライアント ID>)` で受ける。`prefersEphemeralWebBrowserSession = false` (Safari の Google のログインを分け合う形。モックのとおり OS の確かめが出る)。分け合わない形にすると、毎回 Google のパスワードを打つことになるので取らない。この形では、戻りの URL を OS がこのセッションに直接渡すので、Info.plist に URL のスキームを登録しない
   - 表示元の窓 (`presentationContextProvider`) は、いま前にある窓を渡す。始められない (`start()` が `false`)、戻りの URL の形が違う、`state` が違う、1 つのセッションから 2 度戻る、は、どれも failed のトーストにし、2 度目の戻りは捨てる
   - 同時に 2 つのセッションを開かない。開いている間はボタンを押せなくする
6. 戻りで `state` を確かめる。`ASWebAuthenticationSessionError.canceledLogin` と、戻りの `error=access_denied` (Google の同意の画面で断った) は cancelled。ほかの `error` は failed
7. `https://oauth2.googleapis.com/token` に、`code`、`client_id`、`redirect_uri`、`code_verifier`、`grant_type=authorization_code` を送る (iOS のクライアントには秘密の鍵がない)。認可コードは 1 度しか使えないので、ここで切れたら送り直さない ([RFC 6749 4.1.2](https://www.rfc-editor.org/rfc/rfc6749#section-4.1.2))。答えのうち、ID トークンだけを使い、Google のアクセストークンはその場で捨てる。Google のリフレッシュトークンは求めない
8. ID トークンの中身を読み (署名の確かめはサーバーがする)、`nonce` が試みのもの、`aud` が自分のクライアント ID、`exp` を確かめる。ID トークン、`sub`、`email` は、メモリの中だけに持つ
9. 入り直しなら、`sub` を覚えた `subject` と比べ、違えば送らずに `expired-other-account` を出し、ID トークンを捨てる。サーバーも試みの `expectedAccountId` で同じことを確かめる
10. `POST /v1/auth/google` を送る。成功したら、上の「キーチェーンとデータベースを書く順」の 3 と 4 で書き、`tabs(notice:)` にする (`createdNow` なら「作成しました」)

**うまくいかなかったあとの道**

| 止まった所                                                  | 「もう一度試す」                                                                                                                                                                                                                             | キャンセルしたときの戻り先                                                        |
| ----------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| 10 で切れた、サーバーが答えない (ID トークンがメモリにある) | ID トークンの期限が 2 分より先で、試みを作ってから 15 分のうちなら、同じ試みで 10 だけを送り直す (サーバーが済ませていれば、同じアカウントの新しいセッションが返る)。そうでなければ新しい試みで、選んだ `sub` を `login_hint` にして開き直す | -                                                                                 |
| 7 で切れた (選んだアカウントがまだ分からない)               | 新しい試みで、`prompt=select_account` で開き直す (選んだアカウントを確かめられないため。下の「前の決めごととのずれ」の 8)                                                                                                                    | -                                                                                 |
| アプリを閉じた                                              | 持ち越さない。次に開くと、閉じる前の画面をトーストなしで出す (上の「キーチェーンとデータベースを書く順」)                                                                                                                                    | -                                                                                 |
| ようこそ                                                    | -                                                                                                                                                                                                                                            | ようこそ (cancelled のトースト)                                                   |
| 入り直し (ログインが切れた)                                 | -                                                                                                                                                                                                                                            | ログインが切れた (cancelled のトースト)                                           |
| `expired-other-account` から「前のアカウントを選び直す」    | -                                                                                                                                                                                                                                            | `expired-other-account` のまま                                                    |
| トーストから「アカウントを選び直す」                        | -                                                                                                                                                                                                                                            | 選び直す前の画面 (トーストと「もう一度試す」のまま。前の試みと ID トークンも保つ) |

- 新しい試みが必要なときは、前の ID トークンを送り直さず、選んだアカウントの `sub` を保つ。新しい試みを作る要求が失敗しても、次の「もう一度試す」で同じ `login_hint` を使う。
- `login_hint` は、Google の説明では、アカウントを選ぶページを飛ばすことがある。前のアカウントに入れない人が、ほかのアカウントを選べずに止まらないかを、実装の最初に実機で確かめる。止まるなら、入り直しでも `prompt=select_account` を付け、`login_hint` は前のアカウントを上に出すためだけに使う。どちらでも、前と違うアカウントならアカウントを作らず `expired-other-account` を出す
- ログインの最中に Duo を開け閉めして OS のシートが閉じたら、利用者のキャンセルと見分けられる知らせが OS から来ないかぎり、cancelled として扱う (勝手に開き直さない)。見分けられるかは実機で確かめる

#### Google の ID トークンを確かめる (サーバー)

- [jose](https://github.com/panva/jose) で、`https://www.googleapis.com/oauth2/v3/certs` の公開鍵 (取ったものを isolate の中で写し持ち、知らない `kid` が来たら 1 度だけ取り直す。同じ isolate では、未知の鍵による取り直しが成功してから 30 秒間あける) で署名を確かめる。鍵の一覧から RS256 の署名の確かめに使える鍵を選ぶ。作りは [Google のバックエンドの手引き](https://developers.google.com/identity/sign-in/ios/backend-auth) に沿う
- 確かめること
  - 署名の方式は `RS256` だけ
  - `iss` が `https://accounts.google.com` か `accounts.google.com`
  - `aud` が、この環境で受けるクライアント ID (`GOOGLE_CLIENT_IDS`) のどれか。`azp` があれば、`aud` と同じ
  - `exp` が今より先 (60 秒のずれまで)、`iat` が今より先でない (60 秒のずれまで)、`iat` が 15 分より前でない (試みの期限と同じ)
  - `sub`、`email`、`email_verified`、`nonce` がそろっている。`email_verified` が `true`
  - `nonce` が、試みの `nonce` と同じ
- 中身のうち、読むのは上の項目だけ。zod で知らないキーを落としてから使う。`openid email` だけを求めれば、名前と写真は入らない見込み (Google は `profile` を求めたときに入れる)。開発の環境で、届いたキーの名前だけ (値は書かない) を一度確かめる
- 公開鍵を取れないときは 503 (`unavailable`)。端末は server-down のトースト
- 受けるクライアントは、環境ごとの表で持つ。表の ID は、コミットせず、出すときに GitHub の環境の変数から入れる

| 環境 | アプリ (Bundle ID)                           | Google のクライアント                   | 受け始め         | 受けるのをやめるとき                               |
| ---- | -------------------------------------------- | --------------------------------------- | ---------------- | -------------------------------------------------- |
| 本番 | 毎日使うアプリ (無料の枠の仮の ID)           | 本番のプロジェクトの iOS のクライアント | 段 1             | その Bundle ID のビルドを `min_build` で止めたあと |
| 本番 | 毎日使うアプリ (有料の個人のチームの仮の ID) | 同じプロジェクトに足すクライアント      | 段 2 の申し込み  | 同上                                               |
| 本番 | 法人のチームの本番の ID                      | 法人へ移すときに足すクライアント        | 法人へ移したとき | -                                                  |
| 開発 | 開発用のビルド (`.dev`)                      | 開発のプロジェクトの iOS のクライアント | 段 1             | -                                                  |

- 本番と開発のクライアント ID の並びは重ならない。本番の ID トークンを開発のサーバーが、開発の ID トークンを本番のサーバーが断ることを、テストで確かめる
- 開発の環境だけ、テストの鍵で署名した ID トークン (発行元 `https://test.honome.invalid`) も受け、CI と開発の Worker での確かめに使う。本番のコードは、この発行元を受ける処理を通らない (環境で分けた別の確かめ手にし、本番では足さない)

#### ログインの試みと、ログインの処理 (サーバー)

**試みを作る** (`POST /v1/auth/attempts`): 32 バイトの乱数で `nonce` を作り、試みを `open` で書く (期限は 15 分)。試みは、目的 (`intent`)、入り直しの相手 (`expectedAccountId`)、同意のまとまりと押した時刻に結び付く。

**ログインの処理** (`POST /v1/auth/google`): ID トークンの署名と中身を確かめてから、1 つのトランザクションで次を行う。ロックは、試みの行 → アカウントの行、の順にだけ取り、行き違いの待ち合い (deadlock) を作らない。

1. 試みの行を `select … for update` で取る。ない、秘密の SHA-256 が合わない → 404 `attempt_unknown`。作ってから 15 分を過ぎた → 410 `attempt_expired` (答えが届かなかった送り直しも)
2. ID トークンの `nonce` が試みの `nonce` と違う → 401 `google_token_invalid`
3. 試みがもう閉じている (答えが届かなかった送り直し、または同時に届いた 2 本目)
   - `sub` が試みの `sub` と違う → 409 `request_mismatch`
   - `other_account` → 同じ 409 `other_account` を返す
   - `account_not_found` → 同じ 404 `account_not_found` を返す
   - `completed` → 試みが前に作ったセッションを取り消し (`superseded`)、同じアカウントに新しいセッションを作って鍵を出す。アカウントと同意は足さない。`createdNow` は試みの `created_account`。試みの `session_id` を新しいセッションにして確定する
4. `intent = reauth`: `expectedAccountId` のアカウントと、そのログインの手段を探す。ない (データベースを戻した時点よりあとに作ったアカウント) → 試みに `account_not_found` と `sub` を書いて確定し、404 `account_not_found`。あって、その `sub` が ID トークンの `sub` と違う → 試みに `other_account` と `sub` を書いて確定し、409 `other_account`。入り直しの判断は、送り直しの扱いより先 (3 で閉じていない試みだけがここに来る)
5. `intent = welcome`: `(google, sub)` の行を探す。なければ、アカウントとログインの手段を作る。2 台から同じ `sub` で同時に作ると、あとのほうが `unique (provider, subject)` に当たるので、トランザクションごとやり直し、2 度目は先に作られた行を見つける (やり直しで書いたものはすべて巻き戻るので、使われないアカウントの行はできない)。`createdNow` は、このトランザクションで作ったときだけ `true`
6. `intent = welcome`: アカウントの行を `for update` で取り、同意のまとまりから 4 件を、`seq` を 1 つずつ上げて足し (`request_id` は試みの ID、`device_time` は試みの押した時刻)
7. アドレスが変わっていれば、`email` と `updated_at` を新しくする
8. セッションを作り (ログインの手段を結ぶ)、鍵を出す
9. 試みに `created_account` と `session_id` を書き、`completed` にして確定する

- 同じ試みの 2 本が同時に届いても、1 の行のロックで順になり、2 本目は 3 で新しいセッションを受け、1 本目のセッションは取り消される。端末は 1 本ずつしか送らないので、ふだんは起きない
- 2 台から同時に、ようこそから同じ `sub` で入ると、アカウント 1 件、セッション 2 件、同意 8 件になる。同じ試みの送り直しは、アカウント 1 件、同意 4 件のまま、生きているセッションは 1 件

#### HONOME の鍵

| 鍵                   | 形                                               | 長さ                                                    | 持つ所                                      |
| -------------------- | ------------------------------------------------ | ------------------------------------------------------- | ------------------------------------------- |
| アクセストークン     | `hnm_at_` に 32 バイトの乱数の base64url (43 字) | 1 時間                                                  | 端末のキーチェーン。サーバーは SHA-256 だけ |
| リフレッシュトークン | `hnm_rt_` に 32 バイトの乱数の base64url         | 使うたびに替わる。セッションは最後に更新してから 365 日 | 同上                                        |

- 署名付きの鍵 (JWT) にしない。取り消しをすぐ効かせたいのと、どの要求でもデータベースを 1 度引くのは軽いため
- **アクセストークンが通らないとき**: 期限切れ、知らない鍵、取り消したセッションの鍵は、どれも 401 `access_token_invalid` にする。端末の時計がずれた、通信が遅れた、だけでログインを切らないため。端末は更新を 1 度試し、更新が `session_revoked` か `session_expired` を返したときだけ入り直しを求める
- **更新** (`POST /v1/auth/refresh`): 端末は、アクセストークンの期限の 5 分前から、または 401 `access_token_invalid` で、管理役から送る。答えが届かなければ、同じリフレッシュトークンのまま、次の機会に送り直す。サーバーは 1 つのトランザクションで次を行う。形は、使うたびに替えて使い回しを見つける、ふつうの形 ([OAuth 2.0 のセキュリティの手引き 4.14](https://www.rfc-editor.org/rfc/rfc9700#section-4.14)) に、前の鍵の猶予を足したもの
  1. 鍵のハッシュで行を探し、そのセッションの行を `for update` で取る。ない → 401 `session_revoked`。セッションが取り消された → 401 `session_revoked`。365 日を過ぎた → 401 `session_expired`
  2. 鍵がまだ使われていない → 使った印を付け、この鍵を親にした次の鍵と、アクセストークンを出す。セッションの `last_used_at` と `idle_expires_at` (365 日先) を新しくする
  3. 鍵が使われていて、その次の鍵がまだ使われておらず、取り消されてもいない (答えが届かなかった送り直し) → その次の鍵を取り消し、この鍵を親にした新しい次の鍵と、アクセストークンを出す (猶予)
  4. ほか (鍵が取り消されている、次の鍵がもう使われた) → 使い回しとして、セッションとその鍵をすべて取り消し (`reuse`)、401 `session_revoked`
- 猶予を時間で区切らない (Auth0 や Okta の、決めた短い間だけ前の鍵を通す形にしない) のは、答えが届かなかったあとの送り直しが、電波が戻ってから何分、何時間あとになることもあり、時間で区切ると、その間にログアウトされるため。次の鍵が使われていない間だけ前の鍵を通す形は、Supabase の Auth と同じ考え方 ([Supabase のセッション](https://supabase.com/docs/guides/auth/sessions)。Supabase は、いまの鍵の親が来たら、いまの鍵を返す)。こちらは鍵のハッシュしか持たないので、同じ鍵を返さずに、新しい鍵に替える。盗まれた鍵が先に使われても、本物の端末が前の鍵か取り消された鍵を送った時点で、4 に当たってセッションが取り消される
- 更新の答えを受けた端末は、新しい組を、キーチェーンの `session` に 1 度に書く。書く前に落ちたら、次に前の鍵で送り直し、3 で新しい組を受ける
- **365 日を延ばす操作**: 鍵の更新だけ。アクセストークンの要求では書き込まない (書き込みを減らすため)。使っている間は 1 時間ごとに更新が走るので、ふだん使っている間は切れない (仕様書の「時間」)。365 日にしたのは、記録帳を何か月も開かずに戻ってくる人がいるのと、鍵がこの端末だけのキーチェーンにあり、盗まれる道が狭いため
- **取り消し** (`POST /v1/auth/revoke`): リフレッシュトークンのハッシュでセッションを探し、取り消し (`signout`)、そのセッションの鍵をすべて使えなくする。そのセッションの、前の鍵や取り消した鍵で来ても、同じく取り消す (更新の答えが届かないままログアウトしたときに、手元の鍵が 1 つ前のものでも取り消せるようにするため)。知らない鍵も、もう取り消したものも、204 を返す ([RFC 7009](https://www.rfc-editor.org/rfc/rfc7009))

#### 端末の鍵の管理役

- `HONOMEAccount` の `SessionManager` (actor) が、ログイン、更新、取り消し、ログアウトを 1 つにまとめて受け持つ。いまの持ち主を `SessionTicket` (アカウントの ID、セッションの ID、世代) で持つ
- サーバーへの要求は、送る時の `SessionTicket` を持って出る。答えを当てる直前に、いまの `SessionTicket` と比べ、違えば捨てる。`/v1/me`、401 の扱い、帯の知らせ、落ちたときの記録の送りにも当てる。段 2 で写真と記録を送る道にも、同じ決まりを当てる
- 捨てた答えが、前のセッションの新しい鍵 (更新の成功、ログインの成功) なら、答えの中のリフレッシュトークンを取り消し待ちに移す。取り消しの答え (`session_*`) なら、いまのセッションの鍵には触れない
- 更新は 1 本にまとめ、同時に 2 本送らない。ログアウトとログインは、進行中の更新を待たずに世代を上げ、更新の答えは上の比べで捨てる
- テストでは、A の `/v1/me`、更新、ログインの答えを止めておき、ログアウトして B でログインしたあとに、成功と失敗をそれぞれ返し、B の鍵、表示、送り箱が変わらないことを確かめる

#### 同意

- **まとまり**: `packages/copy` に `legalVersions` を足し、`terms`、`privacy`、`welcome_consent` (ようこその同意の文) にバージョンの名前 (いまは `draft-1`) を付ける。ようこそで見せる組 (同意の文のバージョン、利用規約のバージョン、プライバシーポリシーのバージョン、4 つの使い道) を、同意のまとまり (`welcome-draft-1`) として `packages/copy` に持つ。`packages/copy/legal.lock.json` に、バージョンごとの文の SHA-256 を持ち、文を変えたのにバージョンを上げていなければテストが落ちる。正式な最初のバージョン (段 18) では `1` にする
- 本番へ出すとき、`migrator` のロールで、`packages/copy` の文書とまとまりを `legal_documents` と `consent_bundles` に足す (アプリのロールは足せない)。同じバージョンで文が違えば、出すのを止める
- 端末は、ようこそでは、まとまりの ID と押した時刻だけを送る。サーバーは、まとまりから 4 件を作るので、欠ける、重なる、利用規約にプライバシーポリシーのバージョンを指す、別の時期の文書を組む、は起きない。知らないまとまりは 422 `unknown_document`
- **順**: 同意の変わった順は、アカウントごとの `seq` で決める (アカウントの行をロックして 1 つずつ上げる)。`server_time` は、受けた時刻を見るために持つ (`now()` はトランザクションの始まりの時刻なので、順には使わない)。`device_time` は、押した時点を見るために持つ
- **送り直し**: ようこその同意は試みに結び付くので、送り直しても増えず、押した時刻は最初に押したときのまま。入り直し (`reauth`) は同意を足さない。設定からの変更 (段 9、段 20) は、端末の操作 ID (`request_id`) で 1 つにし、同じ ID で中身が違えば 409 `request_mismatch`
- **効いている同意** (共有の事例 `effectiveConsent`): 2 つを分けて決める
  - 使ってよいか: 使い道ごとに、設定からの `withdraw` と `resume` があれば、`seq` が最後のものが決める。なければ、ようこその `agree` があれば使ってよい。ようこそから入り直したときの `agree` は足すが、止めた使い道を戻さない (仕様書の「記録にためるもの」)
  - どのバージョンまで確かめたか: 使い道ごとに、`agree` と `resume` のうち、文書の `ordinal` がいちばん大きいもの。古いアプリから入り直して古いまとまりで足しても、下がらない
- 止める画面は段 9 (写真の AI) と段 20 なので、段 1 ではサーバーのテストで確かめる。同意を聞き直す画面 (正式な最初のバージョンのとき) は段 18 で作る

#### 最低のビルド番号

- 比べるのはビルド番号 (`CFBundleVersion`。main のコミットの数で、増えるだけ)。マーケティングのバージョン (0.1) は比べない
- 最低は、機種の OS ごとに 1 つ (`min_build.ios`)。配り方 (App Store、TestFlight、直接入れた) と Bundle ID では分けない。ビルド番号が同じなら同じコードで、古いものはどの配り方でも古いため。配り方は、古いバージョンの画面にボタンを出すかだけを決める
- App Store 用の要求を扱うサーバーは `UPDATE_URL` に App Store の HTTPS の案内先を持つ。設定が足りなければその要求を設定不備として止める。端末は有効な案内先があるときに操作を表示する。
- 配り方は、ビルドのときに決める (`HONOME_DISTRIBUTION` を xcconfig に置き、Info.plist の `HONOMEDistribution` に入れる。`task ios:install` は `direct`、App Store に上げるときは `store`)。TestFlight を App Store と分けるときは、`AppTransaction` の環境で見分ける (TestFlight を始める前に作る。仕様書)
- サーバーは、上の「API」の道で、`X-HONOME-Build` が最低より小さければ 403 `client_too_old` を返す (426 は通信の決まりを替えるための番号で、使わない。[RFC 9110 15.5.22](https://www.rfc-editor.org/rfc/rfc9110#section-15.5.22))。`/v1/app/status` は設定を写し持たずに読むので、最低を下げたら、次に確かめたときに `ok` に戻る。ほかの道の確かめは、設定を isolate の中で 60 秒写し持つ
- 端末は、開いたときと前に戻ったとき (App Store から戻ったときも) に `/v1/app/status` を送る。`too_old` を、そのときのビルド番号と一緒に `app_status` に覚え、電波がなくても古いバージョンの画面を出す。アップデートしてビルド番号が変わったら、覚えた答えは効かない
- **長く持つ道**: `/v1/app/status` と、古いビルドに `client_too_old` を返す答えは、`/v1` のほかの道を消したあとも消さずに置く。長く開かなかった古いアプリが、どの道を呼んでも更新の案内を受け取れるようにするため。API を壊す変更が要るときは `/v2` を足し、`/v1` しか話さないビルドを `min_build` で止めてから、`/v1` の中身を消す
- **切り替え方 (本番)**: `remote_config` の `min_build.ios` を書き換える。GitHub の `prod-config` のワークフローを、作り手が承認したときだけ動かす (下の「環境と鍵」)。書き換えは `remote_config_history` に、だれがいつ何にしたかと一緒に足す
- **切り替え方 (開発)**: 開発用の画面から `/v1/dev/config/min_build.ios` で書き換える。この道は、ログインの鍵ではなく、開発の環境だけの管理の鍵 (`DEV_ADMIN_TOKEN`。開発用のビルドの `Local.xcconfig` と、Mac の `.dev.vars` に置く) で通し、最低のビルド番号の確かめの外に置く。ようこそ (ログインの前) でも、古いバージョンの画面の上でも戻せるようにするため。開発の書き換えは設定名に `development:` を付けた行に保存する。期限 (15 分) が過ぎるか、`null` で解除すると、もとの設定値へ戻る。開発用の画面は、段 0 のアイコンの長押しから、古いバージョンの画面の上にも開ける。手元からは `task server:dev-config -- min_build.ios <値>` でも戻せる
- **App Store の画面の確かめ**: 開発の環境の `updateUrl` には、App Store を開く仮の URL を入れ、ボタンで App Store が開くことまでを開発で確かめる。HONOME のページが開くことは、App Store に出したあとに確かめる

#### 有料の入口

- **端末**: `HONOMEAccount` の `Entitlements.isAvailable(_ feature: Feature) -> Bool` を、機能を使えるかを答える唯一の入口にし、段 1 ではいつも `true` を返す。画面に有料かどうかを書き込まない
- **サーバー**: `requireFeature("premium")` の中間処理を置く。`remote_config` の `paid_gate.enabled` が `false` なら通す。`true` なら、権利がないので 403 `entitlement_required`。権利の表は段 23 で作る (いま型を決めない)
- 開発の環境で `paid_gate.enabled` を `true` にし、`GET /v1/dev/gated` が断ることを確かめる
- `appAccountToken`: アカウントの ID から `Product.PurchaseOption.appAccountToken(_:)` を作れることを、端末の単体テストで確かめる

#### API のバージョンと契約 (`packages/api`)

- 要求と答えの形、エラーの `code`、`remote_config` の鍵と値の形を、`packages/api` に [zod](https://zod.dev) で書き、これを正にする。サーバーはこれで受けた本文を確かめる
- `gen-ios` が、zod の `z.toJSONSchema()` で出した JSON Schema を読み、`HONOMEAPI/Generated/` に Swift の `Codable` の型を書き出す。扱う形は、オブジェクト、文字列、整数、真偽、UUID、日時、並び、省けるキー、`null` にできる値、決まった値の並び (知らない値は `.unknown(String)` で受ける) に絞り、それ以外が出てきたら書き出しを止める。ずれは `task gen:ios:check` で見つける
- `packages/api` と `packages/fixtures` を、`gen-ios` の読む元、pnpm の workspace、`task typecheck` と `task test`、CI の変更の検査 (書き出しのずれ) に加える
- 決まり: `/v1` の中では、足すだけにする。端末は知らないキーを無視し、知らない値を `.unknown` で受ける。キーを消す、型を変える、意味を変えるときは `/v2`
- 通信の見本 (`packages/api/examples/<道>.json`) は、共有の事例 (`cases/`) とは分ける。共有の事例の読み手は、すべての `cases/*.json` を決まった形で読むため。見本は、TypeScript では zod で、Swift では書き出した型で読む、専用のテストで確かめる
- **配ったアプリとの互換**: `task ios:install` で配るたび、そのときの JSON Schema と見本を、形が前と変わっていれば `packages/api/released/<ビルド番号>/` に写してコミットする。サーバーのテストは、新しいサーバーの答えが、まだ止めていないすべての配ったビルドの形で読めること、配ったビルドの要求の見本を新しいサーバーが受けることを確かめる

#### 落ちたときの記録を送る

- **送る種類**: 段 1 では、落ちた記録 (crash) だけを送る。固まった、CPU、書き込み、起動の遅れ、メモリの例外、知らない種類の記録は、端末に置いて開発用の画面で見るだけにする。仮のプライバシーポリシーの「アプリが落ちたときの記録」を超えないため。ほかの種類を送るときは、先に仮のプライバシーポリシーを書き足す
- **持ち主**: 端末の `sign_in_periods` (いつ、どのアカウントでログインしていたか) と、記録の発生した時刻で決める。時刻は、記録が持つ時刻を使い、なければ記録の期間の始めと終わりを使う
  - ある 1 つのアカウントのログインの期間に入る → そのアカウントで送る。そのアカウントでログインしている間だけ送る
  - どの期間にも入らず、その時刻がこのインストールの最初のログインより前 → 仕様書の例外 (ログインの前に落ちた分) として、最初にログインして同意をもらったアカウントで送る
  - 期間をまたぐ、ほかのアカウントを使ったあとのログインしていない間に起きた → 送らずに置く。50 件を超えたら古いものから捨てる
- **いつ**: ログインしていて、電波があるときに、開いたとき、前に戻ったとき、記録を保存し終えたとき、ログインと同意を済ませたときに送る。送りも管理役の `SessionTicket` の比べを通す
- **中身**: MetricKit の記録 (`DiagnosticReport`) から、次だけを取り出す (許す項目を並べる形。知らない項目は送らない)。機種 (例 `iPhone17,1`)、iOS のバージョン、アプリのバージョンとビルド番号、落ちた時刻、例外の種類と番号、シグナル、終わった理由、スレッドごとの呼び出しの積み重ね (`threads`)。各スレッドに、落ちたスレッドかどうか (`attributed`) と、各コマ (`frames`) の `binaryUUID`、バイナリの名前、バイナリの中の位置 (offset)、アーキテクチャを入れる。地域の書式、プロセスの番号、低電力モード、Bundle ID、例外の自由な文 (アプリの文字が入りうる) は送らない。SDK の `UInt64` の値 (位置、アドレス) は、JavaScript の数で桁を失わないよう 10 進の文字列で運ぶ。フィールドの名前は iOS 27 の SDK のヘッダで確かめる
- **重なり**: `reportId` は、取り出した中身をキーの順に並べた JSON の SHA-256。サーバーは、受けた中身を許す項目と大きさで確かめ直し、同じ並べ方で `report_hash` を計算し直す (端末の値は使わない)。ハッシュに入れるのは `reportId` 以外の項目。オブジェクトのキーは入れ子も昇順に並べ、並びの順はそのままにし、空白を挿入せず UTF-8 の JSON にする。同じアカウントで重なれば受けたことにして捨てる (`unique (account_id, report_hash)`)
- **分け方**: 1 回に 10 件まで、かつ 512 KB まで。1 件で 512 KB を超えるものは、呼び出しの積み重ねを落ちたスレッドだけに縮め、それでも超えれば送らずに置く (開発用の画面に出す)。外側の形と各 `reportId` が正しければ、サーバーは各報告を個別に確かめ、形が合わない報告の ID を `rejected` で返す。その要求で送った記録のうち、答えの `accepted`、`duplicate`、`rejected` に入った ID の記録を端末から消す。HTTP 400 または 413 でまとめて断られたら 1 件ずつ送り直し、同じ番号で断られた記録は端末に置いたまま次の記録に進む。ほかの失敗では、送れなかった記録を次の機会まで保つ
- **読み方**: 段 0 の道具が、ビルドごとに dSYM を含むアーカイブを `binaryUUID` の名前のフォルダに保存している ([`ios.md`](../../tech/ios.md) の「作り手の iPhone に入れる道」)。それを使い、新しい置き場は作らない。受け入れは「届いた」に加え、わざと落としたコードの関数と行まで読めること
- **消すとき**: 受けてから 365 日で消す。アカウントの削除 (段 20) で一緒に消す

iOS 27.3 SDK の `DiagnosticReport` では、記録の発生日時に `timeRange` を使う。フレームにはアーキテクチャの項目がないため、記録の `environment.platformArchitecture` を使う。終了理由からは構造が決まっている名前空間とコードを取り出す。端末のデータベースを読めずに作り直した場合は、失ったログイン期間に属する記録の持ち主を確かめられないため、作り直しより前の記録は送らずに置く。

#### 使い方の記録

- 段 1 では作らない。記録を始める段 2 で、端末の送り箱、受ける道、表を一緒に作る ([`data.md`](../../data.md) の「使い方の記録」、仕様書の「使い方の記録」は段 2 から)。使う前に作っておくのは一般的でなく、段 2 で作っても、段 2 の初日から欠けずに入るため
- 段 1 で決めておくのは、アカウントと結び付けること、受ける名前を `packages/api` の並びで決めること、365 日で消すこと (仮のプライバシーポリシーの「記録を始めたら預かるもの」のまま)

#### ログ

- 書くのは、`log.ts` の 1 つの関数だけ。項目は次に限る: 時刻、`X-Request-Id`、道の型 (`/v1/auth/google`。実際の URL とクエリは書かない)、メソッド、答えの番号、かかった時間、エラーの `code`、アカウントの ID (ログインのあとの道)、機種の OS とビルド番号と配り方、Cloudflare の拠点 (`colo`)
- IP アドレス (`CF-Connecting-IP`) は、通信元を調べるために、`/v1/auth/*` と `/v1/app/status` の行にだけ書く。ほかの道では書かない。アカウントの ID といつも並べて書かないため
- 書かないもの: 要求と答えの本文、ヘッダ、メールアドレス、名前、写真の URL、Google の ID トークンとその中身、HONOME の鍵、SQL のエラーの詳しい中身。テストで、メール、名前、写真の URL、鍵を含む見本の要求を、ふつうの道と例外の道の両方に流し、ログの出力に出ないことを確かめる
- 置き場と期間: Workers Logs に 7 日 ([Workers Logs のドキュメント](https://developers.cloudflare.com/workers/observability/logs/workers-logs/))。Cloudflare の自動の呼び出しの記録は切る。Workers の Issues に、要求の中身や `Authorization` が入らないことを、開発の環境でわざと例外を起こして確かめる

#### 障害を知らせる仕組み

| 何を                             | どうやって                                                                                                                                                                                     | 届く先                                                               |
| -------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| サーバーが止まった、遅い         | Google Cloud の Cloud Monitoring の外からの見張り (uptime check) が、本番の `/v1/health` を 5 分ごとに、アジアを含む 3 つの地域から見る。2 回続けて失敗、または応答の時間が 2 秒を超え続けたら | 運用の Google のアカウントのメールと、Google Cloud のアプリ (スマホ) |
| 新しい種類のエラー               | Workers の Issues ([ドキュメント](https://developers.cloudflare.com/workers/observability/issues/))                                                                                            | 同じメール                                                           |
| 毎日の写しが届かない             | `db-dump` が成功したときのログが 26 時間ない (ログの基準の、来ないことを知らせる決まり)                                                                                                        | 同じメールとアプリ                                                   |
| 写しの確かめが届かない、失敗した | `db-dump-verify` が成功したときのログが 8 日ない、または失敗のログ                                                                                                                             | 同じメールとアプリ                                                   |
| 費用                             | Google Cloud の予算の知らせ (月 1,000 円)。Cloudflare と PlanetScale は、支払いの画面で月ごとに見る                                                                                            | 同じメール                                                           |

- 見張りをサーバーと別の会社 (Google Cloud) に置くのは、Cloudflare ごと止まったときにも知らせが届くようにするため。Cloud Monitoring の見張りは月 100 万回まで無料、知らせ (alerting) の課金は 2027-09-01 から ([Cloud Monitoring の値段](https://cloud.google.com/products/observability/pricing))。開発の環境は見張らない
- 本番へ出す前に、わざと見張りを失敗させて、メールとスマホの両方に届くことを確かめる
- 運用の Google のアカウントは、各サービスの入口と知らせの届く先を兼ねる。失ったときに備え、2 段階認証のバックアップコードを紙で持ち、Google Cloud、Cloudflare、PlanetScale、GitHub には、2 人目の管理者 (作り手のふだんのアカウント) を足す

#### 開発用のビルドの画面

段 0 の開発用の画面 (`/developer`) に「サーバー」の節を足す。

- 見せるもの: 環境 (開発)、API の宛先のホスト、アカウントの ID の頭 8 字、アドレス (@ の前は頭の 1 字だけ見せて伏せる)、セッションの ID の頭、世代、アクセストークンの期限、配り方、`app_status` に覚えた答え、取り消し待ちの数、送っていない・持ち主の決まらない落ちたときの記録の数、読めなかったデータベースのファイル
- わざと起こす失敗:

| 失敗                        | 起こし方                                                                                                                                       |
| --------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| 電波がない                  | 端末: `NWPathMonitor` の答えを「つながっていない」に差し替える                                                                                 |
| 途中で切れた                | 端末: 次の `/v1/auth/google` で、サーバーの答えを受けたあとに捨て、`networkConnectionLost` にする (サーバーは作り終えている)                   |
| ログインの途中で閉じた      | 端末: 次のログインで、サーバーの答えを受けたあと、キーチェーンに書く前か、データベースに書く前に `exit` する (次に開くと、閉じる前の画面)      |
| サーバーにつながらない      | 端末が `X-HONOME-Fault: unavailable` (503) か `X-HONOME-Fault: slow=20000` (時間切れ) を付ける                                                 |
| ログインできない            | `X-HONOME-Fault: google-rejected` (401 `google_token_invalid`)                                                                                 |
| ログインが切れた            | `POST /v1/dev/sessions/current/revoke` で、いまのセッションを本当に取り消す                                                                    |
| 更新の答えが届かない        | 端末: 次の更新の答えを捨てる。次の送り直しで新しい組を受け、ログインが続くことを見る                                                           |
| 古いバージョン              | `PUT /v1/dev/config/min_build.ios` を、いまのビルド番号より上にする (15 分で戻る)。戻すボタンも置く。配り方を `store` と `direct` で切り替える |
| バックアップから戻した端末  | 端末: キーチェーンの `session` だけを消して、アプリを終える                                                                                    |
| 入れ直し                    | 端末: 端末のデータベースだけを消して、アプリを終える (キーチェーンの鍵があるまま起動する)                                                      |
| Google のアドレスが変わった | `POST /v1/dev/accounts/current/email` で、サーバーに覚えたアドレスを別のものにする                                                             |
| 有料の入口が閉じている      | `PUT /v1/dev/config/paid_gate.enabled` と `GET /v1/dev/gated`                                                                                  |
| 落ちる                      | 段 0 のわざと落とす操作                                                                                                                        |

- `X-HONOME-Fault` は、サーバーの環境が `development` のときだけ読む。本番のコードは、この見出しを読む処理を通らない (環境で分けた別の中間処理にし、本番では足さない)
- 鍵だけを消す操作は、入れ直しとバックアップからの戻しの姿を見るためのもので、本物の確かめに代えない。アプリの削除、App の取り除き (Offload)、上書きのインストール、iCloud のバックアップから別の端末への戻しは、それぞれ実機で試す (下の「テスト」)

#### 環境と鍵

|                       | 本番                                                                     | 開発                                                                        |
| --------------------- | ------------------------------------------------------------------------ | --------------------------------------------------------------------------- |
| Cloudflare            | アカウント「HONOME」。Worker `honome-api`                                | アカウント「HONOME 開発」。Worker `honome-api`                              |
| API の宛先            | `https://honome-api.<本番の workers.dev の名前>.workers.dev`             | `https://honome-api.<開発の workers.dev の名前>.workers.dev`                |
| データベース          | PlanetScale `honome-prod` (東京、PS-5 の 1 台。作り手の判断、2026-12-22) | PlanetScale `honome-dev` (東京、PS-5 の 1 台)                               |
| R2                    | 写真 (段 2)                                                              | 試作 `honome-dev-lab`                                                       |
| Google Cloud          | プロジェクト (本番)                                                      | プロジェクト (開発)                                                         |
| Google のクライアント | 上の「Google の ID トークンを確かめる」の表                              | 開発用のビルド (`.dev`)                                                     |
| つなぐアプリ          | 毎日使うアプリ (行き先が Production)                                     | 開発用のビルド (行き先が Development)                                       |
| 出す人                | GitHub の `production` の環境。作り手の承認で動く                        | main に入ったら、GitHub の `development` の環境で自動。エージェントも出せる |

- 本番と開発を Cloudflare のアカウントで分けるのは、Cloudflare の API の鍵は Worker ごとに絞れず、アカウントの中のすべての Worker に効くため。開発の鍵で本番に触れられないようにする
- ドメインは、法人の名義で取るまで持たない (作り手の判断、2026-12-13)。それまでは `workers.dev` の宛先を使う。`workers.dev` は Cloudflare も大事な本番には独自のドメインを勧めている ([workers.dev](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/))。ドメインを取ったら `api.<ドメイン>` を足し、新しいビルドから向け、古いビルドを `min_build` で止めるまで `workers.dev` も開けておく
- API の宛先と Google のクライアント ID、戻り先のスキームは、`Local.xcconfig` (git に入らない) に行き先ごとに書く。`HONOME_API_BASE_URL`、`HONOME_GOOGLE_CLIENT_ID`、`HONOME_GOOGLE_REDIRECT_SCHEME` のそれぞれに `_DEVELOPMENT` と `_PRODUCTION` を付ける。行き先の xcconfig がその版の 1 組を選ぶ。`task ios:install` は、選んだ 3 つと `HONOME_DISTRIBUTION` がアーカイブを作ったときと同じかを確かめる。
- 開発の鍵は、GitHub の `development` の環境と、この Mac の `apps/server/.dev.vars` (git に入らない。下の「実装の順」の 0) に置く
- エージェントは、本番のダッシュボードをブラウザで操作しない。本番の鍵を求めない

**鍵とロールの役割**

| 鍵、ロール                                      | できること                                                                                                                                                                                                        | 置き場                                        | 使う所                                  |
| ----------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------- | --------------------------------------- |
| Postgres `app`                                  | 決めた表の読み書き。`accounts`、`account_identities`、`consent_events` は消せない。書き換えられるのは `consent_seq`、`email`、`updated_at` だけ。`legal_documents`、`consent_bundles`、`remote_config` は読むだけ | 本番の Hyperdrive の設定 (Cloudflare の中)    | Worker                                  |
| Postgres `migrator`                             | 表の形を変える、文書とまとまりを足す                                                                                                                                                                              | Google Cloud の Secret Manager (本番)         | `db-migrate` の仕事                     |
| Postgres `config_writer`                        | `remote_config` と履歴だけを書く                                                                                                                                                                                  | Secret Manager                                | `prod-config` の仕事                    |
| Postgres `backup_reader`                        | 読むだけ                                                                                                                                                                                                          | Secret Manager                                | `db-dump` の仕事                        |
| PlanetScale の本番の運用の鍵                    | 本番のデータベースだけの、ブランチを作る・消す、戻す、ロールのパスワードを作り直す                                                                                                                                | Secret Manager                                | `db-restore-drill`、`db-restore` の仕事 |
| Cloudflare の本番の配備の鍵                     | 本番のアカウントの Worker を出す・戻す、Hyperdrive の宛先を替える                                                                                                                                                 | GitHub の `production` の環境                 | `server-prod`、`server-rollback`        |
| GCS の書き手 (サービスアカウント)               | 写しのバケットに作るだけ (消す・上書きするができない)                                                                                                                                                             | Google Cloud の中                             | `db-dump`                               |
| GCS の読み手 (サービスアカウント)               | 写しのバケットを読むだけ                                                                                                                                                                                          | Google Cloud の中                             | `db-dump-verify`、`db-restore`          |
| PlanetScale の開発のサービスの鍵                | 開発のデータベースだけ (組織の全体には効かない)                                                                                                                                                                   | Mac の `.dev.vars` と GitHub の `development` | 手元、`server-dev`                      |
| Cloudflare の開発の鍵、開発のロールのパスワード | 開発のアカウントとデータベースだけ                                                                                                                                                                                | 同上                                          | 同上                                    |

- 開発の Worker は `app` の権限に設定と履歴の書き込みを足した `app_development` を使う。
- データベースに触れる本番の仕事 (移し替え、写し、戻す練習、復旧、設定の書き換え) は、Google Cloud の Cloud Run の仕事 (job) として動かし、GitHub からは、承認のあとに仕事を始めて、成功か失敗かだけを受け取る。公開のリポジトリの GitHub Actions のログは誰でも読めるので、SQL のエラー、接続先、アドレスがそこに出ないようにするため ([GitHub Actions のログ](https://docs.github.com/en/actions/how-tos/monitor-workflows/use-workflow-run-logs))
- Hyperdrive に入れる `app` のパスワードは、`db-roles` の仕事が作って Secret Manager に入れ、`server-prod` が承認のあとに読み、Hyperdrive の設定に入れる (ログでは伏せる)
- **GitHub から Google Cloud に入る条件** (Workload Identity 連携): 連携の入口 (provider) の条件に、`assertion.repository_owner_id` と `assertion.repository_id` (HONOME のリポジトリの数の ID) を入れる。GitHub の発行元は、どのリポジトリでも同じなので、環境の名前だけでは、ほかのリポジトリからの実行を断れないため ([Google Cloud の手引き](https://docs.cloud.google.com/iam/docs/workload-identity-federation-with-deployment-pipelines))。そのうえで、ワークフローごとに別のサービスアカウントにし、`job_workflow_ref` (`.github/workflows/<名前>.yml@refs/heads/main`)、`ref == refs/heads/main`、`environment == production` がそろうときだけ使えるようにする。数の ID はコミットせず、当てるときに GitHub の環境の変数から渡す
- **GitHub の環境**: `production` は、出せる枝を main だけにし、承認する人を作り手にし、管理者の承認の省略を許さない。承認の画面で、出すコミットと、前に出したものからの変更の一覧 (ワークフローが要約に書く) を見られるようにする

#### 本番へ出す

- **開発**: main に `apps/server`、`packages/api`、`packages/copy`、`packages/domain` の変更が入ったら、`server-dev` のワークフローが、開発のデータベースに移し替えを流し、開発の Worker を出し、開発の Worker に対して確かめの一式 (`apps/server/test/smoke/`。テストの鍵の ID トークンでのログイン、鍵の更新、取り消し、同意、最低のビルド番号) を流す。Workers の上で、`pg`、鍵の確かめ、速さの制限、Cron が動くことを、ここで確かめる
- **本番** (`server-prod`。`workflow_dispatch`。`production` の環境で作り手が承認):
  1. `db-migrate` の仕事が、本番に移し替えを流し、文書と同意のまとまりを足す。移し替えは、main に入ったときに開発のデータベースで流して確かめてある (上の「開発」)
  2. `wrangler deploy --env production`
  3. `/v1/health`、`/v1/app/status` を確かめる。失敗したら、`wrangler rollback` で 1 つ前の Worker に戻す
- **戻す** (`server-rollback`。承認が要る): 指定した Worker のバージョンに戻す。移し替えは「足す」だけにしているので、コードだけ戻しても動く
- Google Cloud の側 (バケット、サービスアカウント、仕事、見張り、連携) は [OpenTofu](https://opentofu.org) で `infra/gcp/` に書き、`infra-prod` のワークフロー (承認が要る) で当てる。状態のファイルは、各プロジェクトの GCS のバケットに置く。プロジェクトの中を手で作らず、法人の名義で作り直すときに同じものを作れるようにするため
- はじめに 1 度だけ、作り手が Google Cloud の Cloud Shell (ブラウザの中の端末) で `infra/gcp/bootstrap.sh` を流す。API の有効化、状態のファイルのバケット、Workload Identity 連携、`infra-prod` の使うサービスアカウントを作る

#### バックアップと戻し方

- **PlanetScale のバックアップ**: 既定の 12 時間ごと (2 日持つ) に、毎日のスケジュール (30 日持つ) を足す。時点を指定して戻せるのは、いちばん古いバックアップから、いまの約 5 分前まで ([PlanetScale のバックアップ](https://planetscale.com/docs/postgres/backups))。30 日のうちの時点に戻せるのは、毎日のバックアップが 30 日分たまってから。戻すと、同じ地域に新しいブランチができ、ロールのパスワードは作り直しになり、拡張は戻らない。バックアップの容量は、ディスクの 2 倍までは追加の費用がない
- **別の会社への写し**: PlanetScale のデータベースごと消える、アカウントを失う、に備え、毎日 1 度 (日本時間の 4 時半)、Cloud Run の仕事 `db-dump` が、`backup_reader` で `pg_dump -Fc` を取り、本番のプロジェクトの GCS のバケット (東京、`asia-northeast1`) に置く。バケットには 30 日の保持 (retention policy。30 日たつまで、だれも消せず上書きできない) と、31 日で消す決まりを付ける。`db-dump` は、写しの大きさをログに書き、前の日の半分より小さければ失敗として書く (中身の欠けた写しを、成功と見ないため)。GCS の既定のソフト削除 (消したものを 7 日持つ) は、このバケットでは切る (保持と重なり、消したあとに写しが長く残るため。[ソフト削除](https://docs.cloud.google.com/storage/docs/soft-delete))。書き込むサービスアカウントは、作る権限 (`storage.objects.create`) だけを持つ ([GCS の権限](https://docs.cloud.google.com/storage/docs/iam-permissions))。保持の決まりの固定 (lock) は、1 度すると外すことも縮めることもできない ([Bucket Lock](https://docs.cloud.google.com/storage/docs/bucket-lock)) ので、作り手の答え (決めてほしいことの 3) と、戻す練習のあとにする。`pg_dump` はロールを持たないので、ロールと権限は `infra/db/roles.sql` に持ち、戻すときに当てる
- **写しの確かめ**: 毎週、Cloud Run の仕事 `db-dump-verify` が、GCS の読み手の権限で最新の写しを読み、仕事の中の Postgres に戻し、`roles.sql` を当て、`schema_migrations` の最後と、アカウントと同意の行の数 (前の週の確かめより少なければ失敗) を確かめる。成功と失敗をログに書き、知らせの決まりが見る
- **失ってよい量と、戻すまでの時間の目安**:

| 起きたこと                                           | 失ってよい量                                                                                                               | 戻すまで   |
| ---------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- | ---------- |
| 移し替えや操作の誤りでデータが壊れた                 | 戻した時点よりあとの変更 (アカウントの作成、同意、アドレスと設定の変更を含む) は失う。戻す直前の数分は含まれないことがある | 半日のうち |
| PlanetScale のデータベースごと、アカウントごと失った | 最後に成功した毎日の写しよりあとの変更は失う (写しが毎日取れていれば 1 日以内)                                             | 1 日のうち |

- **戻す手順** (`docs/tech/server.md` の「戻す手順」に書き、`db-restore` の仕事にする。作り手の承認で動く)
  1. 書き込みを止める: Worker を「止めている」の設定で出し直し、`/v1/auth/*`、`/v1/me` などを 503 `unavailable` にする。ログイン済みの人のアプリはタブのまま動く
  2. 障害のあとのデータも取っておく: いまのデータベースが読めれば、そのブランチを消さずに置く。戻したあと、このブランチと手で見比べ、戻した時点よりあとの変更 (アカウントの作成、同意、設定の変更) のうち、当てるものを手で当てる。自動では書き戻さない (作り手の判断、2026-12-22)。元のデータベースが読めなければ、戻した時点よりあとの変更は失う
  3. 別の場所に戻す: PlanetScale の時点の指定なら新しいブランチに、GCS の写しなら新しいデータベースに戻し、`roles.sql` を当て、ロールのパスワードを作り直して Secret Manager に入れる
  4. 戻す前に生きていたセッションを、すべて取り消す (`restore`)。戻したデータベースは、戻した時点よりあとのログアウト、取り消し、鍵の更新を知らないので、ログアウトした人の鍵や、使い終えた前の世代の鍵が、また通ってしまうため。みなにもう一度ログインしてもらい、戻した時点より前からあるアカウントの人は、同じアカウントに戻る。記録は端末にあるので失わない
  5. 確かめる (`verify-restore.ts`): `schema_migrations` が最後まであり、ログインの手段のないアカウントが 0 件、戻す前のセッションがすべて取り消され、取り消した鍵が通らず、ロールと権限が `roles.sql` のとおり。結果は数だけを出す (アドレスを出さない)
  6. 切り替える: Hyperdrive の宛先と、`db-dump` の接続先を新しいデータベースに替え、書き込みを開き、作り手の iPhone で入り直して、ログイン、読み出し、書き込みまで通す。見張り、写し、Cron が新しいほうを向いたことを見る
  7. 切り戻し: 6 で通らなければ、Hyperdrive の宛先を前に戻す。前のデータベースは、新しいほうで 1 週間たつまで消さない
- **戻す練習 (段 1 の受け入れ)**: 本番で、知っている時刻 (作り手のアカウントで同意したあと) を指定して新しいブランチに戻し、手順の 3〜5 を流し (切り替えはしない)、ブランチを消す。GCS の写しからも同じく、仕事の中の Postgres に戻して 3〜5 を流す。どちらも `db-restore-drill` の仕事で行い、GitHub には成功か失敗だけを返す
- **戻すと戻りうるもの**: 戻した時点よりあとに止めた同意 (段 9 から) と、消したアカウント (段 20 から) は、戻すと元に戻りうる。利用者の意思に関わるので、扱いは段 9 と段 20 の技術で決める
- **戻した時点よりあとに作ったアカウント**: 手で戻さなければ、そのアカウントはデータベースにない。その人の iPhone は、次に鍵を更新したときに `session_revoked` を受けて「もう一度ログインしてください」(`expired-default`) を出す。「Google でログイン」を押すと、サーバーは覚えたアカウントがないので 404 `account_not_found` を返し、iPhone はログアウトと同じ手順で覚えたアカウントを消して、ようこそ (`welcome-default`) を出す。ようこそから入ると、同意をもう一度もらい、新しい番号のアカウントを作る。仕様書の「新しく作るのは、ようこそから入ったときだけ」に合わせ、同意の記録を失ったアカウントを、同意なしに作らないため。ようこそに知らせを出すかは PM に聞く (下の「前の決めごととのずれ」の 14)。段 2 からは、その iPhone に送れていない記録があれば、どのアカウントに付けるかを、同期の試作で決める
- **写真**: 下の「写真の置き場の決まり」

#### 写真の置き場の決まり

段 1 は試作までにし、採る条件をいま決める。

- 写真の置き場の中の名前は、1 度決めたら使い回さない (`photos/<アカウントの ID>/<写真の ID>`)
- 送る URL (署名付きの `PUT`。R2 の S3 の API) は、`If-None-Match: *` を署名の中に含め、すでにある名前への上書きを断る。署名付きの URL は期限まで何度でも使えるので、上書きできると、消すのを止めても元の写真を失うため ([署名付きの URL](https://developers.cloudflare.com/r2/api/s3/presigned-urls/)、[R2 の S3 の API](https://developers.cloudflare.com/r2/api/s3/api/))
- 権限を分ける: アプリのサーバーは、送る URL を作る (作るだけ)、読む URL を作る。消すのは、利用者の削除の求めを処理する別の仕事だけ。写しを作る仕事は、元を読み、別の会社に作るだけ
- 別の会社への写し: 届いた写真を、GCS の、作るだけの権限で書くバケットに写す。保存の種類 (標準か、あまり読まない種類か) は試作で費用と取り出しの料金を比べて決める
- R2 の Bucket Lock は、名前の頭 (prefix) ごとに付けられ、期限なしにもできる ([R2 の Bucket Lock](https://developers.cloudflare.com/r2/buckets/bucket-locks/))。利用者が消したい写真まで消せなくならない付け方 (付けない、短く付ける、写しの側にだけ付ける) を、試作で決める
- 受け入れの条件: アプリの鍵で、写真を消すことも上書きすることもできない。別の会社への写しが済む前に R2 の元を失った場合に、端末から送り直して埋められる

#### 同期と写真の置き場の試作

- 置き場: 開発用のビルドの隠れた画面 (`/developer/lab`) と、開発のサーバーの `/v1/lab/*`、開発のデータベースの `lab` のスキーマ、開発の R2 のバケット `honome-dev-lab`。本番には何も出さない。別の試しのアプリ (`.lab`) にしないのは、無料の枠では 1 台に 3 つのアプリまでで、ログインの仕組みもそのまま使えるため
- 確かめる形 (仮説): 端末のデータベースに記録を UUID v7 で書き、記録の行と送り箱 (outbox) の行を 1 つのトランザクションで足す。写真は、先に端末のファイルに書き終え (書き終えたことを記録の行に持つ)、署名付きの URL で送り、SHA-256 と大きさをサーバーが確かめてから「届いた」にする。サーバーは、変更を確定した順に番号を振り、ほかの端末は「この番号のあとの変更」を取りに来る。番号は、確定した順と、ほかの端末から読める順がそろう形にする (トランザクションの確定の前に振った番号が、あとから読めるようになって飛ばされないように。単純な連番に頼らない)。同じ変更は ID で 1 つにする。消したことは印にする
- 決めること: 2 台で同じ品を編集したときと、片方で消したときに、どちらを今の値にするか (足していく形でも、今の値の決め方は要る)
- 確かめる場面: 電波がない、書く途中・送る途中でアプリが落ちた (それぞれ `exit`)、写真を送りかけた (送る途中で切る)、送ったあとに答えが届かない、2 台で同時に編集する、片方で消す、古い端末が久しぶりに戻る、入れ直した、送れていない記録があるままログアウトした、ログインが切れている間とバックアップから戻した端末の送れていない記録
- 確かめ方: それぞれを UI テストで 100 回くり返し、件数だけでなく、記録の ID、持ち主のアカウント、写真の SHA-256、編集の履歴、消した印、2 台の最後の表示がそろうことを照らし合わせる。送れていない記録が、前のアカウントで入り直したら送られ、前と違うアカウントには送られないこと (持ち主の違う送り箱の行は、送らずに置く) を確かめる
- 失う場面を分けて書く: 送り終えた記録 (入れ直しても戻る)、端末に残った送れていない記録 (同じアカウントで入り直せば送る)、送る前にアプリごと消した唯一の写し (戻せない。iCloud のバックアップから戻せる場合を確かめる)
- Bundle ID が替わるとき (有料のチーム、法人のチーム): 新しい Bundle ID のアプリは、前のアプリの保存の場所を読めない。替える前に、前のアプリの送れていない記録を送り切り、新しいアプリで同じアカウントに入って戻ることを確かめる手順を書く
- データベースを戻したあと: 端末が持っている記録を送って、戻した時点よりあとの記録を埋められるかを確かめる。戻した時点よりあとに作ったアカウントがなくなった人の、端末の記録をどのアカウントに付けるかも決める
- 答えに書くこと: 同期の作り、写真の置き場とアプリの鍵では消せない作り (上の「写真の置き場の決まり」を確かめる)、送れていない記録があるときのログアウトとアカウントの削除の扱い、入れ直しで送れていない記録が失われる場面の扱い、費用。段 2 のデザインの OK までに `docs/stages/1/sync.md` に書き、段 2 の技術で使う
- 別の会社の同期の仕組み (同期の SaaS) は使わない見込みで試す。記録の型と鍵を自分で持ち、移しやすさを保つため。仮説が崩れたら、そのときに候補を出す

#### 足す依存 (提案)

技術の OK は、次を足すことの OK を含む ([`AGENTS.md`](../../../AGENTS.md) の「新規依存パッケージの追加は事前に確認する」)。ここにないものは、足す前に確かめる。

| どこ                     | 依存                                                                         | 使い道                                                                      | ライセンス       |
| ------------------------ | ---------------------------------------------------------------------------- | --------------------------------------------------------------------------- | ---------------- |
| `apps/server`            | [hono](https://hono.dev)                                                     | 道と中間処理。Workers でも Node でも動く                                    | MIT              |
| `apps/server`            | [jose](https://github.com/panva/jose)                                        | Google の ID トークンの署名を確かめる。Web Crypto だけ                      | MIT              |
| `apps/server`            | [pg](https://node-postgres.com)                                              | Postgres の送り手 (Hyperdrive が勧める 1 つ)                                | MIT              |
| `packages/api`           | [zod](https://zod.dev) (v4)                                                  | API の形の正。JSON Schema を出す                                            | MIT              |
| `apps/server` (開発だけ) | wrangler                                                                     | Workers を動かし、出す                                                      | MIT / Apache-2.0 |
| `apps/server` (開発だけ) | [@electric-sql/pglite](https://pglite.dev) と `@electric-sql/pglite-socket`  | 1 本のつなぎで足りるテストと手元の開発で、Postgres をプロセスの中で動かす   | Apache-2.0       |
| `apps/server` (開発だけ) | `@types/pg`                                                                  | 型                                                                          | MIT              |
| CI                       | 公式の `postgres` のコンテナのイメージ (GitHub Actions の service container) | 複数のつなぎの競り合いのテスト (PGlite は 1 本のつなぎなので確かめられない) | PostgreSQL       |
| `apps/ios`               | [GRDB.swift](https://github.com/groue/GRDB.swift)                            | 端末のデータベースと移し替え                                                | MIT              |
| 道具 (mise)              | [OpenTofu](https://opentofu.org)                                             | Google Cloud の側を書いて当てる                                             | MPL-2.0          |
| GitHub Actions           | `google-github-actions/auth`                                                 | 鍵を持たずに Google Cloud に入る                                            | Apache-2.0       |

足さないもの: Roboto の書体 (ボタンの文字が日本語のため)、GoogleSignIn の SDK (上の理由)、Firebase など外の認証の仕組み (鍵とアカウントを自分で持ち、移しやすさを保つため)、ORM (段 1 の表は少なく、素の SQL と zod で足りる)、解析と落ちたときの記録の SDK ([`data.md`](../../data.md))、暗号の依存 (乱数とハッシュは Web Crypto と CryptoKit で足りる)。

#### 実装の順

0. `.gitignore` に、開発の鍵と道具の状態の置き場を足し、外れていないことを確かめるテスト (`git check-ignore` で並べた道を見る) を `task check` に入れる。作り手に開発の鍵を置いてもらう前に済ませる。足す道: `apps/server/.dev.vars`、`apps/server/.dev.vars.*`、`apps/server/.wrangler/`、`infra/**/.terraform/`、`infra/**/*.tfstate`、`infra/**/*.tfstate.*`、`infra/**/*.tfplan`、`infra/**/*.auto.tfvars`
1. 開発のプロジェクトの iOS のクライアントで、無料の枠の `.dev` のビルドから、SDK を使わず `ASWebAuthenticationSession` と逆さのクライアント ID の戻り先で、`openid email` だけのログイン、アカウントを選ぶページ、`login_hint`、キャンセル、戻り先の確かめが通ることを実機で確かめる。通らなければ、ここで止めて作りを出し直す。ようこその映像の 2 つの `AVPlayer` の形も、ここで試す
2. `packages`: `api` (契約、見本、配ったビルドの写し)、`copy` (`legalVersions`、同意のまとまり、鍵のファイル)、`domain` (`effectiveConsent`、`signInOutcome`、`uuidV7`、`launchDecision`、`diagnosticOwner` と共有の事例)、`design` (`noticeEmail`、`welcomeFilm` と `welcomeFrame`)、`fixtures`。モックを、移した元を読む形にする
3. `apps/server`: 移し替え、試み、ログイン、鍵、取り消し、同意、最低のビルド番号、落ちたときの記録、ログ、見張りの道、開発だけの道。1 本のつなぎのテストを PGlite で、競り合いのテストを CI の Postgres で流す
4. 開発の環境を作る (作り手へのお願いが済んでから)。`server-dev` で出し、開発の Worker で確かめの一式を流す
5. `apps/ios`: `HONOMEStore`、`HONOMEAPI` と `gen-ios` の書き出し、`HONOMEAccount` (管理役と、キーチェーンとデータベースを書く順)、画面、パターンの道、UI テストの設定、開発用の画面、落ちたときの記録を送る、ようこその映像
6. 本番の環境、見張り、バックアップ、戻す練習
7. 同期と写真の置き場の試作 (3 から並べて進めてよい)

#### 実装で確かめること

- 上の「実装の順」の 1 (Google のログインの作り、`login_hint` で止まらないか)
- 同じ Google のアカウントの `sub` が、どのクライアント ID でも同じことは、Google の説明 (`sub` は Google のアカウントごとに 1 つで、使い回されない。[Google の OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect)) に拠り、本番と開発をまたいで比べる仕事は作らない。本番にクライアントを足したとき (段 2 の有料の個人のチーム) に、同じ Google のアカウントで入ると、「作成しました」ではなく「ログインしました」が出て、前のアカウントに戻ることで確かめる (下の「前の決めごととのずれ」の 15)
- `openid email` だけで、ID トークンに名前と写真が入らないこと
- 開発のデータベース (1 台) で大きさを替え、つなぎが切れる長さと、その間の要求が 503 `unavailable` で返り、端末の送り直しで通ること
- ブランドの確認の前に、Google のページにアプリの名前として何が出るか (下の「前の決めごととのずれ」の 6)
- ログインの最中に Duo を開け閉めしたとき、OS のシートが閉じるか、閉じたらキャンセルと見分けられるか
- Hyperdrive の写しを切った状態で、PlanetScale の Postgres に `pg` でつなぎ、トランザクション、`for update`、一意の制約に当たったときのやり直しが動くこと。置き場所の指定で、東京の近くで動き、ログインの応答の時間とつなぎの待ちが目安 (ログインのサーバーの処理が 300 ミリ秒以内) に収まること
- Cloudflare で、登録から 7 日たち、最上位の管理者のアカウントから 2 つ目のアカウントを作れること ([Cloudflare のドキュメント](https://developers.cloudflare.com/fundamentals/account/create-account/))
- MetricKit の `DiagnosticReport` で、送る項目のフィールドの名前と、記録が持つ時刻
- R2 の署名付きの `PUT` で、`If-None-Match: *` を署名に含めて上書きを断れること
- Workers の Issues と Workers Logs に、要求の中身と鍵が入らないこと

### 外部のサービスと月の費用

#### 選び方

作り手の方針 ([`README.md`](../../tech/README.md) の「進め方の前提」) に沿い、はじめは低い費用で、性能を削らず、大きくなっても使えるものを選ぶ。クラウドは GCP と Cloudflare を先にし、データベースはほかの会社も比べた。

| 役                           | 候補                               | 判断                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ---------------------------- | ---------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| サーバー                     | **Cloudflare Workers**             | 選ぶ。1 つのアカウントで月 $5 に、1,000 万回の要求と 3,000 万ミリ秒の CPU が入り、超えた分は量で払う。使っていない間も止まらず、立ち上がりの待ちがない ([Workers の値段](https://developers.cloudflare.com/workers/platform/pricing/))                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
|                              | Google Cloud Run                   | 選ばない。無料の枠は広いが、0 台まで縮むと立ち上がりの待ちが出て、待ちをなくす 1 台を置くと月 約 $10 かかる ([Cloud Run の値段](https://cloud.google.com/run/pricing))。重い処理が要るようになったら、その処理だけをここへ出す                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| データベース                 | **PlanetScale の Postgres (東京)** | 選ぶ。本番も開発も 1 台にする (作り手の判断、2026-12-22)。東京 (AWS の `ap-northeast-1`) に置け、1 台が月 $5 (東京の値段)。1 台の構成は、公式の文書で、高い可用性を求めない本番にも向くとされる。1 台でも、12 時間ごとのバックアップと、時点を指定して戻す機能が付き、バックアップと WAL (変更の記録) はクラスタの外の、同じ地域の置き場に入るので、1 台が壊れても戻せる。1 台から 3 つの区画に 3 台の構成 (月 $15) へは、Clusters の画面の切り替えで上げられ、大きさも途中で上げられる ([値段](https://planetscale.com/docs/postgres/pricing)、[1 台の構成](https://planetscale.com/docs/postgres/cluster-configuration/single-node)、[バックアップ](https://planetscale.com/docs/postgres/backups)、[時点を指定して戻す](https://planetscale.com/docs/postgres/backups/point-in-time-recovery)) |
|                              | Google Cloud SQL                   | 選ばない。月 約 $10 の共有の CPU の型は SLA の外 ([Cloud SQL の値段](https://cloud.google.com/sql/pricing))。本番に足りる専用の CPU の最小 (1 vCPU、3.75 GB) は、1 台でも米国の地域の値段で月 約 $50 (2 台の構成で約 $99)、東京はそれより高い                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
|                              | Supabase                           | 選ばない。東京に置けるが、時点を指定して戻すのに月 約 $100 の追加が要る ([Supabase のドキュメント](https://supabase.com/docs/guides/platform/manage-your-usage/point-in-time-recovery))                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
|                              | Neon                               | 選ばない。東京がない (いちばん近いのはシンガポール) ([Neon の地域](https://neon.com/docs/introduction/regions))                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| 写真の置き場                 | **Cloudflare R2**                  | 選ぶ。外へ出す費用 (egress) がない。写真を見るたびに転送の費用がかかる置き場は、見返すアプリに合わない。保存と、送る・読む操作には、無料の枠と量の料金がある (下の「写真の費用」)。置き場の指定は `apac` までで、日本とは決められない ([R2 の値段](https://developers.cloudflare.com/r2/pricing/))                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
|                              | Google Cloud Storage               | 写真の本体には選ばない。日本から外へ出す費用が 1 GB で約 $0.12 かかる ([GCS の値段](https://cloud.google.com/storage/pricing))。作るだけの権限と、消せない保持があるので、データベースの写しと、写真の写しの置き場に使う                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| ログインの設定、見張り、写し | **Google Cloud**                   | Google のログインのクライアントは Google Cloud のプロジェクトに置くことになるので、同じプロジェクトに、外からの見張りと、別の会社への写しを置く                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |

**見送った組み合わせ** (作り手への問いの選択肢と同じ条件で比べられないため、ここに置く)

- **Cloudflare だけにまとめる (データベースも Cloudflare の D1)**: Google のログインのクライアントを置くために Google Cloud のプロジェクトがどのみち要り、別の会社への写しにも別の会社が要るので、「Cloudflare だけ」にはならない。D1 は 1 つのデータベースが 10 GB までで、1 つずつしか処理せず、置き場の指定は `apac` までで東京を選べない ([D1 の上限](https://developers.cloudflare.com/d1/platform/limits/))。Postgres でないので、育ってから移すと作り直しになる
- **Supabase、Neon を使う組み合わせ**: 上の表の理由

#### 月の費用 (段 1 から。決めてほしいことの 2 の a)

| もの                              | 本番                                       | 開発              |
| --------------------------------- | ------------------------------------------ | ----------------- |
| Cloudflare Workers (有料のプラン) | $5                                         | $5                |
| PlanetScale の Postgres (東京)    | $5 (PS-5 の 1 台)                          | $5 (PS-5 の 1 台) |
| R2 (段 2 から写真)                | $0                                         | $0                |
| Google Cloud                      | $0〜1 (見張り、写しの仕事、バケット、秘密) | $0                |
| 合計                              | 約 $10〜11                                 | 約 $10            |

- 合わせて月 約 $20〜21 (1 ドル 150 円で、約 3,000〜3,200 円)
- PlanetScale のディスクは、最初の 10 GB が含まれる (3 台の構成では、それぞれに)。ディスクは、使う量が 75% に達すると自動で広がる (はじめから入っている。[ディスクの自動の拡張](https://planetscale.com/docs/postgres/cluster-configuration/disk-autoscaling))。バックアップの容量はディスクの 2 倍まで含まれ、超えた分は 1 GB で月 $0.023 ([PlanetScale の値段](https://planetscale.com/docs/postgres/pricing))。東京の型の値段は、PlanetScale の値段のページ (東京) で確かめた。申し込みの画面でも確かめる
- Workers Logs は、有料のプランに、取り込み 50 GB と保存 10 GB 月が含まれ、超えた分は量で払う (2026-12-01 からの値段)。段 1 の量なら含まれる分に収まる見込み ([観測の値段](https://developers.cloudflare.com/observability/pricing/))。Hyperdrive は、有料のプランでは問い合わせの回数に上限がない
- Cloud Monitoring の知らせは、2027-09-01 から課金が始まる。この段の数なら月に数十円の見込み

#### 写真の費用 (段 2 から増える)

1,000 人が 1 日 3 枚、1 枚 約 2.5 MB で 1 年撮ると、約 2.7 TB になる。

| もの                         | その量を 1 か月持つ費用の目安                                                                                                                              |
| ---------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R2 の保存                    | 1 GB で月 $0.015 なら約 $41。2027-01-01 からの新しい申し込みと、2027-03-15 からの前からの申し込みは $0.0185 で、約 $50。10 GB までは無料                   |
| R2 の操作                    | 送る (書く操作) 100 万回で $4.50、読む操作 100 万回で $0.36。月に書く操作 100 万回、読む操作 1,000 万回までは無料。1,000 人が月に送る 9 万枚は無料の枠の中 |
| 別の会社への写真の写し (GCS) | 標準の保存 (東京) なら月 約 $60 増える。あまり読まない種類にすると、保存は下がり、取り出しの料金がかかる。どれにするかは試作で決める                       |
| 表示用に縮めた写真           | 元より小さいので、元の数分の 1 の見込み。作るかと大きさは段 2 で決める                                                                                     |

- 写真を見るときに、R2 から外へ出す費用はかからない。かかるのは、保存、操作 (無料の枠を超えた分)、写しの分
- 写真の費用の目安は [`data.md`](../../data.md) にもある

#### 比べた組み合わせ (決めてほしいことの 2)

同じ条件 (東京のデータベース、時点を指定して戻せる、別の会社への毎日の写し、Google のログインの設定、外からの見張り) で比べる。

|                       | a                                                                                                  | b                                                                                                                                           | c (作り手の答え)                                                                               |
| --------------------- | -------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| 組み合わせ            | Cloudflare (サーバー、写真)、PlanetScale (東京、3 台)、Google Cloud (ログインの設定、見張り、写し) | Google Cloud (サーバーは Cloud Run の待ち 1 台、データベースは Cloud SQL の 2 台、写真は GCS、ログインの設定、見張り)、Cloudflare R2 (写し) | a と同じで、本番のデータベースを 1 台にする                                                    |
| 月の費用 (本番と開発) | 約 $31 (約 4,700 円)                                                                               | 約 $120 (約 1 万 8 千円) から。米国の地域の値段で計算し、東京はそれより高い                                                                 | 約 $21 (約 3,200 円)                                                                           |
| 写真を見るたびの費用  | かからない                                                                                         | 1 GB で約 $0.12                                                                                                                             | かからない                                                                                     |
| データベースの故障    | 別の区画の写しに数秒で替わる                                                                       | 別の区画の写しに替わる                                                                                                                      | 復旧するまで、ログインと同期が止まる (アプリはタブのまま動く)。あとから 3 台の構成に上げられる |
| 見張り                | サーバーと別の会社                                                                                 | サーバーと同じ会社 (Google ごと止まると知らせが届かない)                                                                                    | a と同じ                                                                                       |

c にする (作り手の判断、2026-12-22、「dbのレプリカと監査ログは一旦いらない」)。小さな個人向けのアプリでは、はじめは 1 台がふつうで、1 台が壊れても、クラスタの外にあるバックアップと WAL から戻せる。失うのは、復旧するまでの間のログインと同期で、記録は端末にあるので失わない。

1 台どうしで比べ直しても、PlanetScale を選ぶ。東京に置け、1 台で月 $5 に、時点を指定して戻す機能が付く。Cloud SQL は、月 約 $10 の共有の CPU の型が SLA の外で、本番に足りる専用の CPU の 1 台は米国の地域でも月 約 $50。Supabase は、時点を指定して戻すのに月 約 $100 の追加が要る。b は、性能と条件はそろうが、データベースの専用の CPU の費用が大きく、写真を見るたびに転送の費用がかかる。

- **大きさを替えるときと保守で、つなぎが切れる間**: 大きさを替えるときは、新しい大きさの台を立てて写し、主に替えてから前の台を外す (surge)。替わる瞬間に、つないでいたものがすべて切れる。Postgres の更新などの再起動は、7 日前に知らせ、決めた保守の時間帯に行う (急ぎの安全の修正は知らせなしのことがある)。切れる間は、ふつう数秒、長い問い合わせがあると最長 30 秒 ([つなぎの切れへの備え](https://planetscale.com/docs/postgres/connection-resilience)、[1 台の構成](https://planetscale.com/docs/postgres/cluster-configuration/single-node))。1 台の構成で切れる長さは、公式の文書に書かれていないので、開発のデータベースで大きさを替えて測る
- **受け方**: Worker は Hyperdrive を通すので、切れたあとの問い合わせは Hyperdrive がつなぎ直す。切れた間の要求は、トランザクションが確定していなければ巻き戻り、Worker は 503 `unavailable` を返す。端末は、ログインなら server-down のトーストを出し、上の「止まった所」の表のとおり送り直す。鍵の更新は、同じリフレッシュトークンのまま次の機会に送り直し、確定していたなら猶予で新しい組を受ける。落ちたときの記録は置いたまま次に送る。どれも、答えが届かなかった送り直しと同じ作りで受けるので、新しく作るものはない

#### いつ、何へ移すか

| きっかけ                                                                                                                      | 移す先                                                                                                           | 移し方                                                                                                                                                                                                                                                                                                                                             |
| ----------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| データベースの CPU が、1 週間の平均で 50% を超える (ディスクは自動で広がるので、きっかけにしない)                             | PlanetScale の大きな型 (東京は PS-10 から)                                                                       | 同じ所で大きさを上げる。データは移さない。切り替えでつなぎが 1 度切れるので、端末とサーバーは送り直しで受ける (上の「大きさを替えるときと保守で、つなぎが切れる間」)                                                                                                                                                                               |
| 段 2 から本物の記録が入って、故障の間にログインと同期が止まるのが困るほど使われるようになった。または故障で止まったことがある | PlanetScale の 3 つの区画に 3 台の構成 (PS-5 で月 $15)                                                           | Clusters の画面で切り替える。データは移さない。切り替えでつなぎが 1 度切れるので、送り直しで受ける                                                                                                                                                                                                                                                 |
| 写真が 10 TB を超え、古い写真がほとんど読まれない                                                                             | R2 の、あまり読まない写真の置き方 (Infrequent Access。保存は 1 GB で月 $0.01、読むと 1 GB で $0.01 と最低 30 日) | 読む回数と取り出しの料金を、実際の読み出しの数で比べてから、R2 の決まり (lifecycle) で、同じバケットの中で替える                                                                                                                                                                                                                                   |
| 画像の処理や長い処理が、Workers の CPU と記憶の上限に当たる                                                                   | その処理だけを Google Cloud Run に出す                                                                           | 同じ `app.ts` を Node の入口で動かす                                                                                                                                                                                                                                                                                                               |
| PlanetScale の値段か条件が大きく変わる                                                                                        | Google Cloud SQL か AlloyDB (東京)                                                                               | 論理レプリケーションで写す。表の定義と連番 (sequence) の進みは写らないので、移し替えのファイルで先に表を作り、切り替えの前に連番を合わせる。件数と各表のハッシュで差分を確かめ、書き込みを止め、宛先を替え、切り戻しの手順を用意する ([論理レプリケーションの制約](https://www.postgresql.org/docs/current/logical-replication-restrictions.html)) |
| ログを 7 日より長く、検索できるように持ちたい                                                                                 | Workers Logpush で R2 か Google Cloud へ                                                                         | 設定だけ                                                                                                                                                                                                                                                                                                                                           |
| 法人の名義のドメインを取った                                                                                                  | `api.<ドメイン>`                                                                                                 | 上の「環境と鍵」                                                                                                                                                                                                                                                                                                                                   |

#### 移しやすくするために守る作り

- サーバーのコードは Web の標準と Hono だけを使い、Cloudflare に触れるのは `workers.ts` だけにする。テストは Node で流し、Node でも動くことを毎回確かめる
- データベースは素の Postgres にし、PlanetScale だけの機能 (分割の仕組みなど) を前提にしない。移し替えは SQL のファイルでリポジトリに持つ。ID は UUID にし、つなぎ先の会社の番号の振り方に頼らない
- 写真の置き場は S3 の API の範囲だけを使う。データベースには、URL ではなく、置き場の中の名前 (key) を持つ
- 鍵とアカウントは自分のデータベースに持ち、外の認証の仕組みを使わない。置き場を移しても、利用者がログインし直さずに済むようにするため
- 見張りとバックアップの写しは、サーバーと別の会社に置く
- 設定と鍵は環境から読み、宛先をコードに書き込まない

#### 名義と、法人へ移す 2 つの道

- いまは作り手の個人の名義で、運用の Google のアカウント (専用に作る) で作る (作り手の判断。[`README.md`](../../tech/README.md) の「ログインとアカウント」)
- 契約を人に移すには、どの会社も、前もって書面の承諾が要る。Cloudflare は利用規約の 16 節 ([規約](https://www.cloudflare.com/terms/))、PlanetScale は Assignment の節 ([規約](https://planetscale.com/legal/agreement))、Google Cloud は 14.3 ([規約](https://cloud.google.com/terms))。Google の関連会社への例外は、移す先が知人の法人なら当たらない
- そこで、どちらでも進められるよう、2 つの道を持つ。どちらにするかは、移す先の法人が決まったとき ([`open-questions.md`](../../open-questions.md) の「事業」の 2) に、各社に聞いて決める
  1. **契約ごと移す**: 各社の承諾を得て、法人の人を最上位の管理者に足し、支払いを替え、個人を外す。Google Cloud は、法人の組織ができたらプロジェクトを組織へ移し ([移し方](https://docs.cloud.google.com/resource-manager/docs/project-migration)。戻せない)、支払いのアカウントを替える ([替え方](https://docs.cloud.google.com/billing/docs/how-to/modify-project))。Google のログインのクライアントはプロジェクトと一緒に移るので、クライアント ID は変わらない
  2. **法人で新しく契約して移す**: 法人の名義で各社のアカウントを作り、次を移す。データベース (上の「いつ、何へ移すか」の DB の移し方)、写真 (同じ名前で写し、SHA-256 で照らす)、毎日の写し (新しいバケット。前のバケットは保持の期限まで消せないので、そのあいだ個人の側で払う)、Google のログインのクライアント (新しいプロジェクトの新しいクライアント ID を、前の ID と並べて受け、ブランドの確認もし直す。`sub` は Google のアカウントで決まるので、同じアカウントに戻る)、API の宛先 (法人のドメイン。前の宛先は古いビルドを止めるまで開けておく)、見張り、GitHub からの入る条件
- GitHub のリポジトリを法人の組織へ移すと、所有者の数の ID が変わる。Google Cloud に入る条件を、移す前に新しい ID で書き足し、移したあとに前の ID を消す

## 失敗と境目

| 起きること                                                         | 気づき方                                                           | 画面 (パターン)                                             | 戻し方                                                                                                                                                                                  |
| ------------------------------------------------------------------ | ------------------------------------------------------------------ | ----------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 押したときに電波がない                                             | `NWPathMonitor` がつながっていない、試みを作れない                 | `welcome-offline`、`expired-offline`                        | ボタンを押し直す。はじめから                                                                                                                                                            |
| 試みを作るときにサーバーが答えない                                 | 時間切れ、5xx                                                      | `welcome-server-down` (Google のページは開かない)           | もう一度試す                                                                                                                                                                            |
| OS の確かめか Google のページでキャンセル、Google の同意を断った   | `canceledLogin`、戻りの `error=access_denied`                      | `welcome-cancelled` (入り直しなら、その画面のトースト)      | ボタンを押し直す                                                                                                                                                                        |
| Google がログインを返さない、HONOME が Google の答えを受け付けない | 戻りの `error`、トークンの交換の 4xx、401、403、404、409、410、422 | `welcome-failed` (入り直しなら、その画面のトースト)         | ボタンを押し直す。新しい試み                                                                                                                                                            |
| Google とのトークンの交換の途中で電波が切れた                      | `URLError` の切れた種類 (選んだアカウントはまだ分からない)         | `welcome-lost-connection`                                   | もう一度試すと、アカウントを選ぶページを開く                                                                                                                                            |
| Google のあと、HONOME とのやり取りの途中で電波が切れた             | `URLError` の切れた種類                                            | `welcome-lost-connection`                                   | もう一度試す (同じ試みと ID トークン)。期限が近ければ `login_hint` で開き直す                                                                                                           |
| サーバーが答えない、エラー、15 秒を超えた                          | 時間切れ、5xx、429                                                 | `welcome-server-down`                                       | もう一度試す                                                                                                                                                                            |
| アカウントを作り終えてから、答えを返す前に切れた                   | 端末は「切れた」として受ける                                       | `welcome-lost-connection`                                   | もう一度試すと、同じ試みで、同じアカウントの新しいセッションが返り、「作成しました」も同じ。前のセッションは取り消す。同意は重ならない                                                  |
| ログインの途中でアプリが落ちた、閉じた                             | キーチェーンに鍵がないか、`signed_in_account` と合わない           | 閉じる前の画面 (トーストなし)                               | もう一度押せば、新しい試みで同じアカウントに入る。届かなかった鍵は使われずに切れる                                                                                                      |
| 入り直しで、前と違うアカウントを選んだ                             | 端末で `sub` を比べる。サーバーも 409 `other_account`              | `expired-other-account`                                     | 前のアカウントを選び直す (`login_hint`)、またはログアウト                                                                                                                               |
| 2 台から同時に、はじめてログインした                               | -                                                                  | どちらも `days-signed-in` (作成したのは片方だけ)            | 一意の制約とやり直しで、1 つのアカウントになる                                                                                                                                          |
| アクセストークンが通らない (期限、時計のずれ、通信の遅れ)          | 401 `access_token_invalid`                                         | 出さない                                                    | 更新して送り直す                                                                                                                                                                        |
| サーバーがログインを取り消した、365 日使わなかった                 | 更新が 401 `session_revoked`、`session_expired`                    | `expired-default`                                           | Google でログイン (入り直し)                                                                                                                                                            |
| 鍵の更新の答えが届かなかった                                       | 端末が同じリフレッシュトークンで送り直す                           | 出さない                                                    | サーバーが、届かなかった次の鍵を取り消し、新しい組を出す (次の鍵が使われていない間はいつでも)                                                                                           |
| リフレッシュトークンの使い回し (盗まれた見込み)                    | 取り消した鍵が来た、次の鍵が使われたあとに前の鍵が来た             | `expired-default`                                           | Google でログイン                                                                                                                                                                       |
| ログアウトの途中でアプリが落ちた                                   | `signed_in_account` がなく、キーチェーンに `session` がある        | `welcome`                                                   | 次の起動で、鍵を取り消し待ちに移して消す                                                                                                                                                |
| A の通信の答えが、B でログインしたあとに届いた                     | 世代が違う                                                         | 出さない                                                    | 捨てる。A の新しい鍵なら取り消し待ちに移す                                                                                                                                              |
| バックアップから新しい端末に戻した                                 | `signed_in_account` があり、キーチェーンに `session` がない        | `expired-default`                                           | 前のアカウントでログイン                                                                                                                                                                |
| 入れ直した                                                         | 端末のデータベースのファイルがない (キーチェーンの古い鍵は消す)    | `welcome-default`                                           | 同じ Google のアカウントで入れば、前のアカウントに戻る                                                                                                                                  |
| 端末のデータベースが読めない                                       | 開けない、移し替えられない                                         | キーチェーンのセッションがあれば `tabs`、なければ `welcome` | 読めないファイルは脇へ移す。新しく入れた扱いにしない                                                                                                                                    |
| ロックが解ける前に起動した                                         | `errSecInteractionNotAllowed`、ファイルの保護                      | 起動の画面のまま                                            | ロックが解けたら判断し直す。何も消さない                                                                                                                                                |
| ログイン済みで、電波がない、サーバーが答えない                     | 裏の確かめが失敗する                                               | タブのまま (何も出さない)                                   | 次に前へ戻ったときに確かめる                                                                                                                                                            |
| 古いビルド                                                         | 403 `client_too_old`、`/v1/app/status` の `too_old`                | `update-default`、`update-direct`                           | アップデートする。運営が `min_build` を下げれば、次に確かめたときに消え、元の画面に戻る                                                                                                 |
| 落ちたときの記録を送れない、2 度送った、持ち主が決まらない         | 送りの失敗、`report_hash` が重なる、ログインの期間に入らない       | 出さない                                                    | 置いたまま次に送る。重なったものは 1 つにする。持ち主の決まらないものは送らない                                                                                                         |
| ログインの最中に Duo を開け閉めして、OS のシートが閉じた           | セッションが終わる (未確認)                                        | `welcome-cancelled` (確かめて決める)                        | ボタンを押し直す                                                                                                                                                                        |
| 本番のサーバーが止まった                                           | 外からの見張りが 2 回続けて失敗し、作り手のメールとスマホに届く    | ログイン済みはタブのまま。ログインは `welcome-server-down`  | 直前に出した Worker が原因なら `server-rollback`。データベースなら下の 3 行                                                                                                             |
| データベースの 1 台が故障した                                      | 見張りと `/v1/health`                                              | ログイン済みはタブのまま。ログインは `welcome-server-down`  | PlanetScale の復旧を待つ。復旧するまで、ログインと同期が止まる。長引くときは「戻す手順」で、時点を指定して新しいブランチに戻す (直前の数分を失うことがある)                             |
| データベースの大きさを替えた、保守で再起動した                     | Worker の問い合わせのエラー (数秒から最長 30 秒)                   | 出さない。ログインの最中なら `welcome-server-down`          | 503 `unavailable` を返し、端末が送り直す (上の「受け方」)                                                                                                                               |
| 移し替えの誤りや操作の誤りで、データが壊れた                       | エラーの増加、`db-dump-verify`、作り手の報告                       | 戻す間は、ログインが `welcome-server-down`                  | 上の「戻す手順」。壊れる前の時点に戻し、戻す前のセッションを取り消し、みなにもう一度ログインしてもらう。戻した時点よりあとの変更は失う (元のデータベースが読めれば、手で見比べて当てる) |
| PlanetScale のデータベースごと消えた、アカウントを失った           | 見張りと `/v1/health`                                              | 同上                                                        | GCS の毎日の写しから新しい Postgres に戻す。最後の写しよりあとの変更は失う                                                                                                              |
| 戻した時点よりあとに作ったアカウントの人が、次にログインした       | 鍵の更新が `session_revoked`、入り直しが 404 `account_not_found`   | `expired-default` のあと `welcome-default`                  | ようこそから、もう一度同意して始める (新しい番号のアカウント)                                                                                                                           |
| Google の公開鍵が取れない                                          | 公開鍵の取得の失敗                                                 | `welcome-server-down`                                       | もう一度試す。Google が戻れば通る                                                                                                                                                       |

## テスト

- **共有の事例** (TypeScript と Swift で同じ事例を流す。形は [`README.md`](../../tech/README.md) の「共有の事例」):
  - `effectiveConsent` (`packages/domain`): ようこその同意だけ、ようこそから入り直して足した、設定で止めたあとにようこそから入り直しても戻らない、止めたあとに設定で戻した、新しいバージョンに同意した、古いまとまりで入り直しても確かめたバージョンが下がらない
  - `signInOutcome` (`packages/domain`): 試みを作る前か、Google の前か後か、`NWPathMonitor` の状態、Google の戻り、`URLError` の種類、HTTP の番号と `code` から、`cancelled`、`failed`、`offline`、`lostConnection`、`serverDown`、`otherAccount`、`update`、`expired`、`retryWithSameAttempt` のどれにするか
  - `launchDecision` (`packages/domain`): 上の「起動のときの判断」の表の各行
  - `diagnosticOwner` (`packages/domain`): ログインの期間と記録の時刻から、送るアカウントか、送らずに置くか
  - `uuidV7` (`packages/domain`): 時刻 (ミリ秒) と乱数のバイトを渡すと、決まった文字列になる。バージョンとバリアントのビット
  - `noticeEmail` (`packages/design`): 28 字までのアドレスはそのまま、超えたら @ の前の名前の途中を「…」にし、@ からあとは縮めない、@ のあとが長いとき、@ の前がとても短くドメインがとても長いとき (@ が 2 つにならない)。SE、Duo の外の画面、大きな文字で帯の 2 行に収まるかは、事例ではなくスクショで見る
  - `welcomeFrame` (`packages/design`): 上の「ようこその映像」の採る条件の時刻と、止めた・流し直した姿
- **サーバーのテスト** (`node:test`。`task test` で流す):
  - PGlite (1 本のつなぎ): 同じ試みの送り直しで、アカウントと同意が増えず、`createdNow` が同じで、前のセッションが取り消され、生きているセッションが 1 件。15 分を過ぎた送り直しは 410。入り直しで違う `sub` なら 409 で、試みのほかは何も書かない。入り直しの判断が送り直しの扱いより先。試みの期限、秘密の違い、`nonce` の違い、同じ試みで違う `sub`。アドレスが変わったら、同じアカウントのまま新しくなる。鍵の更新 (ふつう、答えが届かなかった送り直しで次の鍵が取り消されて新しい組が出る、何時間もあとの送り直しでも次の鍵が使われていなければ通る、次の鍵が使われたあとの前の鍵でセッションごと取り消す、取り消した鍵でセッションごと取り消す、365 日で切れる、取り消したセッションのアクセストークンが `access_token_invalid`)。取り消し (いまの鍵、1 つ前の鍵、知らない鍵、もう取り消した鍵がどれも 204)。同意のまとまり (知らないまとまりは 422、4 件がそろう、`seq` の順)。最低のビルド番号 (403、`/v1/app/status` は写し持たない、`/v1/health` と `/v1/dev/*` は止めない、開発の書き換えが 15 分で戻る)。落ちたときの記録 (許す項目の外を断る、`report_hash` をサーバーが計算する、アカウントごとの重なり、512 KB を超える 1 件)。有料の入口。入り直しで覚えたアカウントがないと 404 `account_not_found`。ログに、メール、名前、写真の URL、鍵、ID トークンの文字列が、ふつうの道と例外の道のどちらでも出ない。`X-Request-Id` の振り直し。`X-HONOME-Fault` とテストの発行元を、本番の設定では読まない。本番のクライアント ID の ID トークンを開発の設定で、開発のものを本番の設定で断る。移し替えの鍵のファイルと、2 度流しても変わらないこと。Google の ID トークンは、テストの中で作った鍵と公開鍵の一覧で署名して確かめる (Google に送らない)
  - CI の Postgres (独立した 2 本のつなぎ): 2 台から同じ `sub` で同時にようこそから入ると、アカウント 1 件、セッション 2 件、同意 8 件、ログインの手段のないアカウント 0 件 (あとのほうが一意の制約に当たってやり直す)。同じ試みを同時に 2 本送ると、アカウント 1 件、同意 4 件、生きているセッション 1 件。同じリフレッシュトークンで同時に 2 本送ると、生きている鍵が 1 本だけになる。更新と取り消しを同時に送る。答えが逆の順で届く場合
  - 開発の Worker (`server-dev` のあと): 上の「本番へ出す」の確かめの一式
- **iOS の単体テスト** (`task test:ios`。Mac で流す): 起動のときの判断 (表の各行。ログインとログアウトの「書く順」の各所で閉じたときに、閉じる前の画面か、ログアウトのままになること)、キーチェーンとデータベースの書き込みの失敗、Security に渡す検索条件と戻り値の扱い、管理役の世代 (A の答えを止めておき、ログアウトして B でログインしたあとに成功と失敗を返す)、ログインの URL の引数 (`prompt` と `login_hint` の付け分け)、PKCE (RFC 7636 の付録の値)、更新を 1 本にまとめる、落ちたときの記録の取り出し (許す項目だけ、`UInt64` を文字列で) と持ち主の判断と分け方、`appAccountToken` を作れる、`packages/api` の見本を読める、配ったビルドの見本を読める
- **iOS のシミュレータで流す単体テスト** (`HONOMEKit-Package` スキームの `HONOMEAccountTests`): ブラウザーの二重の戻りと表示元の窓、MetricKit の記録から許す項目だけを取り出す処理を確かめる。
- **iOS の UI テスト** (`task test:ios:ui`): テストのためだけのビルドの設定 (`HONOME_UI_TESTING`。シミュレータのビルドにだけ付け、`task ios:install` と配るビルドでは付けない。付いていれば install の道具が止まる) で組む。この設定では、API の宛先を `https://api.invalid` にし、すべての通信をアプリの中の差し替え (`URLProtocol`) で受け、外へ出さない。起動の引数 `-uiTestState signedOut | signedIn | expired` で状態を選ぶ。段 0 の UI テスト (`PlaceTests` など) は、`signedIn` で流し、毎日使うビルドの状態の復元の確かめを保つ。CI で、テストの間に、差し替えの外へ出ようとした要求が 0 件であることを確かめる。仕様書の「読み上げのラベル」を読み出して確かめる。ログアウトの確かめでキャンセルすると同じアカウントのままであることを確かめる。差し替えが想定していない宛先や道は、送らずに記録する。アカウントの UI テストで差し替えの応答数が 1 件以上、遮断した要求が 0 件であることを読む。
  - アカウントのテストは新しいウィンドウから始める。居場所の復元テストは、アプリを裏へ回し、対象のプロセスだけを終了してから開き直す。OS が裏で終了したときの場面を再現するため。
- **実機で試すこと** (実機の工程の確かめの元。PM が選ぶ): アプリの削除と入れ直し、App の取り除き (Offload) と入れ直し、上書きのインストール、iCloud のバックアップから別の端末への戻し、機内モード、VoiceOver を入れての知らせの読み上げ (回数とフォーカスの移り)、ようこそを 10 分開いたままの熱と電池
- **実装のスクショ** (モックと同じ id で撮る): `task stage:shoot-ios -- 1` で、`stage.json` の `mock.groups` の id を、`welcome-google` のほかすべて撮る。撮った画像は `shots/impl/<id>.jpg`
- **写る情報**: パターンはメモリの中の見本のデータで開くので、実装のスクショと UI テストの添付画像に、本物のアドレスと Google のアカウントの番号は写らない。開発用の画面と実機の確かめの画像を段のフォルダに入れるときは、アドレスとアカウントの ID が伏せてあることを確かめる (段を閉じると、段のフォルダは公開のリポジトリの記録に移るため)

## 確かめること (法務と契約)

実装の工程で確かめ、結果を PM に渡す。

| 確かめること                                                                                                                                                                                                                                                                                                                                                                                                                            | いつまでに                                                                                                   |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| 外国にある事業者に預ける情報の扱い (個人情報保護法)。Cloudflare、PlanetScale、Google はどれも米国の会社で、置き場には日本の外 (Workers Logs、R2 の `apac`) もある。各社の契約で、預けた情報を事業者が扱うか (扱わない約束と、入れない仕組みがあるか) を読み、外国の第三者への提供に当たるか、安全管理の中で外国の環境を知って書くことで足りるかを判断する ([個人情報保護委員会の Q&A](https://www.ppc.go.jp/all_faq_index/faq1-q12-4/)) | 本番に作り手のアカウントを作る前に、仮のプライバシーポリシーに会社と国を書く。判断は段 18 で家族に配る前まで |
| PlanetScale の規約の、電気通信のサービスを運営・提供するための利用の制限。段 18 の友だちどうしのメッセージが当たるか ([規約](https://planetscale.com/legal/agreement))                                                                                                                                                                                                                                                                  | 段 18 の技術の前                                                                                             |
| 各社の契約を法人へ移す承諾 (上の「名義と、法人へ移す 2 つの道」)                                                                                                                                                                                                                                                                                                                                                                        | 移す先の法人が決まったとき                                                                                   |
| Pexels の素材を、アプリの背景の映像として入れてよいか                                                                                                                                                                                                                                                                                                                                                                                   | 素材を決めるとき (実装の前)                                                                                  |
| Google のブランドの確認 (下の「前の決めごととのずれ」の 6)                                                                                                                                                                                                                                                                                                                                                                              | 段 18 で家族に配る前                                                                                         |

## 仮のプライバシーポリシーに足すこと

仕様書の決まり (仮のプライバシーポリシーの中身は、この段でサーバーと端末が実際に預かるものと合わせる) に沿い、実装で、本番に作り手のアカウントを作る前に、仮のプライバシーポリシー (`packages/copy` の `legal`) に次を書き足し、バージョンを上げる。言葉は PM が書く。

1. 預ける会社と国: Cloudflare (米国。サーバー、ログ、写真。置き場は日本に限らない)、PlanetScale (米国。データベースは AWS の東京)、Google (米国。ログインの設定、見張り、毎日の写しは東京)
2. サーバーの記録 (ログ): 時刻、アカウントの ID、機種の OS とアプリのビルド番号と配り方、ログインとバージョンの確かめのときだけ通信元の IP アドレス。7 日で消える
3. ログインの記録 (セッションと試み): 作った日時、最後に使った日時、OS、ビルド番号。試みは 1 日、セッションはログアウトか取り消しから 30 日で消える
4. 落ちたときの記録: 落ちたときにログインしていたアカウントと結び付けること、中身 (機種、OS、アプリのバージョン、落ちた場所)、受けてから 1 年で消えること
5. 同意の記録: 使い道ごとに、どのバージョンの文に、いつ同意したか (押した端末の時刻と、受けた時刻)
6. 写しの期間: データベースのバックアップと毎日の写しは 30 日持ち (毎日の写しは誰にも消せない形)、消した情報も最長 約 1 か月は写しの中にあってから消える (決めてほしいことの 3 の答えで変わる)
7. 使い方の記録は、段 2 から 1 年 (いまの「記録を始めたら預かるもの」のまま)

## 一般的でない作り込み

小さな個人向けのアプリで一般的なところより作り込むものを、ここに並べる ([`README.md`](../../tech/README.md) の「進め方の前提」。作り手の判断、2026-12-22)。技術の OK は、この一覧を入れることも含めた OK にする。「技術のタブ」と書いたものは、作りや運用や預かる情報に関わるので、カルテの技術のタブの最後の要点にも、作り手が読んで分かる言葉で並べる。ほかはコードの中の作りなので、ここだけに書く。

1. **ログインの試みをサーバーが先に出す** (技術のタブ): ふつうは、端末が Google の ID トークンをサーバーに送るだけ。サーバーが試みと一度限りの `nonce` を出し、試みの秘密を端末だけが持つことで、盗まれた ID トークンの使い回しを断り、答えが届かなかった送り直しでアカウントと同意が二重にならないことを、試みの 1 行で決められるため
2. **世代つきの持ち主 (`SessionTicket`) で、古い答えを捨てる**: ふつうは、管理役 (actor) で要求を 1 本ずつにするところまで。ログアウトや別のアカウントでのログインの最中に届いた、前のアカウントの更新やログインの答えで、前のアカウントの鍵や表示が戻るのを防ぐため。手間は小さい
3. **落ちたときの記録の持ち主を、ログインの期間 (`sign_in_periods`) で決める**: ふつうは、送るときにログインしているアカウントに付ける。MetricKit の記録は次の日などに遅れて届き、送るときのアカウントが、落ちたときのアカウントと違うことがあるので、別の人の記録に付けないため
4. **同意のまとまり、アカウントごとの順 (`seq`)、文書の登録** (技術のタブ): ふつうは、同意したバージョンと日時を 1 行書くだけ。段 9 と段 20 で使い道ごとに止めたり戻したりするので、いま効いている同意を端末の時計に頼らずに 1 つに決め、どの文を見せたかを、あとから示せるようにするため
5. **別の会社 (Google Cloud) への毎日の写しを、誰にも消せない形で 30 日持ち、毎週戻して確かめる** (技術のタブ): ふつうは、データベースの会社のバックアップだけ。記録は利用者のものなので、データベースの会社のアカウントごと失ったときや、鍵を盗まれてバックアップごと消されたときにも、記録帳を失わないため。写しが本当に戻せるかは、戻してみないと分からないため
6. **本番に触れる作業を、Google Cloud の中の決まった仕事 (Cloud Run の job) にし、GitHub から入る条件を、このリポジトリと決めたワークフローまで絞る** (技術のタブ): ふつうは、GitHub Actions から鍵でそのまま触れる。公開のリポジトリの GitHub Actions のログは誰でも読めるので、接続先やエラーの中身をそこに出さないためと、エージェントが本番の鍵を持たない決まりを、鍵の置き場で守るため
7. **Google Cloud の側を OpenTofu で書く** (技術のタブ): ふつうは、小さなアプリでは画面で作る。法人へ移すときに同じ構成を作り直せるようにするためと、エージェントが変えた所を差分で確かめられるようにするため
8. **配ったビルドの API の形を写して持ち、新しいサーバーで読めるかを CI で確かめる**: ふつうは、足すだけにする約束までで、機械では確かめない。直接入れたビルドと TestFlight のビルドは、古いものが長く使われるので、約束を破った変更を、出す前に見つけるため。手間は小さい
9. **同期の試作の各場面を、UI テストで 100 回くり返す**: ふつうは、場面ごとに 1 度ずつ確かめる。落ちる・切れる場面はたまにしか起きず、1 度では記録を失う不具合を見つけられないため。記録は取り戻せないので、段 2 で本物の記録を預かる前に確かめる
10. **写真を上書きできない形で受け、消す権限を、利用者の削除の求めを処理する仕事にだけ持たせる** (技術のタブ。段 2 から): ふつうは、アプリのサーバーが写真を読み書きし、消すこともできる。アプリの鍵を盗まれても、写真を消されたり差し替えられたりしないため
11. **ようこその映像を、2 つの `AVPlayer` で流す**: ふつうは、1 つで 1 本を繰り返す。品と品の間を溶かしてつなぎ、どこで止めても 1 枚の絵で止まる (仕様書の受け入れの確かめ) ようにするため

## 作り手に決めてほしいこと

カルテの `tech.asks` に書く。カルテでは、技術の OK の問いが 1 番に来るので、下の 1〜3 は 2〜4 番に出る。

1. **アカウントの番号をサーバーで 1 度だけ作り、のちの購入にも使うか** (戻せない): 推すのは、サーバーで作る。[`README.md`](../../tech/README.md) の「端末で作る UUID」と違う (下の「前の決めごととのずれ」の 1)。品と写真の ID は端末で作る
2. **契約の組み合わせと月の費用** (お金がかかる): 作り手の答えは c (本番のデータベースも 1 台。作り手の判断、2026-12-22)。上の「比べた組み合わせ」
3. **本番の情報を預ける会社と、消したあとも写しに一定の間あることの扱い** (外との約束、戻せない): 推すのは、3 社に預け、データベースのバックアップと毎日の写しを 30 日 (毎日の写しは誰にも消せない形で) 持ち、消した情報も写しの中に最長 約 1 か月あることを、仮のプライバシーポリシーに書く。ほかの案は、写しを消せなくする設定をしない (b)、写しを持つ間を 14 日にする (c)。GCS の保持の固定は、1 度すると外すことも縮めることもできないため、ここで聞く

作り手に頼むこと (アカウント、プロジェクト、鍵) は、カルテの `requests` に、何を、どの名義で、いつまでに、を書く。いま要るもの (日数のかかる Cloudflare の登録) だけを技術の工程に、ほかは要る工程 (実装、実機) に置く。

## 実装と実機でお願いすること

スキルの決まり (お願いは、その工程で要るときに、その工程の `requests` に書く) に沿い、ここに置いておき、PM が工程に入るときにカルテの `impl.requests` と `device.requests` に移す。

実装の工程 (`impl.requests`):

1. (実装の工程のはじめに) Google Cloud で、運用のアカウントで支払いのアカウントと、開発のプロジェクトを 1 つ作り、月 1,000 円で予算の知らせを付ける (作り手の個人の名義。組織は作らない)。そのあと Cloud Shell (ブラウザの中の端末) で、エンジニアが渡すスクリプトを 1 度流し、エンジニアが渡す手順で、開発用のアプリ (.dev) の Google のログインの設定を作る
2. (実装の工程のはじめに) Cloudflare の「HONOME 開発」のアカウントを、Workers の有料のプラン (月 5 ドル) にする
3. (実装の工程のはじめに) PlanetScale に運用のアカウントで組織を 1 つ作り (作り手の個人の名義)、支払いを入れ、東京 (AWS の ap-northeast-1) に開発のデータベースを、いちばん小さい型の 1 台 (月 5 ドル) で作る。エンジニアが渡す手順で、開発のデータベースだけに効く鍵を作る
4. (実装の工程のはじめに。鍵の置き場が git に入らないことをエンジニアが確かめたと伝えてから) 開発の鍵 (Cloudflare の開発のアカウントの鍵、PlanetScale の開発のデータベースの鍵とパスワード) を、エンジニアが指定する、この Mac の git に入らないファイルと、GitHub の development の環境 (試すための環境の鍵の置き場) に置く。チャットには貼らない。この Mac の道具 (gcloud、wrangler、PlanetScale の道具) には、本番に触れるアカウントでログインしない
5. (本番へ出す前。エンジニアが声をかけたら) Cloudflare に本番のアカウント「HONOME」を作り (登録から 7 日たっていること)、Workers の有料のプラン (月 5 ドル) にする
6. (本番へ出す前。エンジニアが声をかけたら) Google Cloud に本番のプロジェクトを作って月 1,000 円で予算の知らせを付け、Cloud Shell でエンジニアが渡すスクリプトを流し、毎日使うアプリの Google のログインの設定を作る (アプリを見分ける番号 (Bundle ID) はエンジニアが渡す)。段 2 で個人の Apple Developer Program に申し込んだら、そのアプリの設定を同じプロジェクトに足す
7. (本番へ出す前。エンジニアが声をかけたら) PlanetScale に本番のデータベースを東京に作る。いちばん小さい型の 1 台 (月 5 ドル。決めてほしいことの 3 の答え) にする。毎日のバックアップを 30 日持つ設定を足し、エンジニアが渡す手順で、本番のデータベースだけに効く運用の鍵を作って、Google Cloud の秘密の置き場 (Secret Manager) に入れる
8. (本番へ出す前。エンジニアが声をかけたら) GitHub のリポジトリに、本番へ出すための環境 (production、production-config、production-ops) を作り、承認する人を作り手に、出せる枝を main だけにし、管理者の承認の省略を許さない設定にする。本番の鍵は、エンジニアが渡す一覧のとおり、そこと Google Cloud の秘密の置き場にだけ入れる
9. (本番へ出す前。エンジニアが声をかけたら) スマホに Google Cloud のアプリを入れて運用のアカウントでログインし、エンジニアがわざと出す障害の知らせが、メールとスマホの両方に届くことを確かめる。運用のアカウントを失ったときに備え、Google Cloud、Cloudflare、PlanetScale、GitHub に、2 人目の管理者として作り手のふだんのアカウントを足す

実機の工程 (`device.requests`):

1. (実機の工程の前までに) 前と違うアカウントで入ったときの確かめに使う、2 つ目の Google のアカウントを用意する。いつものアカウントのほかに持っていなければ、確かめ専用に作ってもよい。用意できたかを答える (アドレスは書かない) (答えの欄を出す)

## 前の決めごととのずれ

1. **アカウントの ID を作る所**: [`README.md`](../../tech/README.md) の「段 0 と段 1 で固めるもの」は、「アカウントと ID (端末で作る UUID。電波がなくても作れ、送り直しても重ならない)」と、アカウントも端末で作るように読める。この仕様は、アカウントの ID をサーバーで作る (上の「ID」の理由)。記録の ID は端末で作るまま。作り手の答え (決めてほしいことの 1) のあと、段を閉じるときに README の行を「アカウントの ID はサーバーで作る UUID。記録の ID は端末で作る UUID」に書き分ける
2. **ようこその映像の時刻の正**: 仕様書は「秒、溶かしの長さ、緩む速さの正はモックの `film.ts`」とする。iOS が同じ値と計算を読めるよう、値と計算 (`liveFrame`、`restEnd`、`frameAt`) を `packages/design` の `welcomeFilm` に移し、モックの `film.ts` はそこから読む形にする。[`README.md`](../../tech/README.md) の「共有のライブラリ」(値の正は `packages/` に 1 つ) に寄せる。実装のときに、仕様書のその行を書き換える
3. **パターンの見本のデータ**: モックの `apps/spec/src/mock/accounts.ts` の架空のアカウントと表示するバージョンを、新しいパッケージ `packages/fixtures` に移し、iOS と同じ元にする。上と同じ理由。見本のアドレスは、いまはモックのまま移す
4. **仮のプライバシーポリシー**: 上の「仮のプライバシーポリシーに足すこと」。外国の事業者に預けることの扱いは、[`open-questions.md`](../../open-questions.md) の「法務」では段 18 で確かめることになっているが、段 1 から本番の情報を預けるので、上の「確かめること」で段 1 から確かめる。`open-questions.md` の「法務」に、PM が書き足した
5. **`welcome-google` の実装のスクショ**: 撮らない (上の「パターンを id で開く方法」)。カルテの書き出しの道具 (`stage-flow` の `build.mjs`) は、実装の工程で `shots/impl/<id>.jpg` がないと warning を出すので、`impl.notes` に「撮らない」と書いた id を、画像がなくても warning にせず、画像の代わりに理由を出す形にすることを、PM に頼む。→ PM が `impl.skip` (撮らない id と理由) を足し、`welcome-google` をそこに移した
6. **Google のページに出るアプリの名前 (気になる点)**: モックの Google のページは「「HONOME」に移動」と出す。Google は、ブランドの確認を通すまで、アプリの名前やロゴを出さないことがある。確認には、確かめたドメインに置いたホームページとプライバシーポリシーが要る ([ブランドの確認](https://support.google.com/cloud/answer/15549049))。ドメインは法人の名義で取ることになっている (作り手の判断、2026-12-13) ので、段 1 では Google のページに HONOME の名前が出ないことがある。作り手の判断は変えず、実装で何が出るかを確かめ、モックと違えば実機の工程で作り手に見せる。家族に配る段 18 の前に、ドメインを取るときにブランドの確認を申し込む。`openid email` だけなら、確かめていないアプリの警告の画面は出ない ([Google のヘルプ](https://support.google.com/cloud/answer/7454865))
7. **試みを作るときにサーバーが答えない場合**: 一度限りの `nonce` をサーバーが出すので、「Google で続ける」を押したときにサーバーが答えなければ、Google のページを開く前に「サーバーにつながりません」(`welcome-server-down`) が出る。仕様書の表は、この知らせを「Google でアカウントを選んだあと」とするので、PM に仕様書への書き足しを頼む。→ PM が仕様書に書き足した
8. **選んだアカウントが分からないときの「もう一度試す」**: Google とのトークンの交換の途中で切れると、選んだアカウントがまだ分からない。このときの「もう一度試す」は、Google のアカウントを選ぶページを開く (仕様書は「選んだアカウントのまま、Google のページを開かずに」とする)。PM に仕様書への書き足しを頼む。→ PM が仕様書に書き足した
9. **ログインの途中でアプリを閉じたとき**: 次に開いたときは、閉じる前の画面 (ようこそ、ログインが切れた) を、トーストなしで出し、続きを引き継がない。サーバーがログインを済ませていても、もう一度押せば同じアカウントに入る。引き継ぐ作り (済んだ試みの結果を聞く道と、端末の操作の記録) は、小さな個人向けのアプリでは一般的でないため入れない。→ PM が仕様書を書き換えた
10. **Duo の開け閉めで OS のシートが閉じたとき**: 仕様書は開け閉めで状態を保つとするが、OS のシートが閉じたときは、キャンセルと見分けられないかぎり「ログインをキャンセルしました。」を出す (実機で確かめて決める)。→ PM が仕様書に書き足した
11. **データベースを戻したあと**: 戻す手順で、戻す前に生きていたセッションをすべて取り消すので、みな一度「もう一度ログインしてください」(`expired-default`) から入る。戻した時点より前からあるアカウントの人は、前のアカウントに戻り、記録は失わない。→ PM が仕様書に書き足した。戻した時点よりあとに作ったアカウントの人のことは、下の 14
12. **落ちたときの記録の種類**: 段 1 では落ちた記録だけを送り、固まった記録などは端末に置く (仕様書の「落ちたときの記録」の範囲のまま)
13. **モックの `email.ts`**: @ の前がとても短くドメインがとても長いと、@ が 2 つになることがある。共有の `noticeEmail` に移すときに事例を足して @ が 2 つにならない形にし、モックもそれを読む形にする
14. **戻した時点よりあとに作ったアカウントの人**: データベースを戻したあと、手で戻さなければ、その人は「もう一度ログインしてください」(`expired-default`) から「Google でログイン」を押すと、覚えたアカウントがサーバーにないので、トーストなしでようこそ (`welcome-default`) に移り、もう一度同意して新しいアカウントを作る (上の「バックアップと戻し方」)。→ PM が仕様書に書き足した。戻したあとの扱いは作り込まないと作り手が決めたため、トーストは出さない。その人の端末の記録の扱いは段 2 で決める
15. **`sub` がどのクライアント ID でも同じことの確かめ (PM への問い)**: 仕様書の受け入れの確かめ (サーバーの土台) は、「同じ Google のアカウントの `sub` が、どのクライアント ID でも同じ」とする。段 1 のクライアントは、本番と開発で 1 つずつで、データベースも分かれているので、比べるには本番と開発の両方を読む仕事が要る。一般的でないので作らず、Google の説明に拠る (上の「実装で確かめること」)。本番にクライアントを足す段 2 で、同じ Google のアカウントで入ると「ログインしました」が出て前のアカウントに戻ることで確かめる。受け入れの確かめのその行を、段 2 に移すかを PM に聞く
16. **使い方の記録を作る段**: [`schedule.md`](../../schedule.md) の段 1 の「技術」は、使い方の記録を段 1 で固めるものに挙げる。この仕様は、仕組みも段 2 で作る (上の「使い方の記録」)。段 1 で決めるのは、アカウントと結び付けること、受ける名前の決め方、持つ間だけ。段を閉じるときに、PM が schedule.md の段 1 と段 2 の「技術」を書き分ける
