# 段 0 技術仕様 (骨組み)

エンジニアが仕様書 (`spec.md`) を受け取って詰めた、この段の作り方。カルテの「技術」(`tech.html`) は、この要点を平易に書いたもの。前提は [`docs/tech/README.md`](../../../tech/README.md)。長さの単位の pt は、iPhone 16 Pro で 1pt が約 0.17mm (62pt で約 10mm)。

## 要点

1. タブバーと帯は、OS の部品 (`TabView` と `tabViewBottomAccessory`) で作る。Duo の右の帯への移り、ガラス、選んだタブの動き、長押しの拡大は OS に任せる。タブバーは記号だけでも名前を添えても 62pt (約 10mm) で、高さを変える公開の手段は SwiftUI にも UIKit にもない。帯は 48pt (約 8mm) で、モックの 54pt にはそろわない (作り手に聞く)
2. 色、言葉、記号は、`packages/` が平たいデータを出し、iOS の側の書き出しの道具が Swift の側のファイルを作る。言葉の元は `packages/copy` へ移す。タブの 4 つの記号は、カスタムシンボルにする。OS のタブバーは SF Symbols を塗りの形に替え、文書にある外し方 (`symbolVariants(.none)`) も効かなかったため
3. `apps/ios` は、Xcode のフォルダ同期と xcconfig (構成 × 行き先) で持つ。毎日使う版と開発用の版を、別のアプリとして 1 台に並べる。版は、コミットした状態から作り、版ごとに落ちたときの読み解きの表 (dSYM) を残す。対応は iOS 27.0 からの iPhone だけ
4. Apple Developer Program への申し込みの前は、無料の Personal Team で、作り手の iPhone 16 Pro と Duo に Mac から直接入れる。申し込みの前は ipa に書き出せないので、作り手の決めた「ipa を直接入れる」とずれる (申し込みのあとは ipa の道に戻せる)。段 0 の実機はこの道で足りる。個人の側では仮の Bundle ID を使い、本番の ID は法人のチームで初めて登録する (エンジニアが決めた)
5. 申し込む時期と名義は作り手に聞く。推すのは、段 2 の実機の前に個人で申し込むこと。段 2 からは、7 日の署名が切れてから入れ直すまでアプリが開かず、その間の食事を記録できないため
6. 落ちたときの記録は MetricKit で端末に集め、外の SDK は入れない。CI は GitHub Actions で、公開のリポジトリなので費用はかからない

## 作るもの

### 画面 (SwiftUI)

- **骨組み**: `TabView(selection:)` に 4 つの `Tab(value:)` を並べ、帯は `tabViewBottomAccessory` に置く (iOS 26.0 から。[Apple のドキュメント](<https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(content:)>))。選んだタブの金は `.tint` で OS に渡す。スクロールでタブバーを縮めること (`tabBarMinimizeBehavior`) と、帯の 2 つの形 (`TabViewBottomAccessoryPlacement`) は段 4 で入れる。段 0 は修飾子を付けない既定のままにする。iPhone 17 Pro のシミュレータで、既定のまま長い一覧を下へスクロールしても、タブバーは縮まなかった
- **タブの名前**: どの端末でも、タブは `Label` (名前と記号) に `.labelStyle(.iconOnly)` を付けて、記号だけにする。範囲の「記号だけで出す」、モックの `library-duo-open`、[`ux/navigation.md`](../../../ux/navigation.md) に合わせる。読み上げは `Label` の名前を読む見込みで、UI テストでタブのボタンの名前を読み出して確かめる (シミュレータで UIKit の部品のプロパティを読んでも、読み上げの名前は取れなかった)
- **長押しの拡大 (Large Content Viewer)**: 文字の大きさを「さらに大きな文字」(AX1〜AX5) にした人がタブを長押しすると、OS が真ん中に大きく出す。シミュレータ (AX5) では、`iconOnly` だと記号だけが出て、名前は出なかった。このとき OS のタブの項目 (`UITabBarItem`) の名前は空だった。`Label` の外側に `.accessibilityShowsLargeContentViewer { Label(…) }` を付けても、タブバーの中では効かず、記号だけのままだった。`Label` のままにすると、記号と名前 (「友だち」) が出た。「さらに大きな文字」より小さい大きさ (xxxL) では、OS は長押しの拡大を出さない
  - 代わりに、文字の大きさが「さらに大きな文字」のときだけ `iconOnly` を外し、記号の下に名前を出す (`dynamicTypeSize.isAccessibilitySize` で切り替える)。シミュレータの AX5 で、タブバーは 62pt のまま名前が出て、項目の名前も入った。見た目が変わるのは、その大きさを選んだ人だけになる (ずれは下)
- **タブバーと帯の寸法**: OS が決める。シミュレータ (iOS 27.3) で測った値は次のとおり。どの端末でも、記号だけにしても名前を添えても、タブバーの高さは変わらなかった

  | 端末 (pt)                | タブバー                 | 帯              | 帯とタブバーの間 | 下の端から  | 左右 |
  | ------------------------ | ------------------------ | --------------- | ---------------- | ----------- | ---- |
  | iPhone 17 Pro (402×874)  | 高さ 62                  | 高さ 48         | 8                | 21          | 21   |
  | SE (375×667)             | 高さ 62                  | 高さ 48         | 8                | 21          | 21   |
  | Duo の外の画面 (466×678) | 右の帯に縦に立つ (幅 48) | 幅 290、高さ 48 | -                | 24          | -    |
  | Duo の開いた縦 (669×951) | 幅 400 で真ん中、高さ 62 | 幅 400、高さ 48 | 8                | 21          | -    |
  | Duo の本の形 (951×669)   | 右の帯に縦に立つ (幅 48) | 幅 775、高さ 48 | -                | 24          | -    |
  | モック (`barLayout.ts`)  | 高さ 54                  | 高さ 54         | 12               | 安全域 − 12 | 16   |
  - タブバーの高さを変える公開の手段はない。iOS 27.3 の SDK のヘッダで、UIKit の `UITabBar` にあるのは項目の並べ方 (`itemPositioning`、`itemWidth`、`itemSpacing`) だけで、SwiftUI の `TabView` にも高さの指定はなかった
  - 画面の下の端から帯の上の端までは、16 Pro の大きさで、OS が 139pt (下の余白 21 + タブバー 62 + 間 8 + 帯 48)、モックが 142pt (22 + 54 + 12 + 54) で、写真の見える広さはほとんど変わらない。違うのは、2 つの高さがそろわないこと、左右の余白 (21pt と 16pt)、＋ の大きさ (帯の高さ − 12 で、42pt から 36pt (約 6mm) になる。押せる広さは 44pt (約 7mm) に広げる)
  - 作り手が a を選んだ (2026-12-16)。仕様のモックのタブバーと帯を、この OS の値に合わせた (`barLayout.ts`)。タブの記号の大きさは、カスタムシンボルの描き方で、モックの大きさ (24 の方眼) に合わせる。試しのアプリでは、記号が一回り大きく出た
  - 実機で、作り手が帯とタブバーの間 (16 Pro) と帯の幅 (閉じた Duo は短い、開いた Duo は長い) を指摘した。SwiftUI (`tabViewBottomAccessory` と `tabViewBottomAccessoryPlacement`) にも UIKit (`UITabAccessory`) にも、間と幅を変える公開の手段はない (iOS 27.3 の SDK で確かめた)。帯を自前で組めば直せるが、作り手は標準の部品のままにすると決めた (2026-12-18)
  - OS の部品なので、OS の更新でガラスの見た目や寸法が変わることがある。そのときはモックの値を OS に合わせる (下の「失敗と境目」)

- **帯**: 帯の文は読み上げから外し (`accessibilityHidden`)、＋ のボタンにラベル「記録する」とヒントを付ける。＋ は押しても何もせず、触感も付けない。帯の高さは文字を大きくしても 48pt のまま。帯の文字は、拡大を 1.25 倍で頭打ちにする決まり (モックの `stripTextCap`、[`ux/navigation.md`](../../../ux/navigation.md)) を守る。`HONOMEDesign` に、`UIFontMetrics.scaledValue(for:)` で大きくした値を、元の値 × 上限 (`maxScale`) と置き場の上限 (`placeCap`) で頭打ちにする仕組み (`TextScaling.swift`、`textStyle(_:placeCap:leading:)`) を置き、帯の文字に使う。上限なしで試すと、「文字を大きく」(1.35 倍) で文が 2 行で収まり、AX5 では「…」で切れた
  - ＋ の大きさは、OS が帯に与えた高さを読み (`GeometryReader`)、帯の高さ − 12pt の円にする。帯の高さは端末と置き場で変わりうるため (段 4 の小さな形など)。押せる広さは 44pt に広げる
  - ＋ の記号は SF Symbols の `plus` を Light で出す (タブバーの外のボタンの記号)。大きさは、モックの plus (24 の方眼の 5 から 19 に、丸い端) と同じ幅に描ける pt にする。SF Symbols の `plus` は pt の約 0.78 の幅に描かれ (Xcode 27.3 で測った)、モックの箱の大きさ (円の 0.52) のままだと、モックより 4 分の 1 ほど大きく出たため
  - ＋ の円は、モック (`apps/spec/src/shell/Strip.tsx`) と同じ作りにする。内側に白 30% の 0.75pt の線 (モックの `inset` の影を `strokeBorder` で)、影は明るい紙の墨 (`ink`) の 22% で、下へ 6pt、半径 8 (CSS のぼかし 16px の半分)。影の墨は、暗い紙でも明るい紙の墨にする。モックも同じで、暗い紙の墨は明るい色なので影にならないため
  - ＋ の大きさは文字の大きさで変わらないので、「さらに大きな文字」で長押しすると、記号と「記録する」を大きく出す (`accessibilityShowsLargeContentViewer`)。見た目は変わらない
- **ロゴ**: ナビの段の左の項目 (`ToolbarItem(placement: .topBarLeading)`) に置き、ガラスの下地を外す (`sharedBackgroundVisibility(.hidden)`)。大きさは `fixedSize()` で文字の幅に合わせる。付けないと、iPhone で「H…」に切れた。ロゴの形は `packages/design/src/logo.ts` から書き出したベクターの画像にし、読み上げは「ほのめ」
  - 左の端は、ページの余白 20pt にそろえる ([`design/patterns.md`](../../../design/patterns.md))。OS はナビの段の左の項目を、iPhone では左から 16pt、Duo の 3 つの形では 20pt に置く。そこで、ロゴの箱が置かれた位置とページの左の端を測り (`onGeometryChange`)、箱の中の絵だけを、ページの余白との差の分ずらす (`offset`)。余白 (padding) で足すと項目の大きさが変わり、OS がナビの段を組み直して、測った値が落ち着かないため。シミュレータでは、iPhone 17 Pro で 4pt ずらして 20pt、Duo の外の画面で 0pt のまま 20pt になった。Duo の開いた縦と本の形は、実装の工程の確かめの一覧に入れる
  - この置き方で、Duo の外の画面、開いた縦、本の形のどれでも、ロゴは左上に残り、右の帯に移らなかった
  - スクロール: iPhone では、スクロールしてもロゴは残り、ページはロゴの下を流れる。Duo の外の画面では、下へスクロールすると OS がナビの段ごとロゴを上へ隠し、上へスクロールすると戻した。右の帯のボタン (歯車で試した) は残った。`tabBarMinimizeBehavior(.never)` も `toolbarVisibility(.visible, for: .navigationBar)` も効かなかった (ずれは下)
- **大きな題**: OS の大きな題 (`navigationTitle` の large) は使わず、ページの中の文字として置き、見出しの印 (`isHeader`) を付ける。OS の大きな題にすると、Duo の外の画面で題がナビの段に入り、ロゴが右へ押し出された。日々には、読み上げだけの見出し「日々」を置く
  - `navigationTitle` には、タブの名前を渡しておく。戻るボタンの長押しの一覧のように、OS が題を使う所のため。段 0 では、ナビの段に OS の題を出さない (`.navigationBarTitleDisplayMode(.inline)` で大きな題の場所を取らず、`.toolbar(removing: .title)` を、いつも付ける)
  - スクロールしたときにナビの段に小さな題を出すかは、段の題を決める段 ([`design/patterns.md`](../../../design/patterns.md)) で決める。出すときの作りは、試しで次のとおり確かめた
    - `.toolbar(removing: .title)` を、`onScrollGeometryChange` で、ページの題が見えている間だけ付ける: スクロールの途中で付け外しが切り替わると、一覧が頭へ戻った (iPhone 17 Pro、Duo の外の画面)。使えない
    - `navigationTitle` を持ったまま、ナビの段の真ん中 (`ToolbarItem(placement: .principal)`) に小さな題を置き、ページの題が見えている間は透明にする: iPhone 17 Pro では、ページの題が上へ抜けると真ん中に小さな題が出て、ロゴは左に残った。Duo の外の画面でも、上へスクロールしてナビの段が戻ると真ん中に小さな題が出て、ロゴは押し出されなかった。出すなら、この作りにする
- **上の段のボタン**: 段 0 にはないが、右のボタンを `ToolbarItem(placement: .topBarTrailing)` で試すと、Duo の外の画面と本の形では OS が右の帯 (時刻と電池の下) へ移し、開いた縦ではナビの段に残った。[`design/layouts.md`](../../../design/layouts.md) の「右の縦の帯」の決まりは、この作りで出せる
- **Duo の組み**: 外の画面は幅の段 (`horizontalSizeClass`) が compact、内の画面は縦も横も regular だった。タブバーと帯を右の帯へ移すのは OS がし、タブの名前はどの組みでも記号だけなので、段 0 でアプリが組みで切り替えるものはない。帯のある画面 (外の画面、本の形) では、OS がナビの段を上から 24pt に置き、モックの「上から 24pt 下げて始める」と合った
- **時刻と電池**: Duo の外の画面では、右の帯のいちばん上にカメラの穴があり、時刻はその下 (上から約 85〜100pt)、電池はさらに下 (約 105〜150pt) に出た。モックの 88pt とほぼ合う。本の形ではカメラの穴がなく、時刻は帯の上の端 (約 30〜45pt) に出た。モックは本の形でも 88pt に置いている。実機の見え方は、作り手の Duo で確かめる
- **状態**: 段 0 で、持ち方を決める。選んだタブと、各タブのページの道 (`NavigationPath`) を、`NavigationStack` と `NavigationSplitView` の外に、画面 (scene) ごとの `@Observable` のモデルで持つ。Duo を開くと 1 段多く左右に並べる組み (`NavigationSplitView`)、閉じると 1 段ずつの組み (`NavigationStack`) になるが、どちらも同じモデルから組み直すので、いまの場所が残る ([`design/layouts.md`](../../../design/layouts.md) の「開いても閉じても、いまの場所はそのまま」)。モデルは `@SceneStorage` に符号にして書き、OS がアプリを裏で閉じたあとも戻す。作り手がアプリを閉じて開き直すと日々で開く
  - 符号にするとき (`ShellModel.encoded()`)、書けないページ (Codable でないもの) のあるタブの道だけを落とし、選んだタブとほかのタブの道は残す。1 つのページが書けないだけで、選んだタブまで失わないため
  - 段 0 はページが 1 段なので、道は空のまま。シミュレータでは、Duo を開いた縦で検索のタブを下までスクロールしてから閉じると、外の画面でも検索のタブとスクロールの位置のまま出た (`TabView` がタブの画面を持ち続けるため)
- **紙の肌理**: モックの肌理 (`apps/spec/src/components/PaperGrain.tsx` の SVG のタイル。`feTurbulence` の雑音) を、同じ元から同じバイトの PNG に書き出す。SVG の仕様にある雑音の式を Node で計算し、Node の標準の `zlib` で PNG に書く。外の描画の道具に頼らないので、どの Mac でも同じものになる。@2x と @3x を書き出し、同じ重ね方で敷く
- **起動の画面**: Info.plist の `UILaunchScreen` で、紙面の色 (`UIColorName`) の上に、ロゴの横組み (`UIImageName`。シンボル「皿と箸」が左、テキストロゴが右) を出す。動きは付けず、起動にかかる間だけ出す (待ちの時間は足さない)。明暗は、色と画像のアセットで切り替わる
  - OS は画像を、安全域ではなく画面の全体の真ん中に、画像の大きさのまま出す。そこで横組みは、テキストロゴの高さが、各タブの最初のページの左上のロゴと同じ (`packages/design` の `layout.ts` の `wordmarkHeight`) になる大きさで書き出す。起動の画面から最初のページへ替わるとき、ロゴの大きさが変わらずにつながり、どの端末でも、文字の大きさを変えても同じ大きさになる
  - 起動の画面は画像に色を付けられないので、横組みは、紙面ごとの金 (明暗 × 高コントラストの 4 通り。アプリの中のロゴが使う `Color.gold` と同じ値) で描いたファイルを、画像のアセットの見え方ごとに持つ (`logoLockup`)
  - 横組みの置き方 (シンボルとテキストロゴの位置と大きさ) は、`docs/design/logo/lockup-horizontal-gold.svg` から `build-logo.ts` で `logo.ts` の `logoLockupHorizontal` に書き出し、モックと iOS の書き出しの道具はそこから描く
  - 皿の輪の隙間 (箸がまたぐ所) を、ロゴの SVG はマスクで切っている。macOS の SVG の描き方 (アセットのカタログと同じ CoreSVG) で描くと、マスクが粗く描かれて切り口がぼけた。そこで、隙間を切ったあとの輪を、塗りの形として `packages/design` の `logoPlatePieces` で計算する (輪の 1 本が 2 つに分かれ、切り口は箸の外の縁から隙間の半分だけ離れた直線)。書き出す SVG は、変形もマスクもない、塗りの形だけにする。モックも同じ形で描く
- **アプリのアイコン**: Icon Composer の形 (`.icon`) で持ち、層は皿と箸の 2 つ ([`design/logo/README.md`](../../../design/logo/README.md))。墨の地は層にせず、`.icon` の地の色 (`icon.json` の `fill`) にする。明暗、色付き、クリアで、OS が地を扱えるようにするため。`fill` が `logo.ts` の墨の地と合うかは、書き出しの確かめで見る。層の SVG は `packages/design/src/logo.ts` から書き出し、手で描き直さない。層の置き方とガラスの設定だけを Icon Composer で決めて、`.icon` の中の設定 (JSON) をコミットする。CI の書き出し直しで、層が元とずれたら気づく。色付きとクリアは、Icon Composer の見本と、シミュレータのホーム画面の「カスタマイズ」で替えて撮り、実機でも見る
- **アイコンの下の名前と読み**: 表示名「HONOME」と読み「ほのめ」(`CFBundleSpokenName`) を、言葉の元からビルドの設定 (`Config/Generated/AppNames.xcconfig`) に書き出し、`Config/Info.plist` の `CFBundleDisplayName` と `CFBundleSpokenName` で使う。行き先ごとに名前が違う (開発用の版は「HONOME 開発」) ので、文字列の表ではなく行き先の xcconfig で切り替える。ホーム画面の読み上げで効くかは、Apple の文書にはっきりした説明がないので ([CFBundleSpokenName](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundlespokenname)、[開発者フォーラム](https://developer.apple.com/forums/thread/734545))、実機で確かめる
- **向き**: [ADR-0005](../../../adr/0005-devices-and-layouts.md) のとおり、iPhone と Duo の外の画面は縦だけ、Duo の内の画面は OS に任せる。Info.plist では縦と横を許し、アプリの側で、窓の幅の段か高さの段のどちらかが compact のときは縦だけを返す (`application(_:supportedInterfaceOrientationsFor:)`)。横に持った iPhone は高さが compact になるので、幅だけを見ると横を許してしまうため。決まりは `HONOMEShell` の `WindowOrientations` に置いてテストし、窓がまだないときは Info.plist の向きのままにする。窓の段が変わったときに加え、開いたときにも読み直す (`onChange(of:initial: true)`)。iPhone を横にしても回らないこと、横に持ったまま開いても縦で開くこと、Duo の内の画面では本の形になることを、UI テスト (`DeviceTests`) で確かめた。`UIRequiresFullScreen` は付けない (Duo の内の画面で、アプリが黒い縁の中に出るため)

### パターンを id で開く方法

- パターンの id と開く道 (`path`) は、モックと同じく `stage.json` の `mock.groups` を正にする。iOS の側に別の一覧を持たない
- 開発用の版 (下の「行き先」が開発。`INTERNAL` の旗) だけ、起動の引数 `-route "<path>"` を読む。`#if DEBUG` では分けない。撮るときもリリースの構成で組めるようにするため。道はモックと同じ書き方 (`/library?grain=0`) で、`/` と `/library` `/friends` `/search` でタブを選び、`/launch` で起動の画面、`/developer` で開発用の画面を開き、`grain=0` で肌理を消す。問い (`?` のあと) のキーは `device`、`theme`、`text`、`grain` の 4 つだけを受ける。はじめの 3 つは撮る道具がシミュレータの側で整えるので、アプリは読み飛ばす。ほかのキーがあれば起動を止める。綴りを違えて、気づかずに別のパターンを撮らないため。`-route` で開いたときは、`@SceneStorage` から戻した状態を読まず、書きもせず、動きを止め、画面が落ち着いてから撮れるようにする。最初の描画のあとに、出したことの印 (アプリのコンテナの `Library/Application Support/HONOME/PatternShown.txt` に道筋) を書く。起動の画面は `/launch` のパターンと同じ見た目で、画素では見分けられないため、撮る道具はこの印で、パターンが出たことを知る
- 道の読み方は、パッケージの `HONOMEInternal` (`LaunchRoute`) に置いてテストし、窓の始まり (`HONOMEShell` の `WindowStart`。選ぶタブ、肌理、起動の画面、開発用の画面) を返す。アプリは `INTERNAL` の旗の中でだけ呼び、毎日使う版はいつも前の居場所から始める。パッケージの product はどの構成にもリンクされ、Swift の型の情報は外されないので、`LaunchRoute` の文字列は毎日使う版のバイナリにも残る (呼ばれないので動きはしない)
- 撮る道具は `apps/ios/Scripts/shoot-ios.ts` (Node の型の取り除きで動き、依存を足さない) と `task stage:shoot-ios -- <段> [id ...]`。数分かかるので、エージェントは裏で流す。`stage.json` の shot ごとに、次をする
  - shot の `device`、`theme`、`text` (欄か、`path` の問い) は、モックの撮る道具と同じ読み方 (`.claude/skills/stage-flow/scripts/build.mjs` の `shotSettings`) で読む。欄と問いが食い違えば止まる
  - `device` からシミュレータを選ぶ (なければ作り、消さない): `phone` は iPhone 16、`pro` は iPhone 16 Pro、`se` は iPhone SE (第 3 世代)、`max` は iPhone 16 Pro Max、`duo-*` は iPhone Duo。名前に HONOME を付け、iOS は選んでいる Xcode のシミュレータの SDK の版にする。状態の段は 9:41、電池は満タンに固定する (`simctl status_bar`)
  - `theme` で明暗 (`simctl ui appearance`)、`text` で文字の大きさ (`simctl ui content_size`。`xxxl` は `extra-extra-extra-large`、`ax3` は `accessibility-extra-large`) を OS の設定として変える。アプリの中で上書きするより、OS の部品 (タブバー、状態の段) まで本物と同じに出るため
  - 起動の引数 `-route` で開き、出したことの印 (上) を待ち、続けて撮った 3 枚が同じになるのを待ってから、`simctl io screenshot` で撮り、モックと同じ倍率 (2 倍) の JPEG にして `shots/impl/<id>.jpg` に置く。印か同じ 3 枚が 20 秒で来ないとき、アプリが落ちたときは、撮らずに止まる。落ち着く前の画面を撮らないため
- シミュレータはどのチェックアウトとセッションにも 1 つなので、撮る道具は一時のフォルダ (`honome-shoot-ios/lock`) に、動いている道具のプロセスの番号を書いて場所を取り、ほかの道具が動いている間は始めない。書いた道具が死んでいれば、場所を取り直す
- 撮り終えたら、止められたとき (Ctrl-C) も、シミュレータを見つけたときの形に戻す。明暗と文字の大きさ、状態の段、ホーム画面の最初のページ、Duo は閉じる、開いたアプリは閉じる、道具が入れた版と UI テストのランナーは外す、道具が上書きした版と外した版は、前にあった版をデータごと入れ直す (道具の作業のフォルダに写しておく)、道具が起こしたシミュレータは止める
- 撮る道具は、シミュレータに入っている版を読む前に、`simctl listapps` の一覧が、実際に入っている版 (データのフォルダの `Containers/Bundle/Application` の .app) と合うのを待つ (2 分まで。合わなければ、何が合わないかを言って止まる)。止める直前に版を入れたり外したりしたシミュレータは、次に起動してから 20〜45 秒、`listapps` と `get_app_container` が前の一覧のまま答え、上書きする版を消えたフォルダに探して止まったり (ENOENT)、入っている版を見落として写さずに上書きしたりしたため。道具の戻す手順が、まさにこの形でシミュレータを止める
  - 一覧を取って読む (`listapps` と `plutil`) のが 2 分のうちに終わらないときは、それを止め、終わらなかったことを言って止まる。前の回の一覧が合わず、取り直している間に期限が来たときも、合わないままとは言わず、終わらなかったと言う (前の回の差分は添える)。取るのと読むのは分けない。どちらで止まっても、することは同じため
  - 入っている版のフォルダは、直に読む。まだないとき (ENOENT) だけを、版がないとみなす。あるのに読めないとき (権限がないなど) は、その失敗のまま止まる。読めないフォルダを空とみなすと、前の一覧にも版が出ていないとき、空どうしで合うとみなし、写さずに上書きしてしまうため。`existsSync` は、読めないときもないときと同じに答えるので使わない
  - `listapps` や `plutil` の失敗、フォルダの読み取りの失敗は、2 分待っても合わないという文に置き換えず、元の失敗のまま伝える。待ちの期限切れは、専用の型 (`TimedOut`) で見分ける
- 撮る道具の待ちは、待っている間に流すコマンド (一覧を読む `simctl listapps`、同じ 3 枚を撮る `simctl io screenshot`) にも期限を効かせる。期限が来たらそのコマンドを止め、止まってから、待ちを失敗させて元に戻す手順に進む。コマンドが返らないまま、期限を過ぎても待ち続け、撮る場所 (lock) を放さなくなるのを防ぐため。止まるのを待たずに進むと、撮る場所を放したあとも前のコマンドが動き、次の実行と同じ作業のファイルに書きうる。止まるのを待っても、待つのは下の猶予までに収まる。期限の前に止められたときは、期限が来ても、止められたこととして終わる (終了コードは、Ctrl-C の SIGINT なら 130、SIGTERM なら 143)
  - 止めたコマンドが 5 秒のうちに終わらないときは、SIGKILL で止める。止められたとき (Ctrl-C) も同じにする。SIGTERM を受けても終わらないコマンドが残ると、道具は待ちを抜けても、そのコマンドが終わるまで終われないため。5 秒は、止め方に手間のかかるコマンド (xcodebuild はビルドを取りやめる) が自分で終われる長さにした
  - 止めたコマンドが終わったら、そのコマンドが起こしたプロセスが標準出力を持ったままでも、道具の側のパイプを閉じる。閉じないと、そのプロセスが終わるまで、コマンドが終わったことにならないため
- Duo の閉じる・開く・横にするは、`simctl` ではできなかった (命令がない)。撮る道具は、UI テストの `HONOMEUITests/ScreenshotTools.swift` を流して形を替える。縦に立ててから開き具合 (`XCUIDevice.hinge`、Xcode 27.3 から。閉じて 0、開いて π のラジアン) を替え、本の形はそのあと横にする。替えたあと、画面の形 (本の形は横長、外の画面は幅が 560pt より狭い) になるのを待ってから撮る。外の画面は `--display=1`、内の画面は `--display=3` で撮れた
- `app-icon` はホーム画面を明暗で撮り、色付きとクリアのアイコンは実機で見る。`launch` は `-route /launch` で、起動の画面と同じ画面 (紙面と横組みのロゴ) を出して撮る

### プロジェクトの形 (`apps/ios`)

- `apps/ios/HONOME.xcodeproj` を 1 つ置き、ソースのフォルダは Xcode のフォルダ同期 (`PBXFileSystemSynchronizedRootGroup`) にする。ファイルを足してもプロジェクトのファイルが変わらないので、並行で動くエージェントの変更がぶつかりにくい。設定は `apps/ios/Config/*.xcconfig` に書き、プロジェクトのファイルには持たない。差分で設定の変更が読めるため
- 決まりの処理と生成したトークンは、ローカルの Swift パッケージ (`apps/ios/Packages/HONOMEKit`) に分ける。パッケージは Mac の上で `swift test` で流せ、シミュレータを待たない
  - `HONOMEDesign`: トークン、書体、文字と余白の拡大
  - `HONOMEDomain`: 決まりの処理
  - `HONOMEShell`: 窓の居場所 (`ShellModel`)、窓の始まり (`WindowStart`)、向きの決まり (`WindowOrientations`)
  - `HONOMEDiagnostics`: 版の履歴と、落ちたときの記録の保存。画面の枠と関わらず、ファイルだけを扱う
  - `HONOMEInternal`: 開発用の版だけが使う `-route` の読み方
- XcodeGen と Tuist は使わない。どちらも Xcode の新しい形 (フォルダ同期、String Catalog の記号の生成) に遅れて付いていく道具で、道具の版と Xcode の版の両方を合わせ続けることになる。フォルダ同期と xcconfig で、生成の道具が解いていた問題 (ぶつかる、読めない) は解ける。プロジェクトのファイルを手で書いても組めることは、試しのアプリで確かめた
- **構成 × 行き先**: xcconfig を、構成 (Debug、Release) と行き先 (開発、本番) の掛け合わせの 4 つで組む。共通の `Base.xcconfig` に、構成の xcconfig と行き先の xcconfig を重ねる
  - 行き先が開発: Bundle ID の後ろに `.dev` を付け、表示名とアイコンに開発用の印を付ける (例: 名前は「HONOME 開発」、アイコンに帯)。`INTERNAL` の旗を立て、`-route`、わざと落とす操作、記録の一覧の画面、裏の試しの画面を入れる
  - 行き先が本番: 印も旗もない。作り手が毎日使う版は、Release × 本番
  - 毎日使う版と開発用の版は Bundle ID が違うので、1 台に 2 つ並び、開発用の版を入れ直しても毎日使う版の中身は残る
  - 段 1 では、行き先の xcconfig にサーバーの行き先を足すだけにする
- **署名**: 署名のチームの ID と、そのチームで使う Bundle ID の頭は、git に入れない手元の `apps/ios/Config/Local.xcconfig` に書き、共通の xcconfig から `#include?` で読む。リポジトリは公開なので、チームの ID を載せない。書き方の見本 (`Local.example.xcconfig`) だけをコミットする。CI は署名しないので、手元の設定がなくても組める
- 設定: Swift 6 の言語モード、並行処理の検査は `complete`、`TARGETED_DEVICE_FAMILY = 1` (iPhone だけ)、Info.plist は設定から作る (`GENERATE_INFOPLIST_FILE`)、開発の言語は日本語 (`developmentRegion = ja`、`knownRegions` は `ja` と `Base` だけ)、`STRING_CATALOG_GENERATE_SYMBOLS = YES`、`SWIFT_EMIT_LOC_STRINGS = NO`、Release は `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym`。依存のパッケージは足さない (足すときは前もって確かめる)
- プロジェクトの形式 (Project Format) は、CI の Xcode (27.0 から) で開ける版に留める
- `.gitignore`: `ios/` と `android/` は `apps/ios` にも当たるので、実装の工程で Expo のアプリの下 (`apps/mobile/ios/` など) に絞る ([`docs/tech/README.md`](../../../tech/README.md) にある決まり)。同じ変更で、`xcuserdata/`、`DerivedData/`、`apps/ios/Config/Local.xcconfig` を足し、`biome.json` の `files.includes` から `apps/ios/**/*.xcassets` と書き出したファイルのフォルダを外す。Xcode が書く JSON を Biome が書き直さないようにするため

### 版を作って入れる道具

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
- **上書きの確かめ**: アプリは、初めて開いた日時と、入った版の履歴 (版の番号、コミットの SHA、その版で初めて開いた日時) を、端末の中に JSON で書く。新しい版を上書きで入れたあと、開発用の画面で、前の版の行が残っていることを見る。範囲の「新しい版を上書きで入れ直せる」の確かめにする
  - 履歴の JSON が読めないとき (壊れた、形が変わった) は、`BuildHistory.unreadable-<UTC の時刻>.json` の名前で脇へ移し、新しい履歴を始める。読めないまま上書きして前の行を消さず、あとで中を見られるようにするため。開発用の画面は、履歴や記録が読めないとき、読めなかったことと理由を出す

### 対応する OS と端末

- iOS 27.0 から、iPhone だけ。iOS 27 は iOS 26 と同じく iPhone 11 以降と SE (第 2 世代) 以降で動き、外れる機種がない ([Apple のサポート](https://support.apple.com/en-asia/128058))。作り手の iPhone 16 Pro と Duo、家族の iPhone 16 はどれも入る
- 27.0 にするのは、確かめる OS を 1 つにするため。タブバーと帯の寸法や動きは、OS の版で変わる。iOS 27 で足された MetricKit の `MetricManager` も使える
- 家族の iPhone 16 は、家族に配る段 18 の前に iOS 27 にしてもらう。公開の前 (段 24) に、そのときの OS の広がりを見て下限を見直す

### packages から Swift へ (色、言葉、記号)

正は 1 つにし、Swift の側は書き出したものだけを持つ。書き出したファイルは手で直さず、コミットする (Xcode のビルドに Node を要らなくするため)。

- **2 段で書き出す**: `packages/` は、OS に寄らない平たいデータ (色、寸法、言葉、記号の線。JSON にできる値だけ) を出す関数を持つ。それを読んで OS の形にする道具は、使う側に置く (`apps/ios/Scripts/gen-ios.ts`。Node 24 の型の取り除きで動かし、依存を足さない)。共有のライブラリがアプリを読むことはない。Android を作るときは、同じ平たいデータを読む道具を `apps/android` の側に足すだけで済む
- **書き出す先**: 書き出したものは、専用のフォルダ (`apps/ios/HONOME/Generated/`、パッケージの `Generated/`、`apps/ios/Config/Generated/`、アイコンの層) にだけ置き、書き出すたびにフォルダを消して作り直す。消えた元の分が残らないようにするため。書き出し (`task gen:ios`) は、一時のフォルダにすべてを書いてから、専用のフォルダを入れ替える。途中で落ちても (記号を面にする Swift のスクリプトが落ちる など)、半分だけ書き出したフォルダが残らないため。数は決まった桁 (小数 4 桁) で丸め、出力が揺れないようにする
- **ずれの確かめ** (`task gen:ios:check`): 作業ツリーには何も書かない。stage した中身を一時のフォルダに出し (`git checkout-index`)、そこで stage した道具で書き出し直し、書き出したフォルダを index と比べる (足した、変わった、消えたファイル)。コミットの前のフックで、作業ツリーの途中の変更ではなく、コミットする中身を確かめるため。CI では index がコミットと同じなので、コミットしたものを確かめる。足し忘れた新しいファイルにも気づける
- `.gitattributes` で、書き出したフォルダに `linguist-generated` を付け、GitHub の差分で畳む
- 道具の入口は `task gen:ios`

| もの                       | 元                                                               | 書き出す先                                                                                                                                                       | 確かめたこと                                                                                                                |
| -------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| 色                         | `packages/design/src/colors.ts` (明暗 × 高コントラストの 4 通り) | アセットの色 (`*.colorset`)。Xcode が `Color.gold` のような名前を作る                                                                                            | 4 通りの色のアセットが組め、`Color.gold` で使えた。タブの金と ＋ の金が明暗で替わった                                       |
| 余白、角丸、文字の段、動き | `packages/design/src/layout.ts`、`type.ts`、`motion.ts`          | `Tokens.swift` (定数だけの enum と、文字の拡大の頭打ちの仕組み)                                                                                                  | 段 0 で使うのは文字の段と紙面の色まで                                                                                       |
| 言葉                       | `packages/copy` (いまの `apps/spec/src/copy.ts` から移す)        | `Localizable.xcstrings` (日本語)、開発用の版だけの `Development.xcstrings`、ホーム画面の名前と読みの `AppNames.xcconfig`。キーは `tabs.days` のような決まった id | `STRING_CATALOG_GENERATE_SYMBOLS` で、Swift から `.tabsDays` のように型のある名前で呼べた。キーの打ち間違いはビルドで落ちる |
| 記号                       | `packages/design/src/icons.ts`、`groupMarks.ts` (24 の方眼の線)  | カスタムシンボル (`honome.tab.days.symbolset` など)                                                                                                              | 下の「記号」                                                                                                                |
| ロゴ、アイコンの層、肌理   | `packages/design/src/logo.ts`、`PaperGrain.tsx`                  | ベクターの画像 (テキストロゴと、起動の画面の横組み)、`.icon` の層の SVG、PNG                                                                                     | まだ (実装の工程で)                                                                                                         |
| 書体                       | `packages/design/src/type.ts` の `bundledFonts`                  | `HONOMEDesign` の `Generated/Fonts/` (書体と使用許諾)。`Tokens.swift` は PostScript の名前で呼ぶ                                                                 | 下の「書体」                                                                                                                |

- **言葉**: 言葉の元を `packages/copy` に移し、仕様のモックと本番の両方がそこを読む。文字列の表 (`Localizable.xcstrings`) は書き出しだけで作り、Xcode がコードから文字列を拾って表に足さないようにする (`SWIFT_EMIT_LOC_STRINGS = NO`)。書き出しの道具は、Xcode が書くのと同じ JSON の形 (キーの順、字下げ、`" : "`) で書き、Xcode で開いても差分が出ないようにする。表示名と読みは、上の「アイコンの下の名前と読み」のとおりビルドの設定に書き出す。開発用の版だけの言葉 (開発用の画面、アイコンの長押し) は、`packages/copy` の `developmentCopy` に分け、別の表 (`Development.xcstrings`) に書き出す。Swift からは表の名前を付けて `.Development.title` のように呼ぶ。毎日使う版は、この表をビルドから外す (`EXCLUDED_SOURCE_FILE_NAMES`)。開発用の言葉を毎日使う版に持ち込まないため。CI で、Swift のコード (書き出したフォルダの外) に、`Text("…")` の文字の直書きと、`Color(red:…)` のような色の直書きがあれば落とす
- **記号**: タブの 4 つ (時計、本の棚、2 人、虫めがね) と大分類の記号を、24 の方眼の線から SF Symbols の型 (静的なテンプレート) に書き出す。線は、SF Symbols の `circle` を太さ (9 段) と大きさ (3 段) ごとに測った太さで面にし、重なりを 1 つの形にまとめる。こうすると、OS が文字の太さと大きさに合わせて記号を選ぶ
  - 名前の決まり: `icons.ts` の名前が `honome.` で始まるものをカスタムシンボルとして書き出し、ほかは SF Symbols の名前として扱う。一覧は `icons.ts` の 1 つだけにする。実装の工程で、タブの 4 つの `sf` を `honome.tab.days`、`honome.tab.library`、`honome.tab.friends`、`honome.tab.search` に替える。Swift は、書き出しの道具が作る名前の一覧 (`Symbols.swift`) から呼び、名前を手で書かない。塗りの形 (`.fill` の名前) は作らない
  - 太さ: タブバーでは Light を使う。`UIImage.SymbolConfiguration(weight: .light)` を付けた画像で渡すと、線が細くなった
  - 線を面にする所は Mac の CoreGraphics が要るので、Node が線を JSON で渡し、Swift のスクリプト (`apps/ios/Scripts/symbols.swift`、Apple の標準の枠組みだけ) が書く。CoreGraphics の出す形は macOS の版で細かく揺れうるので、CI では記号を書き出し直さない。代わりに、入力 (元の線、太さの表、2 つの道具) のハッシュを記号の隣 (`Generated/Symbols/inputs.sha256`) に書き、CI は Node で入力のハッシュを計算して比べる。違えば「記号を書き出し直す」と言って落とす
  - 試しのアプリで、5 つ (タブの 4 つと麺) を書き出し、アセットに入ることを確かめた。タブバーでは、4 つとも塗られずに線のまま、モックと同じ形で並んだ
  - SF Symbols を使わない理由: タブバーに SF Symbols の `clock`、`person.2`、`seal` を置くと、OS が塗りの形に替えた。`magnifyingglass` は塗りの形がないので、線のまま残った。外し方を、修飾子なし (起動の引数 `-variants unset`)、`TabView` に `.environment(\.symbolVariants, .none)` (`-variants noneTab`)、各タブの `Label` に同じもの (`-variants noneItem`) の 3 通りで試し、どれも塗りのままだった。名前を添えても (`-labels text`)、`UIImage` で渡しても同じだった。塗りの時計と 2 人に、線の記号が混ざって並ぶとそろわないので、4 つともカスタムシンボルにする ([`design/tokens.md`](../../../design/tokens.md) とのずれは下)
  - 選んだタブでも記号を塗らない決まり (作り手の判断。はんこのときに決め、本の棚にも当てる) は、塗りの形を作らないことで守られる
- **書体**: 欧文の書体 (Cormorant Garamond の Medium と SemiBold) を、アプリに入れる。書き出しの道具が、ワークスペースに入っている npm のパッケージ (`@expo-google-fonts/cormorant-garamond`。プロトタイプが読む) から、書体のファイルと使用許諾 (SIL Open Font License 1.1。書体と一緒に配るときに添える決まり) を `HONOMEDesign` の資源 (`Generated/Fonts/`) にうつす。依存のパッケージは足さない
  - `type.ts` の `fontFamilies` は、Expo が書体を登録する名前 (`CormorantGaramond_500Medium`) のまま、仕様のモックが読む。iOS は `bundledFonts` の PostScript の名前 (`CormorantGaramond-Medium`) で呼ぶ。Expo の名前は iOS が知らず、別の書体に落ちるため
  - `bundledFonts` に、ファイルの SHA-256 を持つ。書き出すときにパッケージのファイルと比べ、パッケージの更新で書体が黙って替わらないようにする
  - CI は iOS の側のパッケージだけを入れ、書体のパッケージがない。ずれの確かめでは、記号と同じく書体を書き出し直さず、うつした書体を宣言の SHA-256 と比べる (パッケージが入っていれば、パッケージのファイルと使用許諾とも比べる)
  - アプリは、文字の段の書体を初めて求めたときに、書体をプロセスに登録する (`BundledFonts`、`CTFontManagerRegisterFontsForURL`)。Swift のテストで、どの `FontRole` も名前の書体が見つかることを確かめる (CoreText は知らない名前に別の書体を返すので、見つかった書体の PostScript の名前を比べる)
  - 段 0 の画面は欧文の段 (日付、順位) を使わないので、見た目は変わらない

### データの型と ID、移し替え

- 段 0 は記録もアカウントも作らない。端末に持つのは、画面の状態 (`@SceneStorage`) と、入った版の履歴の JSON だけで、サーバーには送らない。記録の ID とサーバーは段 1 で決める
- 戻せない ID は Bundle ID だけ。扱いは下の「作り手の iPhone に入れる道」の 4

### サーバーと API

- 段 0 にはない
- 段 1 へ持ち越す: サーバーは、いくつもの Bundle ID (チームごとの仮の ID、開発用の版の `.dev`、のちの本番の ID) と、それぞれの Google のクライアント ID からのログインを受ける形にする。チームが替わっても、ログインし直せば同じ記録に戻れるようにするため

### 外部のサービスと月の費用

| もの                    | 費用                                                                                                                                                                                                                                                                                                                                                                        |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| GitHub Actions (CI)     | 公開のリポジトリは、標準のランナー (macOS を含む) が無料 ([GitHub の料金](https://docs.github.com/en/billing/concepts/product-billing/github-actions))。非公開にすると macOS は 1 分 0.062 ドル ([ランナーの料金](https://docs.github.com/en/billing/reference/actions-runner-pricing))。iOS の 1 回を 10 分、月 100 回と見ると、月 1,000 分で約 62 ドル (無料の枠を引く前) |
| Apple Developer Program | 申し込みの前は 0。申し込むと年 99 米ドル ([Apple](https://developer.apple.com/programs/jp))。円での額は申し込みの画面で確かめる                                                                                                                                                                                                                                             |
| 落ちたときの報告        | MetricKit (OS の仕組み) で、0                                                                                                                                                                                                                                                                                                                                               |

### 作り手の iPhone に入れる道

作り手は、まだ Apple Developer Program に申し込んでいない。申し込む時期と名義は、カルテの問いで作り手に聞く (下の 5)。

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
- 作り手は、初めて使う Mac の Xcode に Apple Account でサインインし、ペアリングした iPhone ごとにデベロッパモードをオンにする。操作は [iOS の README](../../../../apps/ios/README.md#作り手の-iphone-に入れる) を参照。道具が行う端末登録と証明書の確認は、上の「版を作って入れる道具」を参照
- 最初の 1 回はケーブルでつなぎ、「このコンピュータを信頼」を許可する (iOS 27 では、Mac の Device Hub の「近くの端末をペアリング」で、同じ Wi‑Fi からつなぐこともできる)。そのあとは、同じ Wi‑Fi にいれば、ケーブルなしで入れられる ([Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)、[コマンドラインからの操作](https://developer.apple.com/documentation/xcode/interacting-with-devices-using-the-command-line))。Personal Team でもケーブルなしで入れられるかは、文書に書かれておらず、段 0 の実機で確かめる
- Personal Team で入れたアプリは、初めて開く前に、iPhone の「設定 → 一般 → VPN とデバイス管理」で開発元を信頼する

**2. 段 0 の実機で推す道**

申し込みの前の道 (Personal Team) で、Mac から直接入れる。段 0 で入れるのは作り手の iPhone 16 Pro と Duo の 2 台で、3 台の上限に収まる。段 0 に記録はなく、7 日で開かなくなっても、入れ直せば済む。使う機能 (タブ、帯、状態の復元、MetricKit) は、どれも無料のまま使える。

この道では ipa を書き出さないので、作り手の決めた「ipa を直接入れる」(作り手の判断、2026-12-13) とずれる (下の「前の決めごととのずれ」)。申し込んだあとは、同じ道具で ipa を書き出して入れる道に戻せる。

**3. 無料の道の数の上限と、アプリの分け方**

- 1 台に入れられるのは 3 つまで。毎日使う版、開発用の版、試しのアプリ の 3 つにする
- 裏で進める試し (下) は、試しごとにアプリを作らない。Bundle ID が 1 つの「試しのアプリ」に、試しを選ぶ画面を置いて入れるか、開発用の版の隠れた画面に入れる。7 日に 10 までの App ID を使い切らないため

**4. Bundle ID (エンジニアが決めた)**

個人の側では仮の ID を使い、本番の ID は法人のチームで初めて登録する。

- Personal Team で使った Bundle ID は、Personal Team の側から消せない (Personal Team には識別子を扱う画面がないため)。使っているあいだは、ほかのチーム (同じ人の有料のチームや法人のチーム) からは「使えない」と出る。公式の比べの表には、無料の枠の App ID は 7 日で切れるとあり、Apple の技術者も、最後の署名が切れれば空くはずだと書いているが、本人も記憶だとしていて、空くとは言い切られていない。Apple の技術者は、別の ID に替えるのを勧めている ([メンバーシップの比べ](https://developer.apple.com/support/compare-memberships/)、[開発者フォーラム 1](https://developer.apple.com/forums/thread/855896)、[開発者フォーラム 2](https://developer.apple.com/forums/thread/843925))。App Group も同じ
- いちばんの理由は、有料の個人のチームに登録した ID が、期限で切れず、法人のチームへも移せないこと。移す道は App Store の移管だけで、公開した版のあるアプリに限られる ([移管の条件](https://developer.apple.com/help/app-store-connect/transfer-an-app/app-transfer-criteria))。本番の ID を個人の側で登録すると、法人のチームで出すときにその ID を使えない
- 仮の ID は、本番と見分けられる形にする: Personal Team は `dev.honome.personal`、有料の個人のチームは `dev.honome.individual`。開発用の版は後ろに `.dev`、試しのアプリは `.lab` を付ける。本番の ID の文字は、法人とドメインが決まったときに決める
- チームが替わるたびに、iPhone では別のアプリとして入り、新しいアプリでログインし直す。段 0 と段 1 には記録がないので、困ることはない。段 2 からは、送れていない記録や写真が端末に残っていないことを確かめてから替える。記録はサーバーにあるので、ログインし直せば戻る
- プロトタイプ (`apps/mobile/app.json`) の `app.honome.ios` と、仕様のモック (`apps/spec/app.json`) の `app.honome.spec` は、本番のように見えるので、実装の工程で `dev.honome.prototype` と `dev.honome.spec` に替える。どちらも、実機向けのビルド (`expo run:ios --device` など) をしない。Personal Team に押さえられ、3 つのアプリの枠も使うため

**5. 申し込む時期と名義 (作り手に聞く)**

- 段 2 から、作り手は毎日の記録に使い始める。無料の道のままだと、7 日の署名が切れてから Mac で入れ直すまでアプリが開かず、その間の食事を記録できない。あとから写真を選んで記録する道は段 8 まで来ないので、その間の分はあとで埋められない ([`docs/tech/README.md`](../../../tech/README.md) の「記録を消さない」)。このため、段 2 の実機の前に有料の会員があるのを推す
- 選び方は 3 つ (`tech.asks` の 2 つ目)
  - a. 段 2 の実機の前に、個人の名義で申し込む (推す)。開発者アカウントを個人で始め、段 22 の前に法人へ移す決まり (作り手の判断、2026-12-13) のとおりになる
  - b. 段 2 の前に、法人の名義で会員を作る。法人には D-U-N-S 番号 (法人を確かめる番号) が要り、取るのに最大 5 営業日、Apple に届くまで最大 2 営業日かかる ([D-U-N-S の案内](https://developer.apple.com/support/D-U-N-S/))。ほかに、法人であること、法人の名義で契約できる人、法人のドメインのメールとウェブサイトが要る ([申し込みの条件](https://developer.apple.com/help/account/membership/program-enrollment))。移す先の法人はまだ決まっていない ([`open-questions.md`](../../../open-questions.md) の「事業」の 2)
  - c. 申し込まずに、段 2 からも 7 日ごとに Mac から入れ直す。同じ Wi‑Fi なら、Mac のエージェントが入れ直せる見込み。入れ直すまでの間は記録できない
- 個人の会員を法人の会員へ更新する道もある。Apple に頼み、法人の創業者か共同創業者であること、法人の D-U-N-S 番号が要る ([アカウントの情報の更新](https://developer.apple.com/help/account/membership/updating-your-account-information)、[申し込みの条件](https://developer.apple.com/help/account/membership/program-enrollment)、[Apple の技術者の回答](https://developer.apple.com/forums/thread/816961))。更新でチームと登録した ID が残るかは、文書に書かれていない。作り手の法人 (作り手が創業者) なら使える見込みで、知人の法人なら使えないので、法人の会員を新しく作る

**6. 申し込みを待つあいだに進められることと、申し込みのあとでないとできないこと**

| 待つあいだに進められる                                                                                    | 申し込みのあとでないとできない                 |
| --------------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| 段 0 のすべて (実装、CI、実装のスクショ、作り手の iPhone 16 Pro と Duo での実機)                          | 7 日ごとに入れ直さずに使い続ける               |
| シミュレータで済む段の実装と、裏で進める試し (下)                                                         | ipa に書き出し、Mac を通さずにリンクから入れる |
| 段 1 のログイン (戻り先をアプリの独自の URL にすれば、Associated Domains は要らない。段 1 の技術で決める) | 有料だけの機能を使う段の実機 (下の一覧)        |
| 段 2 からの毎日の記録 (7 日ごとに Mac から入れ直す。入れ直すまでの間は記録できない)                       | 4 台目からの端末に入れる                       |

申し込みが要る時期は、どの工程の前かで決まる。

- 段 0 の実機の前: 要らない
- 段 1 の実機の前: 次のどちらかを段 1 の技術で使うと決めたときだけ要る。ログインの戻り先に Associated Domains を使うとき。API を守るのに App Attest (アプリが本物かを Apple に確かめてもらう仕組み) を使うとき (無料の枠で使えるかは、段 1 の技術で機能の一覧を確かめる)
- 段 2 の実機の前 (作り手が毎日の記録に使い始める): 無料の道でも入れられる。有料の会員があると、7 日ごとの入れ直しと、その間の記録の抜けがなくなる (上の 5)
- 通知 (段 19) と購入 (段 23) の実機の前: 要る。法人へ移すのが段 19 より前なら、法人のチームの会員で足りる。法人の会員を作るには、上の D-U-N-S 番号の日数がかかる

TestFlight と App Store Connect は、法人へ移したあとに法人のチームで始める ([`schedule.md`](../../../schedule.md))。

### 落ちたときの報告

- 外の SDK は入れず、MetricKit を使う ([`data.md`](../../../data.md) は解析の SDK を入れないとしている)。iOS 27 の SDK では、`MXMetricManager` に代わる `MetricManager` があり、落ちた記録 (`DiagnosticReport`) を Codable で受け取れる。記録には版の番号 (`applicationBuildVersion`) が入る (SDK のヘッダで確かめた。[MetricKit](https://developer.apple.com/documentation/metrickit))
- 受け取りは、アプリの起動のいちばん初め (`App` の初期化) で始め、届いた記録は、受け取った流れの中ですぐにファイルに書く (優先度の低い別の仕事に回さない)。画面ができる前に落ちる版でも、次に開いたときの記録を取りこぼさないため
- ファイルの名前は、届いた時刻ではなく、記録の時間の始まり (`timeRange.start`。落ちた時刻) にする。記録は翌日に届くこともあり、並びを落ちた順にするため。数は 50 件までにし、古いものから消す。フォルダは iCloud のバックアップから外す (`isExcludedFromBackup`)。その端末の版の記録で、ほかの端末に戻しても役に立たないため
- 段 0 は送り先のサーバーがないので、記録は端末の中の JSON にし、開発用の版の画面で見るか、`xcrun devicectl device copy from` で Mac に取り出す。段 1 から自前のサーバーに送る (同意の扱いは段 1 で決める)。送れなかった、同じ記録が 2 度届いた、のような、落ちる以外の困りごとの扱いも段 1 の技術へ持ち越す
- 直接入れた版の記録は、Xcode の Organizer には集まらない (Organizer は TestFlight と App Store の版から集める。[Apple のドキュメント](https://developer.apple.com/documentation/xcode/diagnosing-issues-using-crash-reports-and-device-logs))。MetricKit が直接入れた版に届くかは文書に書かれていないので、段 0 で次の順に確かめる
  1. シミュレータで、Xcode の Debug の「Simulate MetricKit Payloads」で、受け取りとファイルへの書き込みが動くことを先に確かめる (新しい `MetricManager` に効くかも、ここで見る)
  2. 実機で、Release の版をホーム画面から開き、開発用の版のわざと落とす操作で落とす。Xcode のデバッガをつないだままだと、落ちてもデバッガが止めて記録にならないので、つながない
  3. もう一度ホーム画面から開き、記録が届くかを見る (届くまでに時間がかかることがあるので、翌日にも見る)
  4. 確かめた端末の「設定 → プライバシーとセキュリティ → 解析と改善」の「App デベロッパと共有」が入か切かを、結果と一緒に書く。この項目は、「iPhone と Watch 解析を共有」が切のときは出ない
  - 結果 (2026-12-18): iPhone 16 Pro の版 470 で、わざと落として開き直すと、記録が届き、開発用の画面の「落ちたときの記録」に出た。「iPhone と Watch 解析を共有」は切で、「App デベロッパと共有」の項目はなかった。直接入れた版にも、解析の共有が切のままでも、MetricKit の記録は届く
- 届かなければ、Mac につないだときに、Device Hub の端末の Reports の Crashes を、その版の dSYM で読む

### CI

- GitHub Actions で、push と pull request のたびに流す
  - TypeScript (`ci.yml`): `task check`、`task typecheck`、`task test` (共有の事例、iOS の Node の道具、段のカルテの道具を含む)
  - iOS (`ios.yml`、`runs-on: xcode-27`、macOS 27 の Apple シリコン): 書き出し直して差分がないか (記号は入力のハッシュ)、Swift のコードの直書きの検査、`swift format lint`、`swift test` (決まりの処理のパッケージ)、UI テストまでのビルド (`task build:ios:tests`。両方のスキームの Debug)、Release の 2 つの構成のビルド、UI テスト。UI テストはビルドし直さず (`test-without-building`)、開発用の版ですべてを、毎日使う版で居場所の復元 (`PlaceTests`) を、iPhone と Duo で 1 台ずつ流す。Debug は UI テストのビルドで組まれるので、構成 × 行き先の 4 つを組み直さない
- ワークフローは、読むだけの権限 (`permissions: contents: read`) で流す。外のアクションは、タグでなくコミットの SHA で留め、版をコメントに書く。タグは後から別のコミットに付け替えられるため。UI テストが落ちたときの結果 (スクショとログ) は、成果物に 14 日だけ残す
- Xcode の版は、リポジトリの `.xcode-version` の 1 か所で決め、CI は `xcode-select` でその版を明示して選ぶ。ランナーの既定は 27.1 で、入っているのは 27.0〜27.2、手元は 27.3 ([ランナーの告知](https://blog.github.com/changelog/2026-10-16-xcode-27-runner-image-generally-available/)、[入っている版](https://raw.githubusercontent.com/actions/runner-images/main/images/macos/xcode-27-arm64-Readme.md))。いまは 27.2 にし、ランナーに 27.3 が入ったら合わせる
- iOS のジョブは、`paths:` で `apps/ios/**`、`packages/**`、`.xcode-version`、`.github/workflows/ios.yml`、`Taskfile.yml`、`mise.toml`、`package.json`、`pnpm-lock.yaml`、`pnpm-workspace.yaml` が変わったときだけ流し、Markdown (`**/*.md`) だけの変更では流さない
- `concurrency` で、pull request の古い実行を止める。main への push は、コミットごとに別の組にして止めない。main のどのコミットにも結果を残すため
- 手元と CI の分け方: コミットの前のフック (lefthook) では、Biome、`swift format lint`、直書きの検査 (stage した Swift のファイルだけ)、書き出しのずれの確かめ (書き出しの元か道具、書き出したファイルを stage したとき) を流し、書き直しはしない。CI はすべてを流す。`swift format` は Xcode に入っていて (Xcode 27.3 で 6.4.4)、依存を足さない ([`open-questions.md`](../../../open-questions.md) の「整形と lint」)
- UI テストは、CI では `.xcode-version` の Xcode (いまは 27.2) で、iPhone と Duo のシミュレータで流す。Duo の開け閉め (`XCUIDevice.hinge`) は Xcode 27.3 の XCUIAutomation から入ったので、ヒンジを使うコードは `#if canImport(XCUIAutomation, _version: 25517)` (27.3 のモジュールの版) の中だけで組む。版が足りないと、ヒンジのテストは「needs Xcode 27.3 or later」で飛ばし、ほかの UI テスト (読み上げ、居場所の復元、iPhone の向き) は Duo でも流す
  - この形にしたのは、要るモジュールの版を「以上」で見られるため。ランナーが 27.3 になれば、手を入れずにヒンジのテストも流れる。`#if compiler(>=)` では分けられない (27.2 と 27.3 の Swift はどちらも 6.4.4)。Xcode の版 (`XCODE_VERSION_ACTUAL`) はビルドの設定で、Swift の条件には使えない
  - Duo かどうかは、シミュレータの機種 (`SIMULATOR_MODEL_IDENTIFIER` が `iPhone19,4`) で見る
  - 手元の Xcode (27.3) では、CI の Xcode でのコンパイルの誤りに気づけない。`task build:ios:tests` で、`.xcode-version` の Xcode (`/Applications/Xcode_<版>.app`) で UI テストまで組む。その Xcode が手元になければ、いまの Xcode で組み、その旨を出す。ヒンジのない側が組めることは、条件の版を上げて組み、Duo でヒンジのテストが飛ばされることで確かめた
  - 手元の `task test:ios:ui` も、居場所の復元 (`PlaceTests`) を毎日使う版 (スキーム `HONOME`) でも流す
- ランナーのシミュレータのための手当て。どれも、ランナーで落ちた UI テストの記録 (結果の束のシミュレータの診断) から決めた
  - ランナーのイメージには、tvOS と watchOS のシミュレータが、ディスクイメージと cryptex の 2 通りで入っている。システム (`simdiskimaged`) は 10 分ごとに見直して、選ばなかったほうを外し、そのたびに、どのシミュレータのアプリも起こすプロセス (`SimLaunchHost`) が、外されたイメージから読んでいたファイルを失って落ちた。テストの途中で落ちると「Test crashed with signal term」、起動の途中なら「does not have a process ID」になる。UI テストは iOS だけを使うので、ジョブの初めに iOS のほかのシミュレータを消す
  - 落ちた UI テストは、もう 1 度だけ流す (`-retry-tests-on-failure -test-iterations 2`)。ランナーのシミュレータは、テストと関わりなく起動に失敗することがある。結果の束に、両方の回が残る
  - UI テストの前に、iPhone と Duo のシミュレータを起動し、起動しきるまで待つ (`simctl bootstatus -b`)。UI テストに起動を任せると、起動したてのシミュレータでは、テストの道具が読み上げの仕組みの読み込み (`loading Accessibility`、70 秒) を待ちきれず、テストを 1 つも流す前に落ちた (「crashed while preparing to run tests」)。シミュレータは、行き先の名前と OS の版で選ぶ。Duo は、ほかの iPhone と別の名前のランタイム (`iOS-27-2-iPhone19-4`) を使うため
  - 読み上げ (`XCUIDevice.voiceOverService`) は、VoiceOver を初めて入れたシミュレータでは声がなく、何も話さない。シミュレータは、VoiceOver を初めて入れたときに話すための模型 (アセット `com.apple.MobileAsset.TTSAXResourceModelAssets`) を落とし、それが入ってから話す。CI のシミュレータは毎回新しいので、読み上げのテストは、最初の声を 5 分まで待つ (ランナーで 2 分ほど、手元の新しいシミュレータで 1 分ほどで入った)。5 分待っても話さないときは、声のない環境 (模型を落とせない) として飛ばす。模型の入ったシミュレータでは、すぐに話すので飛ばない
- CI では署名せず、作り手の iPhone に入れるビルドは作り手の Mac で作る。Personal Team は Xcode にログインした Mac でしか署名できないため
- Xcode Cloud は使わない。月 25 時間までの枠があるが ([Apple](https://developer.apple.com/xcode-cloud/get-started/))、申し込みが要り、公開のリポジトリなら GitHub Actions で足りる

### 裏で進める試し

作り手に見せない下ごしらえとして、段 0 の実装と並べて進める。外れると組み直しになるもの (いちばん難しい流れ、種類の判定、地図と店) を先にする。実機で触る試しは、上の「試しのアプリ」に入れる。作り手の手が要るものは、要る時期にカルテのお願いとして出す。

| 順  | 試し                                                                                                                                             | 測り方                                                                                                                                                                                                                                                          | 答えを出すカルテ                      | 作り手の手                                                                       |
| --- | ------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------- | -------------------------------------------------------------------------------- |
| 1   | いちばん難しい流れ (帯 → カメラへのズーム → シャッター → 戻る、アルバムの表紙 → アルバム) ([ADR-0004](../../../adr/0004-native-per-platform.md)) | SwiftUI の試作を iPhone 16 Pro と Duo で動かし、ズームの行き帰りが崩れないか、引っかかり (hitch) を Instruments で測る ([Apple の hitch の考え方](https://developer.apple.com/documentation/xcode/understanding-hitches-in-your-app))。UIKit が要る所を書き出す | 段 2 の技術 (段 2 のモックの OK まで) | 実機で試作を触る (段 2 の範囲の頃)                                               |
| 2   | 種類の判定の当たりと速さ                                                                                                                         | 作り手の過去の食の写真に正解の種類を付け、端末の Foundation Models と外の AI で、1 位と 3 位までの当たり、1 枚の時間、費用を測る                                                                                                                                | 段 9 の技術                           | 写真を選んで渡す (始めるときに頼む)                                              |
| 3   | 地図と店のデータ、よく行く所の店の厚さ ([ADR-0006](../../../adr/0006-paper-map-and-open-shop-data.md))                                           | よく行く所の店を、Overture と OpenStreetMap の表で引き、作り手の知っている店のうち何割が見つかるかを数える                                                                                                                                                      | 段 10 の技術                          | 登録と問い合わせ ([`open-questions.md`](../../../open-questions.md))、店の確かめ |
| 4   | モックと本番のずれを見つける仕組み                                                                                                               | 段 0 の書き出しと実装のスクショに、UI テストで読み上げのラベルを読み出し、モックの言葉と比べる仕組みを足す                                                                                                                                                      | 段 2 の実装                           | なし                                                                             |
| 5   | 写真の多い一覧と、スクロールでタブバーが縮むこと                                                                                                 | 見本の写真 1 万枚で日々の一覧を組み、実機で引っかかりとメモリを測る。`tabBarMinimizeBehavior(.onScrollDown)` で縮めたとき、帯の小さな形の中身を確かめる。Duo の外の画面でナビの段が隠れることとの重なりも見る                                                   | 段 4 の技術                           | 実機で試作を触る                                                                 |
| 6   | 写真の選択で、許可なしに位置と日時を読めるか                                                                                                     | 位置と日時の入った写真を、OS の写真の選択 (PHPicker) から許可を聞かずに選び、読めるかを見る。シミュレータで始め、実機で確かめる                                                                                                                                 | 段 8 の技術                           | 実機でカメラロールから選ぶ                                                       |
| 7   | アルバムの試作                                                                                                                                   | Duo の見開きでめくる試作を作り、めくりの動きと速さを見る                                                                                                                                                                                                        | 段 17 の技術                          | 実機で触る                                                                       |

## 失敗と境目

| 起きること                                                      | 気づき方                                                                                     | 画面 (パターン)                         | 戻し方                                                                            |
| --------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | --------------------------------------- | --------------------------------------------------------------------------------- |
| 7 日で署名が切れ、アプリが開かなくなる (申し込みの前)           | アプリを開くとすぐ閉じる                                                                     | すべて                                  | Mac から入れ直す。中のデータは残る。段 2 からは、入れ直すまでの食事を記録できない |
| 入れ直したら、アプリが 2 つ並ぶ                                 | ホーム画面にアイコンが 2 つ出る                                                              | -                                       | 開発用の版 (印あり) なら正しい。そうでなければ Bundle ID かチームが違う           |
| 版に、コミットしていない変更が混ざる                            | Info.plist のコミットの SHA と、main の履歴が合わない                                        | -                                       | 道具は worktree からしか作らないので、起きない作りにする                          |
| 書き出したファイルを手で直した、書き出し忘れた、足し忘れた      | コミットの前のフックと CI の書き出しの確かめ (`task gen:ios:check`) が、index との差で落ちる | -                                       | 元 (`packages/`) を直して書き出し直す                                             |
| 記号の元を直したのに、記号を書き出し直していない                | CI の入力のハッシュが合わず落ちる                                                            | -                                       | 手元の Mac で記号を書き出し直す                                                   |
| 書体のパッケージの更新で、書体のファイルが替わる                | 書き出しと確かめで、宣言の SHA-256 と合わず落ちる                                            | -                                       | 新しいファイルを見てから、`bundledFonts` の SHA-256 と PostScript の名前を直す    |
| OS の更新で、タブバーや帯の寸法、置き場、ガラスの見た目が変わる | 実装のスクショをモックと並べると違う                                                         | `library-default` ほか                  | OS の部品に任せる方針なので、モックの値を OS に合わせる                           |
| Duo を開け閉めしたら、選んだタブや位置が替わる                  | 実機の確かめ                                                                                 | `library-duo-outer`、`library-duo-open` | 画面ごとのモデルの持ち方を見直す (シミュレータでは保たれた)                       |
| Duo の外の画面で、スクロールするとロゴが隠れる                  | シミュレータで起きた                                                                         | `library-duo-outer`                     | OS の動き。作り手の Duo で見てもらう (ずれは下)                                   |
| 「さらに大きな文字」で長押ししても、タブの名前が出ない          | シミュレータの AX5 で起きた (`iconOnly` のとき)                                              | -                                       | その大きさのときだけ、記号の下に名前を出す                                        |
| MetricKit の記録が、直接入れた版に届かない                      | 段 0 の実機で、わざと落として次に開いても記録がない                                          | -                                       | Mac につないだときに、Device Hub の Reports の Crashes を dSYM で読む             |
| 版の履歴の JSON が読めない (壊れた、形が変わった)               | 開発用の画面に、読めなかったことと理由が出る                                                 | -                                       | 読めないファイルを時刻の名前で脇へ移し、新しい履歴を始める (中はあとで見られる)   |
| CI の Xcode が手元より古い                                      | CI のビルドだけ落ちる                                                                        | -                                       | `.xcode-version` の版で通る書き方にする。ランナーに新しい版が入ったら合わせる     |

作り手の iOS 27.2.1 の Duo では、外の画面でアプリを起動してから本の形に開くと、ロゴの段が白くなり、タブバーが右端で切れ、中身の少ないページも上へ動いたままになる。iOS 27.2 のシミュレータでも、窓は内の画面に広がったが、OS のタブの部品に外の画面の右の帯の位置が残り、ページの下の安全域が画面いっぱいになった。iOS 27.2 系では、外の画面から本の形に開いたときだけ、窓の形が変わったあとにタブの部品の配置をやり直す。iOS 27.3 のシミュレータでは OS が配置を更新する。

## テスト

- **共有の事例**: 決まりの処理の事例を、`packages/*/cases/<関数の名前>.json` に置く (`packages/domain/cases/` と `packages/design/cases/`)。形は `{ "function": "minuteOfDay", "cases": [{ "name": "…", "input": …, "expected": … }] }`。Kotlin の予約語に当たる `in` は使わない
  - 時刻は、時差の付いた ISO 8601 (`2026-12-16T05:00:00+09:00`) と、IANA の地域の名前 (`Asia/Tokyo`) の組で書く
  - 事例に持つのは、数、ID、決まりの答えだけにし、画面に出す文は持たない。文を変えるたびに 3 つの言語のテストを直さなくて済むようにするため
  - 各言語のテストは、`cases` のフォルダのファイルをすべて読み、読み方 (関数) の決まっていない事例のファイルがあれば落とす。片方の言語だけに事例を足して、もう片方で流れていないことを防ぐため
  - TypeScript は `node:test` で、パッケージごとに自分の `cases` を流す (`packages/domain/src/cases.test.ts`、`packages/design/src/cases.test.ts`)。パッケージは、ほかのパッケージを読まないため
  - Swift は Swift Testing の引数つきのテスト (`@Test(arguments:)`) で、`HONOMESharedCaseTests` が `HONOMEDomain` と `HONOMEDesign` を読み、`packages/*/cases` をすべて流す。テストのファイルの場所 (`#filePath`) から上へ `pnpm-workspace.yaml` のあるフォルダまでたどる関数を 1 つ持ち、そこから読む
  - 余白を文字の大きさで広げる決まり (`scaledSpace`。余白、本文の大きさ、標準の本文の大きさを渡し、整数の pt に丸めた余白を返す) を事例にした。仕様のモックの `useSpace` と iOS の `Tokens.Space.scaled` が同じ事例を通る。どちらの言語でも同じ割り算になるよう、比ではなく 2 つの大きさで渡す
  - 段 0 では、この土台と `minuteOfDay`、`scaledSpace` を置く。試しに、`minuteOfDay` の事例 4 つ (5:00 は 0、0:00 は前の日の 1140 分 など) を 1 つの JSON に書き、`node --test` と `swift test` の両方で通ることを確かめた (形は前の `{ in, out }` で試した。新しい形に直す)。日付を扱う `dayOf` は、撮った所の時刻で日を決める形に直す段 2 で足す
- **実装のスクショ**: 上の「パターンを id で開く方法」の道具で、`stage.json` のすべての id を `shots/impl/` に撮る。モックと並べて、ちがいを `impl.notes` に書く
- **読み上げ**: タブの名前 (記号だけのときも「日々」などが読まれるか)、＋ のラベルとヒント、ロゴの「ほのめ」、日々の見出しを、UI テストで読み上げの要素から読み出して確かめる (シミュレータでは読み上げの声は確かめていない)。日々の見出しは、言葉が読まれるだけでなく、読み上げ (`XCUIDevice.voiceOverService`) が見出しとして読む (「日々、見出し」の 1 行で、同じ名前のタブの読み方と分ける) ことまで見る。見出しの印 (`isHeader`) を外すとテストが落ちることを確かめた
- **UI テストの決まり**: どのテストも、日々のタブから始める (`HONOMEUITests/Launching.swift`)。前のテストが残したタブに頼らないため。居場所の復元のテストは、いまと違うタブを選んでから裏へ回す
  - 裏へ回すのは、ホームボタンではなく、設定のアプリを前に出して行う。Duo では、ホームボタンが内の画面に効き、外の画面のアプリは前に残ったまま `scenePhase` が裏にならず、`@SceneStorage` が書かれなかった。Duo で居場所が戻らなかったのはこのためで、アプリの不具合ではなかった
  - UI テストはシミュレータで流す。実機で流すと、UI テストのランナーが、無料の Personal Team の 1 台に 3 つまでのアプリの枠を 1 つ使うため
- **プレビュー**: 段 0 の画面 (タブの最初のページ、タブ、帯、紙面、起動の画面、開発用の画面) に `#Preview` を置く
- **実装の工程の確かめの一覧に足すもの**: ロゴの左の端 (Duo の開いた縦と本の形)、向き (iPhone で回らない、Duo の内の画面で本の形になる)、帯の文字の頭打ち (AX5)、上書きのあとの版の履歴

## シミュレータで確かめたこと

試しのアプリ (SwiftUI と Apple の標準の枠組みだけ) を、Xcode 27.3 と iOS 27.3 のシミュレータ (iPhone 17 Pro、iPhone SE (第 3 世代)、iPhone Duo) で動かした。レビューを受けて、試しのアプリが既定で塗りの形 (`symbolVariants(.fill)`) とタブバーを縮めない指定 (`.never`) を付けていた所を外し、撮り直した。

- タブバーと帯の寸法は、上の表のとおり。記号だけにしても名前を添えても、タブバーの高さは 62pt のまま変わらない。帯の高さは 48pt で、文字の大きさでも変わらない。高さを変える公開の手段は、SDK のヘッダにない
- タブの名前は、`Label` を `iconOnly` にすると記号だけになる。Duo の右の帯では、どちらでも記号だけ
- SF Symbols は、修飾子なし、`TabView` に `.none`、`Label` に `.none` のどれでもタブバーで塗りの形に替わる (`magnifyingglass` は塗りの形がなく、線のまま)。カスタムシンボルは線のまま並び、Light で細くなる
- 修飾子を付けない既定では、iPhone 17 Pro で長い一覧を下へスクロールしても、タブバーは縮まない
- 長押しの拡大は、「さらに大きな文字」(AX5) のときだけ出る。`iconOnly` だと記号だけで、名前は出ない。`.accessibilityShowsLargeContentViewer` を付けても変わらない。その大きさのときだけ `Label` に戻すと、タブバーは 62pt のまま名前が出て、拡大にも名前が出る
- ロゴは、ナビの段の左の項目にしてガラスの下地を外すと、Duo の 3 つの形のどれでも左上に残る。`fixedSize()` がないと、iPhone で「H…」に切れる。左の端を測ってずらすと、iPhone 17 Pro と Duo の外の画面で 20pt にそろう。OS の大きな題を使うと、Duo の外の画面でロゴが右へ押し出される
- Duo の外の画面では、下へスクロールすると OS がナビの段ごとロゴを隠し、上へスクロールすると戻す。`tabBarMinimizeBehavior(.never)` と `toolbarVisibility(.visible, for: .navigationBar)` では止まらない。iPhone では隠れない
- ナビの段の題を、スクロールで `.toolbar(removing: .title)` の付け外しで出し入れすると、一覧が頭へ戻る。真ん中の項目に小さな題を置いて透明にする形なら、iPhone 17 Pro と Duo の外の画面で動き、ロゴも押し出されない
- 右のボタンは、Duo の外の画面と本の形で右の帯へ移る
- Duo の時刻と電池の場所は、上の「時刻と電池」のとおり
- Duo を開いた縦でスクロールしてから閉じると、外の画面でも同じタブ、同じスクロールの位置のまま出る
- 暗い紙面と「文字を大きく」(1.35 倍) で、タブバーと帯が崩れない。上限なしの AX5 では帯の文が「…」で切れる
- 手で書いたプロジェクト (フォルダ同期と xcconfig)、色のアセットの名前の生成、String Catalog の記号の生成が、Swift 6 の並行処理の検査 `complete` で組める
- 共有の事例の JSON を、`node --test` と `swift test` の両方で流せる
- Xcode 27.3 に、`swift format` (6.4.4)、`xcrun crashlog`、`atos`、`xcrun devicectl` が入っている

確かめられなかったこと (実機か、実装の工程で確かめる):

- 読み上げで実際に読まれる言葉。記号だけのタブで、名前が読まれるか (UI テストで確かめる)
- ホーム画面のアイコンの下の名前が「ほのめ」と読まれるか (`CFBundleSpokenName`)
- MetricKit の記録が、直接入れた版に届くか。新しい `MetricManager` に「Simulate MetricKit Payloads」が効くか
- Personal Team で、ケーブルなしで入れられるか
- 作り手の Duo での時刻と電池の場所、スクロールでロゴが隠れる見え方。日なたと暗い店での見え方
- 色付きとクリアのアイコン
- 向きの切り替え (縦だけと、Duo の内の画面の本の形)
- 帯の文字の頭打ち (1.25 倍) を入れた形

## 作り手に決めてほしいこと

戻せないもの (データの型、ID、名義)、お金がかかるもの (外部のサービス、月の費用)、外との約束 (規約、契約)、仕様が変わるもの。カルテの `tech.asks` にも書く。

- タブバーと帯を OS の部品で作り、高さを OS の決まり (タブバー 62pt、帯 48pt) に合わせてよいか。推すのは a (OS の部品で記号だけ)。タブバーを帯と同じ高さにそろえる決まり (作り手の指摘、2026-12-12) から外れるため。選び方は 3 つ
  - a. OS の部品で記号だけ。＋ は 36pt、左右の余白は 21pt になる。OS の更新で見た目が変わることがある
  - b. 自前で組み、54pt にそろえる。Duo の右の帯に自前の部品を置けるかはまだ確かめていない。段 4 の「帯が縮んでタブバーに入る」動きも自前で作る
  - c. OS の部品で、記号の下に名前を添える (高さは同じ 62pt)。名前をなくしたのは、その分タブバーを低くするためだったが (作り手の指摘、2026-12-12)、OS の部品では名前をなくしても低くならない
- Apple の開発者の会員に、いつ、誰の名義で申し込むか (年 99 米ドル)。推すのは a (段 2 の実機の前に個人で)。お金と名義のため。中身は上の「作り手の iPhone に入れる道」の 5

Bundle ID の扱い (個人の側は仮の ID、本番の ID は法人のチームで初めて登録する) は、エンジニアが決めた (上の 4)。

## 前の決めごととのずれ

段 0 やこれまでの段で決めた技術と食い違う所と、どちらに寄せるか。どれもこの文書の外は直しておらず、PM に直してもらう。

- [`ux/navigation.md`](../../../ux/navigation.md) の「タブ」の、ラベルをなくしてタブバーを低くし、帯と同じ高さにそろえる決まり (作り手の指摘、2026-12-12) と、モックの `apps/spec/src/shell/barLayout.ts` (タブバー 54pt、帯 54pt、間 12pt、左右 16pt): OS の部品では、記号だけでもタブバー 62pt、帯 48pt、間 8pt、左右 21pt になり、低くする前提が成り立たない。作り手の判断を待つ (`tech.asks` の 1 つ目)。a なら、モックと文書を OS の値に合わせる (＋ も帯の高さ − 12 で 36pt)
- モックの Duo の値と OS の値: 右の帯に移ったときの帯の高さ (`sideStripHeight`) はモック 47pt と OS 48pt、右の縦のタブバーの幅 (`sideTabBarWidth`) はモック 50pt と OS 48pt、下の端からの距離 (`sideBarsBottom`) はモック 25pt と OS 24pt。OS の値に合わせる
- [`design/tokens.md`](../../../design/tokens.md) の「アイコン (記号)」と [`spec.md`](spec.md) の「ほかの 3 つ (時計、2 人、虫めがね) は SF Symbols の Light を使う」: タブバーでは OS が SF Symbols を塗りに替える (虫めがねは塗りの形がないので線のまま) ので、タブの 4 つともカスタムシンボルにする。作り手が見たモックの形 (線のまま) に寄せる。タブバーの外のボタンの記号は、SF Symbols の Light のまま
- 範囲 (`stage.json` の `scope`) の「作り手の iPhone に ipa を入れる道を作る」と、[`schedule.md`](../../../schedule.md) の「ある程度できるまでは TestFlight を使わず、ipa を直接入れる」(作り手の判断、2026-12-13): 申し込みの前は ipa に書き出せないので、Mac から直接入れる。作り手の iPhone に TestFlight を通さずに入れる点は同じ。申し込んだあとは ipa の道に戻せる
- [`docs/tech/README.md`](../../../tech/README.md) の「CI と配信」の「個人の Apple Developer Program で、端末を登録し、開発用か Ad Hoc の署名で書き出す」と、[`schedule.md`](../../../schedule.md) の段 0 の「iPhone を開発者アカウントに登録する」: 申し込みの前は、無料の Personal Team で、ipa に書き出さずに直接入れる。端末の登録は、上の「版を作って入れる道具」の手順で行う。申し込みのあとの道は、上の「作り手の iPhone に入れる道」
- [`docs/tech/README.md`](../../../tech/README.md) の「個人のチームに登録した Bundle ID を、のちに法人のチームで使えるかを、段 0 で ipa に署名する前に確かめる」: 有料の個人のチームの ID は法人へ移せず、Personal Team の ID も使っているあいだはほかのチームから使えない。README の「使えないなら、個人のチームでは開発用の別の Bundle ID を使う」のとおりにし、本番の ID は法人のチームで初めて登録する (上の 4)
- [`docs/tech/README.md`](../../../tech/README.md) の「言葉と国」の、言葉の元を「iOS の String Catalog」とする所: 元は `packages/copy` にし、String Catalog はそこから書き出すだけにする。仕様のモックと本番が同じ元を読むため
- 言葉の元が仕様のモックの中 (`apps/spec/src/copy.ts`) にある: 本番も読むので、`packages/copy` へ移す。段 0 の実装の工程で、仕様のモックの読み込み先と一緒に移す
- [`design/patterns.md`](../../../design/patterns.md) の「ボタンだけを、ガラスのまま浮かせて固定し、スクロールしても流れない」と、ロゴの行を残してぼかしの帯を出す決まり: Duo の外の画面では、OS が下へのスクロールでナビの段ごとロゴを隠す (右の帯のボタンは残る)。試した公開の手段では止まらなかった。OS に任せるのを推す。ロゴを自前でページの上に留める作りにすれば残せるが、OS のスクロールの縁の形と重なる。段 0 のページは空でスクロールしないので、中身が入って流れる段 4 で、作り手の Duo で見てもらってから決める
- [`ux/navigation.md`](../../../ux/navigation.md) の「文字を大きくしているときは、タブを長押しすると、名前と記号を大きく出す」: 記号だけ (`iconOnly`) だと、OS の長押しの拡大に記号だけが出て、名前が出ない。また、拡大が出るのは「さらに大きな文字」(AX1〜AX5) のときだけで、それより小さい大きさでは出ない。タブバーを記号だけにする決まり (作り手の指摘、2026-12-12) は変えず、「さらに大きな文字」のときだけ記号の下に名前を出すのを推す。見た目が変わるのは、その大きさを選んだ人だけになる。作り手に確かめてから、文書を直してもらう
- [`design/layouts.md`](../../../design/layouts.md) の「右の縦の帯」とモックの時刻と電池 (上から 88pt): シミュレータでは、外の画面はほぼ合い (時刻は約 85〜100pt)、本の形は帯の上の端 (約 30〜45pt) に出た。作り手の Duo で確かめてから、モックの本の形を合わせる
- プロトタイプの `app.honome.ios` と仕様のモックの `app.honome.spec`: 本番の ID に見えるので、実装の工程で `dev.honome.prototype` と `dev.honome.spec` に替える
- [`open-questions.md`](../../../open-questions.md) の「技術」の、対応する OS の下限 (iOS 27.0 にした)、整形と lint (`swift format` にした)、モックと本番のずれを見つける仕組み (書き出しと CI と実装のスクショまで決めた。読み上げのラベルを比べる所は試しの 4)、スクロールでタブバーが縮むか (試しの 5): 決めた所を一覧から外す
- `.gitignore` の `ios/` と `android/`: `apps/ios` にも当たる。実装の工程で Expo のアプリの下に絞り、同じ変更で `biome.json` から `apps/ios` の Xcode のファイルを外す (README にある決まりのとおり)
