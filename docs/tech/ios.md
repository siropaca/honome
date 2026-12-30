# 本番の iOS のアプリの作り

> **状態: 合意**。段 0 の技術で決め、作り手の OK をもらった (2026-12-16)。段 0 の実装と実機の工程で決めた細部 (帯の間と幅を OS に任せること、iOS 27.2 の Duo を開いたときの直し、落ちたときの報告が直接入れた版に届くこと) と、段 1 で変わったことを足してある。経緯は末尾。

**ログイン、アカウント、設定、ようこその作りは、[`ios-account.md`](ios-account.md) に分けてある。**

本番の iOS のアプリ (`apps/ios`、SwiftUI) をどう作るかの決まりと理由。前提は [`README.md`](README.md)。共有のライブラリ (`packages/`) を正にする決まりと共有の事例は、Android にも当たるので、[`README.md`](README.md) の「共有のライブラリ」に置く。動かし方 (コマンドと手順) は [`apps/ios/README.md`](../../apps/ios/README.md)。画面に出すもの、流れ、言葉の正は仕様のモックと [`../ux`](../ux/README.md)、見た目の決まりは [`../design`](../design/README.md) にあり、ここには、それを iOS の部品でどう作るかと、作る道具を書く。長さの単位の pt は、iPhone 16 Pro で 1pt が約 0.17mm。

## 作るもの

### 画面 (SwiftUI)

- **骨組み**: `TabView(selection:)` に 4 つの `Tab(value:)` を並べ、帯は `tabViewBottomAccessory` に置く (iOS 26.0 から。[Apple のドキュメント](<https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(content:)>))。タブバーと帯は OS の部品で作り、Duo の右の帯への移り、ガラス、選んだタブの動き、長押しの拡大は OS に任せる (作り手の判断、2026-12-16。[`../ux/navigation.md`](../ux/navigation.md) の「タブ」)。選んだタブの金は `.tint` で OS に渡す。スクロールでタブバーを縮めること (`tabBarMinimizeBehavior`) と、帯の 2 つの形 (`TabViewBottomAccessoryPlacement`) は段 4 で入れ、それまでは修飾子を付けない既定のままにする。既定では、長い一覧を下へスクロールしても、タブバーは縮まない (iPhone 17 Pro のシミュレータ)
- **タブの名前**: どの端末でも、タブは `Label` (名前と記号) に `.labelStyle(.iconOnly)` を付けて、記号だけにする (作り手の指摘、2026-12-12。[`../ux/navigation.md`](../ux/navigation.md) の「タブ」)。UI テストは、この名前でタブのボタンを探す
- **長押しの拡大 (Large Content Viewer)**: 文字の大きさが「さらに大きな文字」(AX1〜AX5) のときだけ `iconOnly` を外し、記号の下に名前を出す (`dynamicTypeSize.isAccessibilitySize` で切り替える。作り手の判断、2026-12-16)。その大きさの人がタブを長押しすると、OS が真ん中に記号と名前を大きく出す。見た目が変わるのは、その大きさを選んだ人だけになる
  - `iconOnly` のままだと、長押しの拡大に記号だけが出て、名前が出なかった (シミュレータの AX5)。このとき OS のタブの項目 (`UITabBarItem`) の名前は空だった。`Label` の外側に `.accessibilityShowsLargeContentViewer { Label(…) }` を付けても、タブバーの中では効かなかった。`Label` のままにすると、タブバーの高さは変わらずに名前が出て、拡大にも名前が出た
  - 「さらに大きな文字」より小さい大きさ (xxxL まで) では、OS は長押しの拡大を出さない
- **タブバーと帯の寸法**: OS が決める。高さを変える公開の手段はない。iOS 27.3 の SDK のヘッダで、UIKit の `UITabBar` にあるのは項目の並べ方 (`itemPositioning`、`itemWidth`、`itemSpacing`) だけで、SwiftUI の `TabView` にも高さの指定はなかった。記号だけにしても名前を添えても、タブバーの高さは変わらない。仕様のモックのタブバーと帯は、iOS 27.3 のシミュレータで測った次の OS の値に合わせる (`apps/spec/src/shell/barLayout.ts`。作り手の判断、2026-12-16)

  | 端末 (pt)                | タブバー                 | 帯              | 帯とタブバーの間 | 下の端から | 左右 |
  | ------------------------ | ------------------------ | --------------- | ---------------- | ---------- | ---- |
  | iPhone 17 Pro (402×874)  | 高さ 62                  | 高さ 48         | 8                | 21         | 21   |
  | SE (375×667)             | 高さ 62                  | 高さ 48         | 8                | 21         | 21   |
  | Duo の外の画面 (466×678) | 右の帯に縦に立つ (幅 48) | 幅 290、高さ 48 | -                | 24         | -    |
  | Duo の開いた縦 (669×951) | 幅 400 で真ん中、高さ 62 | 幅 400、高さ 48 | 8                | 21         | -    |
  | Duo の本の形 (951×669)   | 右の帯に縦に立つ (幅 48) | 幅 775、高さ 48 | -                | 24         | -    |
  - 帯とタブバーの間と、帯の幅も OS が決める。SwiftUI (`tabViewBottomAccessory` と `tabViewBottomAccessoryPlacement`) にも UIKit (`UITabAccessory`) にも、間と幅を変える公開の手段はない (iOS 27.3 の SDK)。帯を自前で組めば変えられるが、標準の部品のままにする (作り手の判断、2026-12-18。[`../ux/navigation.md`](../ux/navigation.md) の「いまの食事の帯」)
  - タブの記号の大きさは、カスタムシンボルの描き方で、モックの大きさ (24 の方眼) に合わせる (下の「packages から Swift へ」の「記号」)
  - OS の部品なので、OS の更新でガラスの見た目や寸法が変わることがある。そのときはモックの値を OS に合わせる (下の「失敗と境目」)

- **帯**: ＋ に何もさせない間は、触感も付けない。帯の高さは文字を大きくしても変わらない。帯の文字は、拡大を 1.25 倍で頭打ちにする決まり (モックの `stripTextCap`、[`../ux/navigation.md`](../ux/navigation.md)) を守る。`HONOMEDesign` に、`UIFontMetrics.scaledValue(for:)` で大きくした値を、元の値 × 上限 (`maxScale`) と置き場の上限 (`placeCap`) で頭打ちにする仕組み (`TextScaling.swift`、`textStyle(_:placeCap:leading:)`) を置き、帯の文字に使う。上限なしで試すと、「文字を大きく」(1.35 倍) で文が 2 行で収まり、AX5 では「…」で切れた
  - ＋ の大きさは、OS が帯に与えた高さを読み (`GeometryReader`)、帯の高さ − 12pt の円にする。帯の高さは端末と置き場で変わりうるため (段 4 の小さな形など)。押せる広さは 44pt に広げる
  - ＋ の記号は SF Symbols の `plus` を Light で出す (タブバーの外のボタンの記号)。大きさは、モックの plus (24 の方眼の 5 から 19 に、丸い端) と同じ幅に描ける pt にする。SF Symbols の `plus` は pt の約 0.78 の幅に描かれ (Xcode 27.3 で測った)、モックの箱の大きさ (円の 0.52) のままだと、モックより 4 分の 1 ほど大きく出たため
  - ＋ の円は、モック (`apps/spec/src/shell/Strip.tsx`) と同じ作りにする。内側に白 30% の 0.75pt の線 (モックの `inset` の影を `strokeBorder` で)、影は明るい紙の墨 (`ink`) の 22% で、下へ 6pt、半径 8 (CSS のぼかし 16px の半分)。影の墨は、暗い紙でも明るい紙の墨にする。モックも同じで、暗い紙の墨は明るい色なので影にならないため
  - ＋ の大きさは文字の大きさで変わらないので、「さらに大きな文字」で長押しすると、記号と「記録する」を大きく出す (`accessibilityShowsLargeContentViewer`)。見た目は変わらない
- **ロゴと歯車**: 4 つのタブとも、最初のページの中の同じ行 (`DaysHeader` と `DaysSettingsButton`) に置く。日々だけがページの中に置き、ほかのタブが OS のナビの段に置くと、ボタンの高さが少し違い、タブを切り替えるたびにロゴと歯車が跳ねて見えるため。ロゴの形は `packages/design/src/logo.ts` から書き出したベクターの画像で、左の端はページの余白 (20pt) にそろえる ([`../design/patterns.md`](../design/patterns.md))
  - ロゴはページと一緒に流れる。歯車も、iPhone ではロゴと同じ行で一緒に流れ、Duo ではいつも出しておく (作り手の判断、2026-12-30。[`../design/layouts.md`](../design/layouts.md) の「右の縦の帯」)。開いた Duo の縦では、歯車だけを元の場所に留め (`settingsStays`)、上に留まる日付の細い帯より手前に重ねる
  - 開いた Duo の横と外の画面では、歯車は OS の右の帯に置く。横で食事を選んだときは、歯車をそのまま出し、戻るボタンをその下に並べる
- **大きな題**: OS の大きな題 (`navigationTitle` の large) は使わず、ページの中の文字として置く。OS の大きな題にすると、Duo の外の画面で題がナビの段に入り、ロゴが右へ押し出された。日々には置かない ([`../ux/navigation.md`](../ux/navigation.md) の「上の段のボタン」)
  - `navigationTitle` には、タブの名前を渡しておく。戻るボタンの長押しの一覧のように、OS が題を使う所のため。ナビの段には OS の題を出さない (`.navigationBarTitleDisplayMode(.inline)` で大きな題の場所を取らず、`.toolbar(removing: .title)` を、いつも付ける)
  - スクロールしてページの題が隠れたら、ナビの段の真ん中に小さな題を出す決まり ([`../design/patterns.md`](../design/patterns.md) の段の題) は、`navigationTitle` を持ったまま、ナビの段の真ん中 (`ToolbarItem(placement: .principal)`) に小さな題を置き、ページの題が見えている間は透明にする形で作る。iPhone 17 Pro では、ページの題が上へ抜けると真ん中に小さな題が出て、ロゴは左に残った。Duo の外の画面でも、上へスクロールしてナビの段が戻ると真ん中に小さな題が出て、ロゴは押し出されなかった
  - `.toolbar(removing: .title)` を、`onScrollGeometryChange` で、ページの題が見えている間だけ付ける形は使えない。スクロールの途中で付け外しが切り替わると、一覧が頭へ戻った (iPhone 17 Pro、Duo の外の画面)
- **見返す画面の頭と細い帯**: 高さは、文字の大きさでなく、戻るボタンが収まることで決める (`mealNav`)。頭では、戻るボタンと日時の間を、ボタンと時計の間と同じくらい空ける (作り手の指摘、2026-12-30)。ボタンの大きさは文字の設定で変わらないので、文字を小さくしている人の画面で、ボタンが帯から写真の上へはみ出さないようにするため。店の名前はボタンと同じ高さに並べ、文字が大きくてボタンより高くなるときだけ帯を伸ばす (作り手の指摘、2026-12-29)。OS のナビの段の高さは、開く途中や上の画面を閉じたあとに変わるので、使わない
- **一覧の写真から開く動き**: 一覧の写真は真ん中を正方形に切って見せるので、開いた先でも、写真の真ん中の同じ形の所に重ねる。写真の全体に重ねると、動きの途中で写真が二重に見える
  - 戻るボタンの場所は、開く前から決めておく。日々のナビの段は、一覧でも隠さずに、空のまま出しておく。一覧で隠すと、開く途中で段が時計の上に出てから下がり、開き終わりに戻るボタンが跳ねる。戻しかけてやめたときには、段が隠れたまま残り、戻るボタンが消える (作り手の指摘、2026-12-30)
  - 空の段は、触れても下の一覧へ通し (`DaysNavBar`)、一覧の上の余白にも数えない (`DaysRootController` の `additionalSafeAreaInsets`)。本の形と、歯車が右の帯にある組みでは、一覧と並ぶので隠す。隠すのは、動きが終わったあとだけにする (`settleBar`)
  - 開き始めるのは、その食事の記録 (メモ、写真の縦横の比) を読み終えてからにする (`choose`)。一覧はどちらも持たないので、先に開くと、行き先を決めたあとで行が増え、写真が下へずれる。読み終わらないときは、0.25 秒で開く
  - 大きい写真がまだのときは、一覧の小さい写真を広げて見せ、読めたら差し替える (`updateLoads`)。押した写真が、広がる途中で「写真を読み込んでいます...」に替わらないようにするため
  - 開く途中の時計の下の余白は、落ち着く先の値 (`openingTop`) を使う。広がる途中の画面は縮んでいて、自分の位置から測ると、開き終わりに写真が跳ねる
- **見返す画面を指で戻す**: 横へのスワイプは、写真の上も含めて、画面のどこからでも効かせる。右への動きが縦の動き以上なら戻るとみなし、ページのスクロールより先に受ける (`gestureRecognizerShouldBegin`)。OS の判定のままだと、少し斜めなだけで戻れない (作り手の指摘、2026-12-30)
  - 写真は押したときだけ拡大し、ほかの動きは受けない (`DaysReviewPhoto`)。ボタンで作ると、斜めに動かして同じ写真の上で指を離したときに、拡大が開く
  - 指で戻すときは、写真から開いた食事も、ページが指に付いて横へずれる形にする。戻るボタンでは、一覧の写真へ縮む。写真へ縮む動き (`.zoom`) のまま指で戻すと、少し斜め下への動きを OS が下へ引く動きと取り違えて、指を離したときに取り消す。横のスワイプだけを受けさせると、指に付いてこずに一気に戻り、途中でやめられない。そのため、スワイプが始まるときに `.zoom` を外し、途中でやめたら戻す (`slideInsteadOfZoom`)
  - 指を離したときに、戻るかやめるかは、OS の判定に任せる
- **上の段のボタン**: 右のボタンは `ToolbarItem(placement: .topBarTrailing)` で置く。Duo の外の画面と本の形では OS が右の帯 (時刻と電池の下) へ移し、開いた縦ではナビの段に残る (シミュレータで試した)。[`../design/layouts.md`](../design/layouts.md) の「右の縦の帯」の決まりは、この作りで出せる
- **Duo の組み**: 外の画面は幅の段 (`horizontalSizeClass`) が compact、内の画面は縦も横も regular になる。タブバーと帯を右の帯へ移すのは OS がし、タブの名前はどの組みでも記号だけなので、いまアプリが組みで切り替えるものはない。帯のある画面 (外の画面、本の形) では、OS がナビの段を上から 24pt に置き、モックの「上から 24pt 下げて始める」([`../design/layouts.md`](../design/layouts.md) の「右の縦の帯」) と合う
- **時刻と電池**: シミュレータでは、Duo の外の画面で、右の帯のいちばん上にカメラの穴があり、時刻はその下、電池はさらに下に出て、モック (上から 88pt) とほぼ合った。本の形ではカメラの穴がなく、時刻は帯の上の端に出た。モックは本の形でも 88pt に置いている。実機の見え方は、作り手の Duo で確かめる ([`../design/layouts.md`](../design/layouts.md) の「右の縦の帯」)
- **状態**: 選んだタブと、各タブのページの道 (`NavigationPath`) を、`NavigationStack` と `NavigationSplitView` の外に、画面 (scene) ごとの `@Observable` のモデル (`HONOMEShell` の `ShellModel`) で持つ。Duo を開くと 1 段多く左右に並べる組み (`NavigationSplitView`)、閉じると 1 段ずつの組み (`NavigationStack`) になるが、どちらも同じモデルから組み直すので、いまの場所が残る ([`../design/layouts.md`](../design/layouts.md) の「開いたり閉じたり、横にしたりしても、いまの場所はそのままにする」)。モデルは `@SceneStorage` に符号にして書き、OS がアプリを裏で閉じたあとも戻す。利用者がアプリを閉じて開き直すと、日々で開く ([`../ux/navigation.md`](../ux/navigation.md) の「タブ」)
- **日々のタブだけは UIKit**: 一覧は `UICollectionView`、食事を見返す画面へは `UINavigationController` で進む。何万枚の写真でも滑らかに動かし、押した写真がそのまま育つ動き (`preferredTransition` の `.zoom`) と、右への払いで戻る動きをそろえるため。タブ、帯、シート、カードはほかのタブと同じ作り。選んだ食事と一覧の位置は `ShellModel` と行き来する ([段 4 の技術仕様](../stages/4/tech.md))
  - 符号にするとき (`ShellModel.encoded()`)、書けないページ (Codable でないもの) のあるタブの道だけを落とし、選んだタブとほかのタブの道は残す。1 つのページが書けないだけで、選んだタブまで失わないため
  - スクロールの位置は、`TabView` がタブの画面を持ち続けるので残る。シミュレータで、Duo を開いた縦で検索のタブを下までスクロールしてから閉じると、外の画面でも検索のタブとスクロールの位置のまま出た
- **紙の肌理**: モックの肌理 (`apps/spec/src/components/PaperGrain.tsx` の SVG のタイル。`feTurbulence` の雑音) を、同じ元から同じバイトの PNG に書き出す。SVG の仕様にある雑音の式を Node で計算し、Node の標準の `zlib` で PNG に書く。外の描画の道具に頼らないので、どの Mac でも同じものになる。@2x と @3x を書き出し、同じ重ね方で敷く
- **起動の画面**: Info.plist の `UILaunchScreen` で、紙面の色 (`UIColorName`) の上に、ロゴの横組み (`UIImageName`。シンボル「皿と箸」が左、テキストロゴが右) を出す ([`../ux/navigation.md`](../ux/navigation.md) の「タブ」)。動きは付けず、起動にかかる間だけ出す (待ちの時間は足さない)。明暗は、色と画像のアセットで切り替わる
  - OS は画像を、安全域ではなく画面の全体の真ん中に、画像の大きさのまま出す。そこで横組みは、テキストロゴの高さが、各タブの最初のページの左上のロゴと同じ (`packages/design` の `layout.ts` の `wordmarkHeight`) になる大きさで書き出す。起動の画面から最初のページへ替わるとき、ロゴの大きさが変わらずにつながり、どの端末でも、文字の大きさを変えても同じ大きさになる
  - 起動の画面は画像に色を付けられないので、横組みは、紙面ごとの金 (明暗 × 高コントラストの 4 通り。アプリの中のロゴが使う `Color.gold` と同じ値) で描いたファイルを、画像のアセットの見え方ごとに持つ (`logoLockup`)
  - 横組みの置き方 (シンボルとテキストロゴの位置と大きさ) は、`docs/design/logo/lockup-horizontal-gold.svg` から `build-logo.ts` で `logo.ts` の `logoLockupHorizontal` に書き出し、モックと iOS の書き出しの道具はそこから描く
  - 皿の輪の隙間 (箸がまたぐ所) を、ロゴの SVG はマスクで切っている。macOS の SVG の描き方 (アセットのカタログと同じ CoreSVG) で描くと、マスクが粗く描かれて切り口がぼけた。そこで、隙間を切ったあとの輪を、塗りの形として `packages/design` の `logoPlatePieces` で計算する (輪の 1 本が 2 つに分かれ、切り口は箸の外の縁から隙間の半分だけ離れた直線)。書き出す SVG は、変形もマスクもない、塗りの形だけにする。モックも同じ形で描く
- **アプリのアイコン**: Icon Composer の形 (`.icon`) で持ち、層は皿と箸の 2 つ ([`../design/logo/README.md`](../design/logo/README.md) の「アプリのアイコン」)。墨の地は層にせず、`.icon` の地の色 (`icon.json` の `fill`) にする。明暗、色付き、クリアで、OS が地を扱えるようにするため。`fill` が `logo.ts` の墨の地と合うかは、書き出しの確かめで見る。層の SVG は `packages/design/src/logo.ts` から書き出し、手で描き直さない。層の置き方とガラスの設定だけを Icon Composer で決めて、`.icon` の中の設定 (JSON) をコミットする。CI の書き出し直しで、層が元とずれたら気づく。色付きとクリアは、Icon Composer の見本と、シミュレータのホーム画面の「カスタマイズ」で替えて撮り、実機でも見る
- **アイコンの下の名前と読み**: 表示名「HONOME」と読み「ほのめ」(`CFBundleSpokenName`) を、言葉の元からビルドの設定 (`Config/Generated/AppNames.xcconfig`) に書き出し、`Config/Info.plist` の `CFBundleDisplayName` と `CFBundleSpokenName` で使う ([`../design/logo/README.md`](../design/logo/README.md) の「アプリのアイコン」)。行き先ごとに名前が違う (開発用の版は「HONOME 開発」) ので、文字列の表ではなく行き先の xcconfig で切り替える。ホーム画面の読み上げで効くかは、Apple の文書にはっきりした説明がない ([CFBundleSpokenName](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundlespokenname)、[開発者フォーラム](https://developer.apple.com/forums/thread/734545)) が、作り手の iPhone で「ほのめ」と読まれた (2026-12-18)
- **向き**: [ADR-0005](../adr/0005-devices-and-layouts.md) のとおり、iPhone と Duo の外の画面は縦だけ、Duo の内の画面は OS に任せる。Info.plist では縦と横を許し、アプリの側で、窓の幅の段か高さの段のどちらかが compact のときは縦だけを返す (`application(_:supportedInterfaceOrientationsFor:)`)。横に持った iPhone は高さが compact になるので、幅だけを見ると横を許してしまうため。決まりは `HONOMEShell` の `WindowOrientations` に置いてテストし、窓がまだないときは Info.plist の向きのままにする。窓の段が変わったときに加え、開いたときにも読み直す (`onChange(of:initial: true)`)。iPhone を横にしても回らないこと、横に持ったまま開いても縦で開くこと、Duo の内の画面では本の形になることを、UI テスト (`DeviceTests`) で確かめる。`UIRequiresFullScreen` は付けない (Duo の内の画面で、アプリが黒い縁の中に出るため)

### パターンを id で開く方法

段のカルテには、範囲の全パターンのスクショを、モックと実装で並べる ([`../schedule.md`](../schedule.md) の「段のカルテ」)。iOS のアプリも、モックと同じ id でパターンを開き、撮れるようにする。撮り方はスキル [`stage-flow`](../../.claude/skills/stage-flow/SKILL.md) の「置き場と道具」、道具の使い方は [`apps/ios/README.md`](../../apps/ios/README.md) の「段のスクショを撮る」と「`-route` で画面を開く」。

- パターンの id と開く道 (`path`) は、モックと同じく `stage.json` の `mock.groups` を正にする。iOS の側に別の一覧を持たない
- 開発用の版 (下の「構成 × 行き先」で、行き先が開発。`INTERNAL` の旗) だけ、起動の引数 `-route "<path>"` を読む。`#if DEBUG` では分けない。撮るときもリリースの構成で組めるようにするため。道はモックと同じ書き方 (`/library?grain=0`) で、`/` と `/library` `/friends` `/search` でタブを選び、`/launch` で起動の画面、`/developer` で開発用の画面を開き、`grain=0` で肌理を消す。問い (`?` のあと) のキーは `device`、`theme`、`text`、`grain`、`t`、`nofilm` を受ける。`t` はようこその映像を止める時刻 (ミリ秒)、`nofilm=1` は静止画の見本に使う。はじめの 3 つは撮る道具がシミュレータの側で整えるので、アプリは読み飛ばす。ほかのキーがあれば起動を止める。綴りを違えて、気づかずに別のパターンを撮らないため。`-route` で開いたときは、`@SceneStorage` から戻した状態を読まず、書きもせず、動きを止め、画面が落ち着いてから撮れるようにする。最初の描画のあとに、出し終えたことを知らせるファイル (アプリのコンテナの `Library/Application Support/HONOME/PatternShown.txt` に道筋) を書く。起動の画面は `/launch` のパターンと同じ見た目で、画素では見分けられないため、撮る道具はこのファイルで、パターンが出たことを知る。アカウントとようこその道は [`ios-account.md`](ios-account.md) の「パターンを id で開く方法」
- 道の読み方は、パッケージの `HONOMEInternal` (`LaunchRoute`) に置いてテストし、窓の始まり (`HONOMEShell` の `WindowStart`。選ぶタブ、肌理、起動の画面、開発用の画面) を返す。アプリは `INTERNAL` の旗の中でだけ呼び、毎日使う版はいつも前の居場所から始める。パッケージの product はどの構成にもリンクされ、Swift の型の情報は外されないので、`LaunchRoute` の文字列は毎日使う版のバイナリにも残る (呼ばれないので動きはしない)
- 撮る道具は `apps/ios/Scripts/shoot-ios.ts` (Node の型の取り除きで動き、依存を足さない) で、`task stage:shoot-ios -- <段> [id ...]` で動かす。数分かかるので、エージェントは裏で流す。`stage.json` の shot ごとに、次をする
  - shot の `device`、`theme`、`text` (欄か、`path` の問い) は、モックの撮る道具と同じ読み方 (`.claude/skills/stage-flow/scripts/build.mjs` の `shotSettings`) で読む。欄と問いが食い違えば止まる
  - `device` から撮影専用のシミュレータを毎回作る: `phone` は iPhone 16、`pro` は iPhone 16 Pro、`se` は iPhone SE (第 3 世代)、`max` は iPhone 16 Pro Max、`duo-*` は iPhone Duo。名前に HONOME を付け、iOS は選んでいる Xcode のシミュレータの SDK の版にする。状態の段は 9:41、電池は満タンに固定する (`simctl status_bar`)
  - `theme` で明暗 (`simctl ui appearance`)、`text` で文字の大きさ (`simctl ui content_size`。`xxxl` は `extra-extra-extra-large`、`ax3` は `accessibility-extra-large`) を OS の設定として変える。アプリの中で上書きするより、OS の部品 (タブバー、状態の段) まで本物と同じに出るため
  - 起動の引数 `-route` で開き、出し終えたことを知らせるファイル (上) を待ち、続けて撮った 3 枚が同じになるのを待ってから、`simctl io screenshot` で撮り、モックと同じ倍率 (2 倍) の JPEG にして `shots/impl/<id>.jpg` に置く。ファイルか同じ 3 枚が それぞれ 60 秒で来ないとき、アプリが落ちたときは、撮らずに止まる。落ち着く前の画面を撮らないため
- シミュレータはどのチェックアウトとセッションにも 1 つなので、撮る道具は一時のフォルダ (`honome-shoot-ios/lock`) に、動いている道具のプロセスの番号を書いて場所を取り、ほかの道具が動いている間は始めない。書いた道具が死んでいれば、場所を取り直す
- 撮影専用のシミュレータは一度に 1 台だけ起動する。機種を替えるとき、撮り終えたとき、止められたとき (Ctrl-C) に削除する。既存のシミュレータには手を加えない。
- 撮る道具の待ちは、待っている間に流すコマンド (同じ 3 枚を撮る `simctl io screenshot`) にも期限を効かせる。期限が来たらそのコマンドを止め、止まってから、待ちを失敗させて撮影専用のシミュレータを削除する手順に進む。コマンドが返らないまま、期限を過ぎても待ち続け、撮る場所 (lock) を放さなくなるのを防ぐため。止まるのを待たずに進むと、撮る場所を放したあとも前のコマンドが動き、次の実行と同じ作業のファイルに書きうる。止まるのを待っても、待つのは下の猶予までに収まる。期限の前に止められたときは、期限が来ても、止められたこととして終わる (終了コードは、Ctrl-C の SIGINT なら 130、SIGTERM なら 143)
  - 止めたコマンドが 5 秒のうちに終わらないときは、SIGKILL で止める。止められたとき (Ctrl-C) も同じにする。SIGTERM を受けても終わらないコマンドが残ると、道具は待ちを抜けても、そのコマンドが終わるまで終われないため。5 秒は、止め方に手間のかかるコマンド (xcodebuild はビルドを取りやめる) が自分で終われる長さにした
  - 止めたコマンドが終わったら、そのコマンドが起こしたプロセスが標準出力を持ったままでも、道具の側のパイプを閉じる。閉じないと、そのプロセスが終わるまで、コマンドが終わったことにならないため
- Duo の閉じる・開く・横にするは、`simctl` ではできない (命令がない)。撮る道具は、UI テストの `HONOMEUITests/ScreenshotTools.swift` を流して形を替える。縦に立ててから開き具合 (`XCUIDevice.hinge`、Xcode 27.3 から。閉じて 0、開いて π のラジアン) を替え、本の形はそのあと横にする。替えたあと、画面の形 (本の形は横長、外の画面は幅が 560pt より狭い) になるのを待ってから撮る。外の画面は `--display=1`、内の画面は `--display=3` で撮れる
- `app-icon` はホーム画面を明暗で撮り、色付きとクリアのアイコンは実機で見る。`launch` は `-route /launch` で、起動の画面と同じ画面 (紙面と横組みのロゴ) を出して撮る
- シミュレータにはカメラがないので、カメラの画面は、開発用の版で用意した写真を流して撮る (カメラを作る段 2 で足す)

### プロジェクトの形 (`apps/ios`)

- `apps/ios/HONOME.xcodeproj` を 1 つ置き、ソースのフォルダは Xcode のフォルダ同期 (`PBXFileSystemSynchronizedRootGroup`) にする。ファイルを足してもプロジェクトのファイルが変わらないので、並行で動くエージェントの変更がぶつかりにくい。設定は `apps/ios/Config/*.xcconfig` に書き、プロジェクトのファイルには持たない。差分で設定の変更が読めるため
- 決まりの処理と生成したトークンと、アカウントの処理は、ローカルの Swift パッケージ (`apps/ios/Packages/HONOMEKit`) に分ける。パッケージは Mac の上で `swift test` で流せ、シミュレータを待たない
  - `HONOMEDesign`: トークン、書体、文字と余白の拡大
  - `HONOMEDomain`: 決まりの処理
  - `HONOMEShell`: 窓の居場所 (`ShellModel`)、窓の始まり (`WindowStart`)、向きの決まり (`WindowOrientations`)
  - `HONOMEDiagnostics`: 版の履歴と、落ちたときの記録の保存。画面の枠と関わらず、ファイルだけを扱う
  - `HONOMEInternal`: 開発用の版だけが使う `-route` の読み方
  - `HONOMEStore`、`HONOMEAPI`、`HONOMEAccount`: 端末のデータベース、サーバーとのやり取り、ログインと鍵。分け方は [`ios-account.md`](ios-account.md) の「モジュールと置き場」
- XcodeGen と Tuist は使わない。どちらも Xcode の新しい形 (フォルダ同期、String Catalog の記号の生成) に遅れて付いていく道具で、道具の版と Xcode の版の両方を合わせ続けることになる。フォルダ同期と xcconfig で、生成の道具が解いていた問題 (ぶつかる、読めない) は解ける。プロジェクトのファイルを手で書いても組めることは、技術の検討の試作で確かめた
- **構成 × 行き先**: xcconfig を、構成 (Debug、Release) と行き先 (開発、本番) の掛け合わせの 4 つで組む。共通の `Base.xcconfig` に、構成の xcconfig と行き先の xcconfig を重ねる。構成の名前とスキームの表は [`apps/ios/README.md`](../../apps/ios/README.md) の「構成と行き先」
  - 行き先が開発: Bundle ID の後ろに `.dev` を付け、表示名とアイコンに開発用の目じるしを付ける (名前は「HONOME 開発」、アイコンの下に朱の帯)。`INTERNAL` の旗を立て、`-route`、わざと落とす操作、記録の一覧の画面、裏の試しの画面を入れる。`#if DEBUG` ではなく旗で分けるので、Release の開発用の版でも使え、毎日使う版には入らない
  - 行き先が本番: 開発用の目じるしも旗もない。作り手が毎日使う版は、Release × 本番
  - 毎日使う版と開発用の版は Bundle ID が違うので、1 台に 2 つ並び、開発用の版を入れ直しても毎日使う版の中身は残る
  - サーバーの宛先、Google のクライアント ID、戻り先のスキームは、行き先ごとの 1 組を手元の `Local.xcconfig` に書き、行き先の xcconfig が選ぶ。`task ios:install` は、アーカイブを作ったときと同じ値かを確かめる
- **署名**: 署名のチームの ID と、そのチームで使う Bundle ID の頭は、git に入れない手元の `apps/ios/Config/Local.xcconfig` に書き、共通の xcconfig から `#include?` で読む。リポジトリは公開なので、チームの ID を載せない。書き方の見本 (`Local.example.xcconfig`) だけをコミットする。CI は署名しないので、手元の設定がなくても組める
- 設定: Swift 6 の言語モード、並行処理の検査は `complete`、`TARGETED_DEVICE_FAMILY = 1` (iPhone だけ)、Info.plist は設定から作る (`GENERATE_INFOPLIST_FILE`)、開発の言語は日本語 (`developmentRegion = ja`、`knownRegions` は `ja` と `Base` だけ)、`STRING_CATALOG_GENERATE_SYMBOLS = YES`、`SWIFT_EMIT_LOC_STRINGS = NO`、Release は `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym`。依存のパッケージは GRDB.swift だけ (足すときは前もって確かめる。理由は [`server.md`](server.md) の「足す依存」)
- プロジェクトの形式 (Project Format) は、CI の Xcode (27.0 から) で開ける版に留める
- `.gitignore` の `ios/` と `android/` は Expo のアプリの下 (`apps/mobile/ios/` など) に絞り、`apps/ios` に当てない。`xcuserdata/`、`DerivedData/`、`apps/ios/Config/Local.xcconfig` は git に入れない。`biome.json` の `files.includes` から、`apps/ios` のアセットとアイコンと書き出したフォルダを外す。Xcode が書く JSON を Biome が書き直さないようにするため

### 版を作って入れる道具

使い方と、作り手が Mac と iPhone ですることは [`apps/ios/README.md`](../../apps/ios/README.md) の「作り手の iPhone に入れる」。

- `task ios:install -- <版の種類> <端末> [<端末> ...]` で、版を作って作り手の iPhone に入れる。版の種類は、毎日使う版 (Release × 本番) か開発用の版 (Release × 開発)
  - コミットした状態から作る: `git worktree` で、リポジトリの外の一時の場所に、指定のコミット (既定は main の先) を出し、そこでビルドする。作業ツリーはほかのセッションと共有で、途中の変更が版に混ざらないようにするため。終わったら、止められたとき (Ctrl-C) も worktree を消す。殺されて残った worktree は、次に道具を始めたときに消す
  - `--commit <ref>` で作れるのは、main にあるコミット (main の先の祖先) だけ。版の番号はコミットの数なので、main にないコミットの番号は、main のほかのコミットの番号と重なりうるため
  - 版の番号 (`CFBundleVersion`) は、そのコミットまでのコミットの数 (`git rev-list --count`) にし、増える一方にする。Info.plist に、コミットの SHA (`HONOMECommit`) を入れる。同じ版の種類で、残っている版より小さい番号を作ろうとしたとき、同じ番号で別のコミットの版が残っているときは、ビルドの前に止まる。番号が戻ると、OS が上書きを古い版と見なしうるため。別のコミットの版の dSYM は、そのコミットの落ちたときの記録を読むのに要るため
  - 使うアーカイブは 1 つで、並べた端末のすべてに入れる。同じ番号、版の種類、コミット、署名の設定で作った版は、内蔵のプロビジョニングプロファイルに指定した実機がすべて含まれ、署名の残りが 1 日以上なら使い直す。作り直した版の署名が有効で残りが 1 日未満なら、期限と次の実行で作り直すことを知らせて入れる。残り時間も使えるため。すでに期限が切れていれば止まる。[Apple のプロビジョニングプロファイルの技術資料](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
  - 実機向けに作る前に、`security find-certificate` でログインとシステムのキーチェーンにある Apple の WWDR 中間証明書を調べ、証明書の subject の OU が `G3` のものを探す。世代が違っても CN は同じため。G3 がなければ止まり、ログインのキーチェーンに追加する手順を出す。開発用の証明書の作成・更新は `-allowProvisioningUpdates` で Xcode に任せる。[Apple の WWDR 中間証明書の一覧](https://developer.apple.com/help/account/certificates/wwdr-intermediate-certificates/)、[xcodebuild のマニュアル](https://keith.github.io/xcode-man-pages/xcodebuild.1.html)
  - Mac にあるプロファイルのうち、同じチームの開発用で、その版の明示的な App ID に一致し、期限内のものを準備の手がかりにする。そのプロファイルで確認できない実機には、UDID を行き先にして `xcodebuild build` を流す。`-allowProvisioningUpdates` と `-allowProvisioningDeviceRegistration` を付け、必要な端末登録とプロファイルの更新を Xcode に任せる。そのあと `generic/platform=iOS` でアーカイブし、実際に埋め込まれたプロファイルに指定した端末がすべて含まれることを確かめる。足りなければ、その端末を対象に準備のビルドを流して 1 回だけアーカイブし直す。まだ足りなければ、足りない端末と Xcode での確認手順を出して止まる。[Xcode の自動署名の手順](https://help.apple.com/xcode/mac/current/en.lproj/dev60b6fbbc7.html)
  - 作るのは `xcodebuild archive` (アプリと dSYM を、ipa にできる形で出す)。dSYM は、落ちたときの記録を、関数の名前と行に読み解く表。アーカイブを、リポジトリの外の決まった場所 (`~/Library/Developer/HONOME/builds/<版の番号>/<版の種類>/<UUID>/`。シミュレータの版は `<版の種類>-simulator/`) に残す。UUID はアプリのバイナリの UUID (`dwarfdump --uuid`) で、MetricKit の記録が持つ `binaryUUID` と同じもの。作り直しても前のアーカイブは消さない。その dSYM が、前に入れた版の記録を読むのに要るため。`build.json` に、番号、コミット、版の種類、構成、バンドル ID、作った日時、UUID、署名の切れる日時を書く
  - 入れるのは `xcrun devicectl device install app`
- 落ちたときの記録は、その版の dSYM を使って `xcrun crashlog` か `atos` で読む。MetricKit の記録にある `binaryUUID` で、記録とアーカイブ (UUID の名前のフォルダ) をつなぐ
- **上書きの確かめ**: アプリは、初めて開いた日時と、入った版の履歴 (版の番号、コミットの SHA、その版で初めて開いた日時) を、端末の中に JSON で書く。新しい版を上書きで入れたあと、開発用の画面で、前の版の行が残っていることを見る。段の実機の工程で、前の版に上書きで入れ直せることの確かめに使う
  - 履歴の JSON が読めないとき (壊れた、形が変わった) は、`BuildHistory.unreadable-<UTC の時刻>.json` の名前で脇へ移し、新しい履歴を始める。読めないまま上書きして前の行を消さず、あとで中を見られるようにするため。開発用の画面は、履歴や記録が読めないとき、読めなかったことと理由を出す

### 対応する OS と端末

- iOS 27.0 から、iPhone だけ。iOS 27 は iOS 26 と同じく iPhone 11 以降と SE (第 2 世代) 以降で動き、外れる機種がない ([Apple のサポート](https://support.apple.com/en-asia/128058))。作り手の iPhone 16 Pro と Duo、家族の iPhone 16 はどれも入る。iPad には当面対応しない ([ADR-0005](../adr/0005-devices-and-layouts.md))
- 27.0 にするのは、確かめる OS を 1 つにするため。タブバーと帯の寸法や動きは、OS の版で変わる。iOS 27 で足された MetricKit の `MetricManager` も使える
- 家族の iPhone 16 は、家族に配る段 18 の前に iOS 27 にしてもらう。公開の前 (段 24) に、そのときの OS の広がりを見て下限を見直す

### packages から Swift へ (色、言葉、記号)

OS の確かめや入力部品が使うアプリ全体の強調色は、書き出した `gold` を `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` で指定する。破壊的な操作の確かめは OS の `.destructive` の色を使う。

正は共有のライブラリ (`packages/`) に 1 つにし、Swift の側は書き出したものだけを持つ。書き出したファイルは手で直さず、コミットする。決まりと、2 段で書き出す理由は [`README.md`](README.md) の「共有のライブラリ」。書き出す道具は使う側に置き (`apps/ios/Scripts/gen-ios.ts`。Node 24 の型の取り除きで動かし、依存を足さない)、入口は `task gen:ios`。

- **書き出す先**: 書き出したものは、専用のフォルダ (`apps/ios/HONOME/Generated/`、パッケージの `Generated/`、`apps/ios/Config/Generated/`、アイコンの層) にだけ置き、書き出すたびにフォルダを消して作り直す。消えた元の分が残らないようにするため。書き出し (`task gen:ios`) は、一時のフォルダにすべてを書いてから、専用のフォルダを入れ替える。途中で落ちても (記号を面にする Swift のスクリプトが落ちる など)、半分だけ書き出したフォルダが残らないため。数は決まった桁 (小数 4 桁) で丸め、出力が揺れないようにする
- **ずれの確かめ** (`task gen:ios:check`): 作業ツリーには何も書かない。stage した中身を一時のフォルダに出し (`git checkout-index`)、そこで stage した道具で書き出し直し、書き出したフォルダを index と比べる (足した、変わった、消えたファイル)。コミットの前のフックで、作業ツリーの途中の変更ではなく、コミットする中身を確かめるため。CI では index がコミットと同じなので、コミットしたものを確かめる。足し忘れた新しいファイルにも気づける
- `.gitattributes` で、書き出したフォルダに `linguist-generated` を付け、GitHub の差分で畳む

| もの                       | 元                                                               | 書き出す先                                                                                                                                                       |
| -------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 色                         | `packages/design/src/colors.ts` (明暗 × 高コントラストの 4 通り) | アセットの色 (`*.colorset`)。Xcode が `Color.gold` のような名前を作る                                                                                            |
| 余白、角丸、文字の段、動き | `packages/design/src/layout.ts`、`type.ts`、`motion.ts`          | `Tokens.swift` (定数だけの enum と、文字の拡大の頭打ちの仕組み)                                                                                                  |
| 言葉                       | `packages/copy`                                                  | `Localizable.xcstrings` (日本語)、開発用の版だけの `Development.xcstrings`、ホーム画面の名前と読みの `AppNames.xcconfig`。キーは `tabs.days` のような決まった id |
| 記号                       | `packages/design/src/icons.ts`、`groupMarks.ts` (24 の方眼の線)  | カスタムシンボル (`honome.tab.days.symbolset` など)                                                                                                              |
| ロゴ、アイコンの層、肌理   | `packages/design/src/logo.ts`、`PaperGrain.tsx`                  | ベクターの画像 (テキストロゴと、起動の画面の横組み)、`.icon` の層の SVG、PNG                                                                                     |
| 書体                       | `packages/design/src/type.ts` の `bundledFonts`                  | `HONOMEDesign` の `Generated/Fonts/` (書体と使用許諾)。`Tokens.swift` は PostScript の名前で呼ぶ                                                                 |

- **言葉**: 仕様のモックと本番の両方が `packages/copy` を読む ([`README.md`](README.md) の「言葉と国」)。文字列の表 (`Localizable.xcstrings`) は書き出しだけで作り、Xcode がコードから文字列を拾って表に足さないようにする (`SWIFT_EMIT_LOC_STRINGS = NO`)。`STRING_CATALOG_GENERATE_SYMBOLS` で、Swift から `.tabsDays` のように型のある名前で呼ぶので、キーの打ち間違いはビルドで落ちる。書き出しの道具は、Xcode が書くのと同じ JSON の形 (キーの順、字下げ、`" : "`) で書き、Xcode で開いても差分が出ないようにする。表示名と読みは、上の「アイコンの下の名前と読み」のとおりビルドの設定に書き出す。開発用の版だけの言葉 (開発用の画面、アイコンの長押し) は、`packages/copy` の `developmentCopy` に分け、別の表 (`Development.xcstrings`) に書き出す。Swift からは表の名前を付けて `.Development.title` のように呼ぶ。開発用の画面のアカウントの言葉だけは、手で持つ別の表 (`DeveloperAccount.xcstrings`) に置く。毎日使う版は、この 2 つの表をビルドから外す (`EXCLUDED_SOURCE_FILE_NAMES`)。開発用の言葉を毎日使う版に持ち込まないため。CI で、Swift のコード (書き出したフォルダの外) に、言葉と色の直書きがあれば落とす (検査の中身は [`apps/ios/README.md`](../../apps/ios/README.md) の「書き出す」)
- **記号**: タブの 4 つ (時計、本の棚、2 人、虫めがね) と大分類の記号を、24 の方眼の線から SF Symbols の型 (静的なテンプレート) に書き出す。線は、SF Symbols の `circle` を太さ (9 段) と大きさ (3 段) ごとに測った太さで面にし、重なりを 1 つの形にまとめる。こうすると、OS が文字の太さと大きさに合わせて記号を選ぶ
  - 名前の決まり: `icons.ts` の名前が `honome.` で始まるものをカスタムシンボルとして書き出し、ほかは SF Symbols の名前として扱う。一覧は `icons.ts` の 1 つだけにする。タブの 4 つは `honome.tab.days`、`honome.tab.library`、`honome.tab.friends`、`honome.tab.search`。Swift は、書き出しの道具が作る名前の一覧 (`Symbols.swift`) から呼び、名前を手で書かない。塗りの形 (`.fill` の名前) は作らない
  - 太さ: タブバーでは Light を使う。`UIImage.SymbolConfiguration(weight: .light)` を付けた画像で渡すと、線が細くなる
  - 大きさ: タブバーは記号に 18pt・大を求める (iOS 27.3 のシミュレータで読んだ)。そこで 24 の方眼が 24pt になるように書き出し、タブの記号がモックと同じ大きさで立つようにする。タブバーの外では、SF Symbols と同じく文字に合わせて大きさが変わる
  - 線を面にする所は Mac の CoreGraphics が要るので、Node が線を JSON で渡し、Swift のスクリプト (`apps/ios/Scripts/symbols.swift`、Apple の標準の枠組みだけ) が書く。CoreGraphics の出す形は macOS の版で細かく揺れうるので、CI では記号を書き出し直さない。代わりに、入力 (元の線、太さの表、2 つの道具) のハッシュを記号の隣 (`inputs.sha256`) に書き、CI は Node で入力のハッシュを計算して比べる。違えば「記号を書き出し直す」と言って落とす
  - SF Symbols を使わない理由: タブバーに SF Symbols の `clock`、`person.2`、`seal` を置くと、OS が塗りの形に替えた。`magnifyingglass` は塗りの形がないので、線のまま残った。外し方を、修飾子なし、`TabView` に `.environment(\.symbolVariants, .none)`、各タブの `Label` に同じもの、の 3 通りで試し、どれも塗りのままだった。名前を添えても、`UIImage` で渡しても同じだった。塗りの時計と 2 人に、線の記号が混ざって並ぶとそろわないので、4 つともカスタムシンボルにする ([`../design/tokens.md`](../design/tokens.md) の「アイコン (記号)」)。カスタムシンボルは、タブバーでも塗られずに線のまま、モックと同じ形で並ぶ
  - 選んだタブでも記号を塗らない決まり (作り手の判断。はんこのときに決め、本の棚にも当てる) は、塗りの形を作らないことで守られる
- **書体**: 欧文の書体 (Cormorant Garamond の Medium と SemiBold) を、アプリに入れる。書き出しの道具が、ワークスペースに入っている npm のパッケージ (`@expo-google-fonts/cormorant-garamond`。プロトタイプが読む) から、書体のファイルと使用許諾 (SIL Open Font License 1.1。書体と一緒に配るときに添える決まり) を `HONOMEDesign` の資源 (`Generated/Fonts/`) にうつす。依存のパッケージは足さない
  - `type.ts` の `fontFamilies` は、Expo が書体を登録する名前 (`CormorantGaramond_500Medium`) のまま、仕様のモックが読む。iOS は `bundledFonts` の PostScript の名前 (`CormorantGaramond-Medium`) で呼ぶ。Expo の名前は iOS が知らず、別の書体に落ちるため
  - `bundledFonts` に、ファイルの SHA-256 を持つ。書き出すときにパッケージのファイルと比べ、パッケージの更新で書体が黙って替わらないようにする
  - CI は iOS の側のパッケージだけを入れ、書体のパッケージがない。ずれの確かめでは、記号と同じく書体を書き出し直さず、うつした書体を宣言の SHA-256 と比べる (パッケージが入っていれば、パッケージのファイルと使用許諾とも比べる)
  - アプリは、文字の段の書体を初めて求めたときに、書体をプロセスに登録する (`BundledFonts`、`CTFontManagerRegisterFontsForURL`)。Swift のテストで、どの `FontRole` も名前の書体が見つかることを確かめる (CoreText は知らない名前に別の書体を返すので、見つかった書体の PostScript の名前を比べる)

### 作り手の iPhone に入れる道

ある程度できるまでは TestFlight を使わず、作り手の iPhone に直接入れる (作り手の判断、2026-12-13。[`../schedule.md`](../schedule.md))。Apple Developer Program に申し込む前は、無料の Personal Team で Mac から直接入れ、申し込んだあとは ipa に書き出して入れる道に戻せる。

**1. 申し込みの前と後でできること**

|                    | 申し込みの前 (無料の Apple ID の Personal Team)                                                                                                 | 申し込みの後 (有料の会員)                                                                         |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| 入れ方             | Mac の Xcode (か `xcrun devicectl`) で、ビルドしたアプリを直接入れる。ipa に書き出して入れることはできない                                      | 同じく直接入れるほか、開発用か Ad Hoc の署名の ipa を書き出し、Mac を通さずにリンクから入れられる |
| 署名の期限         | 7 日。切れるとアプリが開かなくなり、Mac から入れ直す                                                                                            | 1 年                                                                                              |
| 数の上限           | 端末は 3 台まで、App ID は 10 まで (どちらも 7 日で切れる)、1 台に 3 つのアプリまで                                                             | 端末は種類ごとに年 100 台まで                                                                     |
| 使えない機能       | 配ること (Ad Hoc、TestFlight、App Store)。プッシュ通知、Sign in with Apple、iCloud、Associated Domains (リンクでアプリを開く)、アプリ内課金など | なし                                                                                              |
| 使える機能 (主に)  | App Groups、バックグラウンドの動き、キーチェーンの共有、HealthKit、地図                                                                         | すべて                                                                                            |
| 端末の開発者モード | 要る                                                                                                                                            | 直接入れるときは要る                                                                              |

出典: [メンバーシップの比べ](https://developer.apple.com/support/compare-memberships/) (7 日、3 台、10 の App ID、3 つのアプリ)、[iOS で使える機能の一覧](https://developer.apple.com/help/account/reference/supported-capabilities-ios) (機能ごとの会員の要否)、[Apple の開発者フォーラムの DTS の回答](https://developer.apple.com/forums/thread/763381) (有料の会員の署名は 1 年、無料は 7 日)、[端末の数](https://developer.apple.com/help/account/devices/devices-overview)、[開発者モード](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。

- どちらでも、同じ Bundle ID と同じチームの署名で入れ直すと、上書きになり、アプリの中のデータは残る。署名が切れて開かなくなったアプリも、入れ直せば中のデータのまま開く
- 作り手は、初めて使う Mac の Xcode に Apple Account でサインインし、ペアリングした iPhone ごとにデベロッパモードをオンにする。操作は [`apps/ios/README.md`](../../apps/ios/README.md#作り手の-iphone-に入れる) を参照。道具が行う端末登録と証明書の確認は、上の「版を作って入れる道具」を参照
- 最初の 1 回はケーブルでつなぎ、「このコンピュータを信頼」を許可する (iOS 27 では、Mac の Device Hub の「近くの端末をペアリング」で、同じ Wi‑Fi からつなぐこともできる)。そのあとは、同じ Wi‑Fi にいれば、ケーブルなしで入れられる ([Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)、[コマンドラインからの操作](https://developer.apple.com/documentation/xcode/interacting-with-devices-using-the-command-line))。Personal Team でもケーブルなしで入れられるかは、文書に書かれておらず、まだ確かめていない
- Personal Team で入れたアプリは、初めて開く前に、iPhone の「設定 → 一般 → VPN とデバイス管理」で開発元を信頼する

**2. 申し込みの前の道**

申し込みの前は、Personal Team で、Mac から直接入れる。入れるのは作り手の iPhone 16 Pro と Duo の 2 台で、3 台の上限に収まる。7 日で開かなくなっても、入れ直せば中のデータのまま開く。いま使う機能 (タブ、帯、状態の復元、MetricKit) は、どれも無料のまま使える。

この道では ipa を書き出さないので、作り手の決めた「ipa を直接入れる」(作り手の判断、2026-12-13) とずれるが、作り手の iPhone に TestFlight を通さずに入れる点は同じ。申し込んだあとは、同じ道具で ipa を書き出して入れる道に戻せる。

**3. 無料の道の数の上限と、アプリの分け方**

- 1 台に入れられるのは 3 つまで。毎日使う版、開発用の版、試しのアプリ の 3 つにする
- 作り手に見せない下ごしらえの試し (裏で進める試し) は、試しごとにアプリを作らない。Bundle ID が 1 つの「試しのアプリ」に、試しを選ぶ画面を置いて入れるか、開発用の版の隠れた画面に入れる。7 日に 10 までの App ID を使い切らないため
- UI テストは実機で流さない (下の「テスト」)。UI テストのランナーが、1 台に 3 つまでの枠を 1 つ使うため

**4. Bundle ID (エンジニアが決めた)**

個人の側では仮の ID を使い、本番の ID は法人のチームで初めて登録する ([`README.md`](README.md) の「ログインとアカウント」)。

- Personal Team で使った Bundle ID は、Personal Team の側から消せない (Personal Team には識別子を扱う画面がないため)。使っているあいだは、ほかのチーム (同じ人の有料のチームや法人のチーム) からは「使えない」と出る。公式の比べの表には、無料の枠の App ID は 7 日で切れるとあり、Apple の技術者も、最後の署名が切れれば空くはずだと書いているが、本人も記憶だとしていて、空くとは言い切られていない。Apple の技術者は、別の ID に替えるのを勧めている ([メンバーシップの比べ](https://developer.apple.com/support/compare-memberships/)、[開発者フォーラム 1](https://developer.apple.com/forums/thread/855896)、[開発者フォーラム 2](https://developer.apple.com/forums/thread/843925))。App Group も同じ
- いちばんの理由は、有料の個人のチームに登録した ID が、期限で切れず、法人のチームへも移せないこと。移す道は App Store の移管だけで、公開した版のあるアプリに限られる ([移管の条件](https://developer.apple.com/help/app-store-connect/transfer-an-app/app-transfer-criteria))。本番の ID を個人の側で登録すると、法人のチームで出すときにその ID を使えない
- 仮の ID は、本番と見分けられる形にする: Personal Team は `dev.honome.personal`、有料の個人のチームは `dev.honome.individual`。開発用の版は後ろに `.dev`、試しのアプリは `.lab` を付ける。本番の ID の文字は、法人とドメインが決まったときに決める
- チームが替わるたびに、iPhone では別のアプリとして入り、新しいアプリでログインし直す。段 2 からは、送れていない記録や写真が端末に残っていないことを確かめてから替える。記録はサーバーにあるので、ログインし直せば戻る
- プロトタイプ (`apps/mobile/app.json`) は `dev.honome.prototype`、仕様のモック (`apps/spec/app.json`) は `dev.honome.spec` にし、本番の ID に見えないようにする。どちらも、実機向けのビルド (`expo run:ios --device` など) をしない。Personal Team に押さえられ、3 つのアプリの枠も使うため

**5. 申し込む時期と名義**

段 2 で作り手が毎日の記録に使い始める前に、個人の名義で申し込む (作り手の判断、2026-12-16)。決まりと理由は [`README.md`](README.md) の「ログインとアカウント」。あとから写真を選んで記録する道は段 8 まで来ないので、署名が切れて開かない間の食事は、あとで埋めることもできない ([`README.md`](README.md) の「記録を消さない」)。

- 法人の名義で会員を作るには、D-U-N-S 番号 (法人を確かめる番号) が要り、取るのに最大 5 営業日、Apple に届くまで最大 2 営業日かかる ([D-U-N-S の案内](https://developer.apple.com/support/D-U-N-S/))。ほかに、法人であること、法人の名義で契約できる人、法人のドメインのメールとウェブサイトが要る ([申し込みの条件](https://developer.apple.com/help/account/membership/program-enrollment))。移す先の法人はまだ決まっていない ([`../open-questions.md`](../open-questions.md) の「事業」の 2)
- 個人の会員を法人の会員へ更新する道もある。Apple に頼み、法人の創業者か共同創業者であること、法人の D-U-N-S 番号が要る ([アカウントの情報の更新](https://developer.apple.com/help/account/membership/updating-your-account-information)、[申し込みの条件](https://developer.apple.com/help/account/membership/program-enrollment)、[Apple の技術者の回答](https://developer.apple.com/forums/thread/816961))。更新でチームと登録した ID が残るかは、文書に書かれていない。作り手の法人 (作り手が創業者) なら使える見込みで、知人の法人なら使えないので、法人の会員を新しく作る
- 費用は年 99 米ドル ([Apple](https://developer.apple.com/programs/jp))。円での額は申し込みの画面で確かめる

**6. 申し込みを待つあいだに進められることと、申し込みのあとでないとできないこと**

| 待つあいだに進められる                                                              | 申し込みのあとでないとできない                 |
| ----------------------------------------------------------------------------------- | ---------------------------------------------- |
| 実装、CI、実装のスクショ、作り手の iPhone 16 Pro と Duo での実機                    | 7 日ごとに入れ直さずに使い続ける               |
| シミュレータで済む段の実装と、裏で進める試し                                        | ipa に書き出し、Mac を通さずにリンクから入れる |
| ログイン (戻り先をアプリの独自の URL にしたので、Associated Domains は要らない)     | 有料だけの機能を使う段の実機 (下の一覧)        |
| 段 2 からの毎日の記録 (7 日ごとに Mac から入れ直す。入れ直すまでの間は記録できない) | 4 台目からの端末に入れる                       |

申し込みが要る時期は、どの工程の前かで決まる。

- App Attest (アプリが本物かを Apple に確かめてもらう仕組み) を入れる前: 要る。無料の枠では使えない。入れるかは、公開の前に検討する ([`server.md`](server.md) の「置き場と作り」)
- 段 2 の実機の前 (作り手が毎日の記録に使い始める): 無料の道でも入れられる。有料の会員があると、7 日ごとの入れ直しと、その間の記録の抜けがなくなる (上の 5)
- 通知 (段 19) と購入 (段 23) の実機の前: 要る。法人へ移すのが段 19 より前なら、法人のチームの会員で足りる。法人の会員を作るには、上の D-U-N-S 番号の日数がかかる

TestFlight と App Store Connect は、法人へ移したあとに法人のチームで始める ([`../schedule.md`](../schedule.md))。

### 落ちたときの報告

- 外の SDK は入れず、MetricKit を使う ([`../data.md`](../data.md) は解析の SDK を入れないとしている)。OS の仕組みなので、費用もかからない。iOS 27 の SDK では、`MXMetricManager` に代わる `MetricManager` があり、落ちた記録 (`DiagnosticReport`) を Codable で受け取れる。記録には版の番号 (`applicationBuildVersion`) が入る (SDK のヘッダで確かめた。[MetricKit](https://developer.apple.com/documentation/metrickit))
- 受け取りは、アプリの起動のいちばん初め (`App` の初期化) で始め、届いた記録は、受け取った流れの中ですぐにファイルに書く (優先度の低い別の仕事に回さない)。画面ができる前に落ちる版でも、次に開いたときの記録を取りこぼさないため
- ファイルの名前は、届いた時刻ではなく、記録の時間の始まり (`timeRange.start`。落ちた時刻) にする。記録は翌日に届くこともあり、並びを落ちた順にするため。数は 50 件までにし、古いものから消す。フォルダは iCloud のバックアップから外す (`isExcludedFromBackup`)。その端末の版の記録で、ほかの端末に戻しても役に立たないため
- 記録は端末の中の JSON に持ち、落ちた記録だけを、自前のサーバーに送る。だれの記録として、何を、いつ送るかは [`ios-account.md`](ios-account.md) の「落ちたときの記録を送る」。送らない記録は、開発用の版の画面で見るか、`xcrun devicectl device copy from` で Mac に取り出す
- 直接入れた版の記録は、Xcode の Organizer には集まらない (Organizer は TestFlight と App Store の版から集める。[Apple のドキュメント](https://developer.apple.com/documentation/xcode/diagnosing-issues-using-crash-reports-and-device-logs))。MetricKit が直接入れた版に届くかは文書に書かれていないので、次の順に確かめた
  1. シミュレータで、Xcode の Debug の「Simulate MetricKit Payloads」で、受け取りとファイルへの書き込みが動くことを先に確かめる (新しい `MetricManager` に効くかも、ここで見る)
  2. 実機で、Release の版をホーム画面から開き、開発用の版のわざと落とす操作で落とす。Xcode のデバッガをつないだままだと、落ちてもデバッガが止めて記録にならないので、つながない
  3. もう一度ホーム画面から開き、記録が届くかを見る (届くまでに時間がかかることがあるので、翌日にも見る)
  4. 確かめた端末の「設定 → プライバシーとセキュリティ → 解析と改善」の「App デベロッパと共有」が入か切かを、結果と一緒に書く。この項目は、「iPhone と Watch 解析を共有」が切のときは出ない
  - 結果 (2026-12-18): iPhone 16 Pro の版 470 で、わざと落として開き直すと、記録が届き、開発用の画面の「落ちたときの記録」に出た。「iPhone と Watch 解析を共有」は切で、「App デベロッパと共有」の項目はなかった。直接入れた版にも、解析の共有が切のままでも、MetricKit の記録は届く
- 届かないときは、Mac につないだときに、Device Hub の端末の Reports の Crashes を、その版の dSYM で読む

### CI

- GitHub Actions で、push と pull request のたびに流す。リポジトリは公開なので、標準のランナー (macOS を含む) は無料 ([GitHub の料金](https://docs.github.com/en/billing/concepts/product-billing/github-actions))。非公開にすると macOS は 1 分 0.062 ドルかかり ([ランナーの料金](https://docs.github.com/en/billing/reference/actions-runner-pricing))、iOS の 1 回を 10 分、月 100 回と見ると、月 1,000 分で約 62 ドルになる (無料の枠を引く前)
  - TypeScript (`ci.yml`): `task check`、`task typecheck`、`task test` (共有の事例、iOS の Node の道具、段のカルテの道具を含む)
  - iOS (`ios.yml`、`runs-on: xcode-27`、macOS 27 の Apple シリコン)。書き出しのずれ、Swift の直書き、整形、Swift パッケージの試験、辞書の検査、Release の 2 構成のビルドを 1 ジョブで流す。地域辞書は CI では作らず、Release はシミュレータ向けに辞書なしで組む (`HONOME_OMIT_REGIONS=YES`)。原本の取り寄せが GitHub のランナーからは 403 で断られ、辞書は公開の場所に置かない決まりのため。辞書の道具のテストは CI で流し、全国の辞書の作り直しと SHA-256 の照合は、版を作る Mac で行う。
  - UI テストは iPhone と Duo に分け、端末ごとに、開発版の居場所の復元、開発版の品の編集と好み、開発版のそのほかの UI、毎日使う版の居場所の復元の 4 組を流す。品の編集と好みを分けるのは、段 3 で増えて、ほかの UI と合わせると 45 分に収まらなくなったため。UI ジョブは 1 つずつ流し、検査と Release のジョブと合わせて、同時に頼む Mac は 2 台までにする。GitHub は、15 分ほど Mac が割り当たらないジョブを打ち切る (「not acquired by Runner」)。同時に 5 つ頼んだ回では 2 つにしか割り当たらず、残りが打ち切られて回ごと失敗したため。Mac の各ジョブは 45 分が上限。最後の `iOS` ジョブは全組の成功を要求する。
  - UI ジョブごとに使う Debug スキームを組み、`test-without-building` で流す。過去の 2 スキームのビルドは 2.1〜3.9 分だった。まとめて組んで成果物を配る方式では、この時間と転送時間が全組の開始前にかかる。各組でビルドする分、Mac の使用時間は増える。いちばん長い開発版の一般 UI は、ビルドと起動を含めて 28 分ほど ([12 月 26 日の回](https://github.com/siropaca/honome/actions/runs/51990285017))。
  - Mac が割り当たらずに打ち切られたジョブは、`ios-retry.yml` が自動で流し直す (main だけ、はじめの回を含めて 6 回まで)。GitHub の Mac は 2026 年 11 月から足りないことが多く、同じ報告が続いている ([報告](https://github.com/actions/runner-images/issues/15291))。動いて落ちたジョブが 1 つでもあれば流し直さない。本当の失敗を隠さないため。新しい push の回が待っているときも、その場所を取らないように流し直さない
- ワークフローは、読むだけの権限 (`permissions: contents: read`) で流す。流し直しのジョブだけは、実行をやり直す権限 (`actions: write`) を持ち、リポジトリのコードは読み込まない。外のアクションは、タグでなくコミットの SHA で留め、版をコメントに書く。タグは後から別のコミットに付け替えられるため。UI テストが落ちたときの結果 (スクショとログ) は、成果物に 14 日だけ残す
- Xcode の版は、リポジトリの `.xcode-version` の 1 か所で決め、CI は `xcode-select` でその版を明示して選ぶ。ランナーに入っている版に合わせるので、手元の Xcode より古いことがある ([ランナーの告知](https://blog.github.com/changelog/2026-10-16-xcode-27-runner-image-generally-available/)、[入っている版](https://raw.githubusercontent.com/actions/runner-images/main/images/macos/xcode-27-arm64-Readme.md))。いまは 27.2 にし、ランナーに 27.3 が入ったら合わせる
- push と pull request での iOS の実行は、`paths:` で `apps/ios/**`、`packages/**`、`.xcode-version`、`.github/workflows/ios.yml`、`Taskfile.yml`、`mise.toml`、`package.json`、`pnpm-lock.yaml`、`pnpm-workspace.yaml` が変わったときだけ流し、Markdown (`**/*.md`) だけの変更では流さない
- `concurrency` で、pull request の古い実行を止める。TypeScript の main への push は、コミットごとに別の組にして止めない。main のどのコミットにも結果を残すため。iOS の main は 1 回ずつ流す。流れている回は最後まで流し、待つのはいちばん新しい push だけにする。2 回が重なると、割り当たる Mac を取り合うため (上の「UI テストは」)。途中の push の結果は残らないが、次の回がその変更を含めて確かめる
- 手元と CI の分け方: コミットの前のフック (lefthook) では、Biome、`swift format lint`、直書きの検査 (stage した Swift のファイルだけ)、書き出しのずれの確かめ (書き出しの元か道具、書き出したファイルを stage したとき) を流し、書き直しはしない。CI はすべてを流す。`swift format` は Xcode に入っていて、依存を足さない
- UI テストは、CI では `.xcode-version` の Xcode で、iPhone と Duo のシミュレータで流す。Duo の開け閉め (`XCUIDevice.hinge`) は Xcode 27.3 の XCUIAutomation から入ったので、ヒンジを使うコードは `#if canImport(XCUIAutomation, _version: 25517)` (27.3 のモジュールの版) の中だけで組む。版が足りないと、ヒンジのテストは「needs Xcode 27.3 or later」で飛ばし、ほかの UI テスト (居場所の復元、iPhone の向き) は Duo でも流す
- アプリの側でも、27.3 で入った仕組みを使う行は同じ書き方で囲む。`#available` は実行時の確かめで、古い Xcode では名前がなくて組めないため。いまはカメラロールに入れる写真の時差 (`PHAssetChangeRequest.timeZone`、`canImport(Photos, _version: 922.0.105)`) が当たる。実機に入れる版は手元の 27.3 で組むので、時差も入る
  - この形にしたのは、要るモジュールの版を「以上」で見られるため。ランナーが 27.3 になれば、手を入れずにヒンジのテストも流れる。`#if compiler(>=)` では分けられない (27.2 と 27.3 の Swift はどちらも 6.4.4)。Xcode の版 (`XCODE_VERSION_ACTUAL`) はビルドの設定で、Swift の条件には使えない
  - Duo かどうかは、シミュレータの機種 (`SIMULATOR_MODEL_IDENTIFIER` が `iPhone19,4`) で見る
  - 手元の Xcode が CI より新しいと、CI の Xcode でのコンパイルの誤りに気づけない。`task build:ios:tests` で、`.xcode-version` の Xcode (`/Applications/Xcode_<版>.app`) で UI テストまで組む。その Xcode が手元になければ、いまの Xcode で組み、その旨を出す。ヒンジのない側が組めることは、条件の版を上げて組み、Duo でヒンジのテストが飛ばされることで確かめた
  - 手元の `task test:ios:ui` も、居場所の復元 (`PlaceTests`) を毎日使う版 (スキーム `HONOME`) でも流す
- ランナーのシミュレータのための手当て。どれも、ランナーで落ちた UI テストの記録 (結果の束のシミュレータの診断) から決めた
  - ランナーのイメージには、tvOS と watchOS のシミュレータが、ディスクイメージと cryptex の 2 通りで入っている。システム (`simdiskimaged`) は 10 分ごとに見直して、選ばなかったほうを外し、そのたびに、どのシミュレータのアプリも起こすプロセス (`SimLaunchHost`) が、外されたイメージから読んでいたファイルを失って落ちた。テストの途中で落ちると「Test crashed with signal term」、起動の途中なら「does not have a process ID」になる。UI テストは iOS だけを使うので、UI ジョブの初めに iOS のほかのシミュレータを消す
  - 落ちた UI テストは、もう 1 度だけ流す (`-retry-tests-on-failure -test-iterations 2`)。ランナーのシミュレータは、テストと関わりなく起動に失敗することがある。結果の束に、両方の回が残る。再ログインの試験は、初回の失敗もジョブの失敗にする
  - UI テストの前に、各ジョブで使うシミュレータを起動し、起動しきるまで待つ (`simctl bootstatus -b`)。UI テストに起動を任せると、起動したてのシミュレータでは、テストの道具が読み上げの仕組みの読み込み (`loading Accessibility`、70 秒) を待ちきれず、テストを 1 つも流す前に落ちた (「crashed while preparing to run tests」)。シミュレータは、行き先の名前と OS の版で選ぶ。Duo は、ほかの iPhone と別の名前のランタイム (`iOS-27-2-iPhone19-4`) を使うため
  - 再ログインの試験では、タブを調べている間に 5 秒の通知が終わることがあった。通知の文言を調べる試験では、試験用の起動引数で通知を保持し、要素と文言を一度に照合する。通常のアプリは従来の時間で閉じる。[12 月 24 日の試験結果](https://github.com/siropaca/honome/actions/runs/51485524882)
- CI では署名せず、作り手の iPhone に入れるビルドは作り手の Mac で作る。Personal Team は Xcode にログインした Mac でしか署名できないため
- Xcode Cloud は使わない。月 25 時間までの枠があるが ([Apple](https://developer.apple.com/xcode-cloud/get-started/))、申し込みが要り、公開のリポジトリなら GitHub Actions で足りる

## 失敗と境目

| 起きること                                                      | 気づき方                                                                                     | 画面 (パターン)                         | 戻し方                                                                                |
| --------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | --------------------------------------- | ------------------------------------------------------------------------------------- |
| 7 日で署名が切れ、アプリが開かなくなる (申し込みの前)           | アプリを開くとすぐ閉じる                                                                     | すべて                                  | Mac から入れ直す。中のデータは残る。段 2 からは、入れ直すまでの食事を記録できない     |
| 入れ直したら、アプリが 2 つ並ぶ                                 | ホーム画面にアイコンが 2 つ出る                                                              | -                                       | 開発用の版 (開発用の目じるしあり) なら正しい。そうでなければ Bundle ID かチームが違う |
| 版に、コミットしていない変更が混ざる                            | Info.plist のコミットの SHA と、main の履歴が合わない                                        | -                                       | 道具は worktree からしか作らないので、起きない作りにする                              |
| 書き出したファイルを手で直した、書き出し忘れた、足し忘れた      | コミットの前のフックと CI の書き出しの確かめ (`task gen:ios:check`) が、index との差で落ちる | -                                       | 元 (`packages/`) を直して書き出し直す                                                 |
| 記号の元を直したのに、記号を書き出し直していない                | CI の入力のハッシュが合わず落ちる                                                            | -                                       | 手元の Mac で記号を書き出し直す                                                       |
| 書体のパッケージの更新で、書体のファイルが替わる                | 書き出しと確かめで、宣言の SHA-256 と合わず落ちる                                            | -                                       | 新しいファイルを見てから、`bundledFonts` の SHA-256 と PostScript の名前を直す        |
| OS の更新で、タブバーや帯の寸法、置き場、ガラスの見た目が変わる | 実装のスクショをモックと並べると違う                                                         | `library-default` ほか                  | OS の部品に任せる方針なので、モックの値を OS に合わせる                               |
| Duo を開け閉めしたら、選んだタブや位置が替わる                  | 実機の確かめ、UI テスト (`DeviceTests`)                                                      | `library-duo-outer`、`library-duo-open` | 画面ごとのモデルの持ち方を見直す                                                      |
| Duo の外の画面で、スクロールするとロゴが隠れる                  | シミュレータで起きる                                                                         | `library-duo-outer`                     | OS の動き。OS に任せるかは段 4 で決める (上の「画面」のロゴ)                          |
| 「さらに大きな文字」で長押ししても、タブの名前が出ない          | シミュレータの AX5 で起きた (`iconOnly` のとき)                                              | -                                       | その大きさのときだけ、記号の下に名前を出す                                            |
| MetricKit の記録が届かない                                      | わざと落として次に開いても記録がない                                                         | -                                       | Mac につないだときに、Device Hub の Reports の Crashes を dSYM で読む                 |
| 版の履歴の JSON が読めない (壊れた、形が変わった)               | 開発用の画面に、読めなかったことと理由が出る                                                 | -                                       | 読めないファイルを時刻の名前で脇へ移し、新しい履歴を始める (中はあとで見られる)       |
| CI の Xcode が手元より古い                                      | CI のビルドだけ落ちる                                                                        | -                                       | `.xcode-version` の版で通る書き方にする。ランナーに新しい版が入ったら合わせる         |

iOS 27.2 系 (27.2.1 の作り手の Duo と、27.2 のシミュレータ) では、Duo の外の画面でアプリを起動してから本の形に開くと、ロゴの段が白くなり、タブバーが右端で切れ、中身の少ないページも上へ動いたままになる。窓は内の画面に広がるが、OS のタブの部品に外の画面の右の帯の位置が残り、ページの下の安全域が画面いっぱいになるため。iOS 27.2 系では、外の画面から本の形に開いたときだけ、窓の形が変わったあとにタブの部品の配置をやり直す。iOS 27.3 のシミュレータでは、OS が配置を更新する。

## テスト

- **共有の事例**: 決まりの処理の事例の形と決まりは [`README.md`](README.md) の「共有の事例」。Swift は Swift Testing の引数つきのテスト (`@Test(arguments:)`) で、`HONOMESharedCaseTests` が `HONOMEDomain` と `HONOMEDesign` を読み、`packages/*/cases` をすべて流す。テストのファイルの場所 (`#filePath`) から上へ `pnpm-workspace.yaml` のあるフォルダまでたどる関数を 1 つ持ち、そこから読む。iOS の側の `Tokens.Space.scaled` は、仕様のモックの `useSpace` と同じ `scaledSpace` の事例を通る
- **実装のスクショ**: 上の「パターンを id で開く方法」の道具で、`stage.json` のすべての id を `shots/impl/` に撮る。モックと並べて、ちがいを `impl.notes` に書く
- **UI テストの決まり**: どのテストも、日々のタブから始める (`HONOMEUITests/Launching.swift`)。前のテストが残したタブに頼らないため。居場所の復元のテストは、いまと違うタブを選んでから裏へ回す
  - 開発用の版では、居場所の復元を先に独立して流す。同じシーンをほかの事例の起動引数で繰り返し開いたあとに流すと、シミュレータで保存済みの選択が再表示時に消えることがあった。毎日使う版でも居場所の復元を流す
  - 裏へ回すのは、ホームボタンではなく、設定のアプリを前に出して行う。Duo では、ホームボタンが内の画面に効き、外の画面のアプリは前に残ったまま `scenePhase` が裏にならず、`@SceneStorage` が書かれないため
  - UI テストはシミュレータで流す。実機で流すと、UI テストのランナーが、無料の Personal Team の 1 台に 3 つまでのアプリの枠を 1 つ使うため
- **プレビュー**: タブの最初のページ、タブ、帯、紙面、起動の画面、開発用の画面に `#Preview` を置く。画面を足したら、その画面にも置く
- **アカウントとようこそ**: [`ios-account.md`](ios-account.md) の「テスト」

## 経緯

- 2026-12-30: 見返す画面を、写真の上からも、少し斜めのスワイプでも戻せるようにした。指で戻すときは、写真へ縮む代わりに、ページが横へずれる。前は OS の判定のままで、写真の上で斜めに動かすと、戻らないか、拡大が開いた (作り手「画像とかのとろで右スワイプしてもページが戻るイベントが発生しないんだけど、タップだけ画像拡大にして、他のイベントは無視するようにできない？」)
- 2026-12-30: Duo では歯車をいつも出すことにした。前は、開いた縦ではページと一緒に上へ隠れ、横では食事を選ぶと戻るボタンに入れ替わった (作り手「duoはずっと歯車出してていい」)
- 2026-12-30: 日々のナビの段を、一覧でも空のまま出しておくことにした。前は一覧で隠し、食事を開くときに出していて、開き終わりに戻るボタンが跳ね、戻しかけてやめると消えた (作り手「まだ戻るボタンがガクってなってるし、少し戻そうとして止めると戻るボタンなくなるし」)。見返す画面の戻るボタンと日時の間も広げた (作り手「戻るボタンと日時が近すぎるからもう少し開けて」)
- 2026-12-30: ロゴと歯車を、4 つのタブとも、ページの中の同じ行に置くことにした。前は、日々のほかはナビの段の左の項目と右の項目に置き、ロゴの左の端を測って余白にそろえていた。段 4 を実機に入れる前に動きを録画して見て、切り替えると跳ねるのに気づいた
- 2026-12-29: 見返す画面の細い帯の高さを、戻るボタンに合わせて決めることにした。前は文字の大きさだけで決めていて、文字を標準より小さくするとボタンがはみ出した。あわせて、記録を読み終えてから開き始めることにした。前は一覧の情報だけで開き、途中で写真が下へずれた。(作り手「戻るボタンがヘッダーの部分からはみ出てるし、日々のリストから詳細に来た時に位置がずれる」)
- 2026-12-29: 見返す画面の頭のそろえ方と、一覧の写真から開く動きの重ね方を足した。段 4 を実機に入れる前に動きを録画して見て、写真が二重に見えるのと、メモを閉じると頭が下がるのに気づいた
- 2026-12-29: 日々のタブを UIKit で作ると書いた。前は、どのタブも SwiftUI の `NavigationStack` で進むとしていた。段 4 の技術仕様で決め、実装した
- 2026-12-27: 読み上げのテスト (`ReadOutTests`) をやめ、CI の UI テストを端末ごとに 5 組から 3 組にした。前は、要素の名前と見出し、VoiceOver の発話も確かめていた。読み上げのためのラベルやフォーカスも外した (作り手「読み上げのアクセシビリティは実装のしなくていい」「今までの実装とテストも削除」)。あわせて、CI で地域辞書を作るのをやめた。前は、キャッシュがなければ原本を取り寄せて作り直し、403 で落ちていた
- 2026-12-24: 段 1 を閉じるのに合わせ、アカウントとようこその作りを [`ios-account.md`](ios-account.md) に分けて書き、この文書からリンクした。段 1 で決めるとしていた所 (サーバーの宛先、依存のパッケージ、ログインの戻り先、App Attest、落ちたときの記録の送り先) を、決まった形にした ([段 1 のカルテ](https://claude.ai/artifact/M7wLMYhNRuVX4uohnvR2SU)、技術仕様の記録 [`records/stages/1/tech.md`](../records/stages/1/tech.md))。前は、段 1 で決めるとだけ書いていた
- 2026-12-18: 段 0 の技術仕様から、段のあとも続く決めごとを移して作った ([段 0 のカルテ](https://claude.ai/artifact/DT1rmXWWUd3aiM5qJa5uGA)、技術仕様の記録 [`records/stages/0/tech.md`](../records/stages/0/tech.md))。節の名前は技術仕様と同じにし、コードのコメントは節の名前でこの文書を指す
  - 共有のライブラリを正にする決まりと、共有の事例の形は、Android にも当たるので [`README.md`](README.md) の「共有のライブラリ」に置いた
  - 技術の OK のあとに決めたことを入れた。帯とタブバーの間と帯の幅を OS に任せること (作り手の判断、2026-12-18。作り手「帯とタブの間が狭すぎるのでもう少しあけて」「閉じたときの帯が短い」「逆に、開いたときの帯が長過ぎる」、続けて「標準のまま」)、iOS 27.2 系の Duo で外の画面から本の形に開いたときにタブの部品の配置をやり直すこと、MetricKit の記録が直接入れた版に届いたこと、ホーム画面の読み上げで「ほのめ」と読まれたこと
  - 記録にだけ残したもの: 要点、シミュレータで確かめたことの一覧、作り手に決めてほしいこと (答えは本文の作り手の判断の印)、前の決めごととのずれ、裏で進める試し、データの型と ID、サーバーと API (続く決めごとは [`README.md`](README.md) の「ログインとアカウント」へ)、外部のサービスと月の費用 (続く中身は「CI」「作り手の iPhone に入れる道」「落ちたときの報告」へ)
