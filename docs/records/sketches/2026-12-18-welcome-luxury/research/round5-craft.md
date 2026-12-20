# 5 回目の調べ: 全画面のメディアの上に文字とボタンを置く作法と、案に使える素材

ようこそ (はじめて開いたときのログインの画面) を、写真や動画が画面いっぱいに広がる、メディアが主役の画面に作り直す (作り手「画像とか動画のメディアがバーンって感じの画面が好み」)。観点の違うデザイナーが自分だけで動く HTML の案を起こす前の土台として、作法 (1) と素材 (2) を調べた (2026-12-19)。公式の文書と記事は開いて確かめた。確かめられなかったことは「未確認」、出典から考えたことは「(推論)」と書く。

## 学び

1. 守るのは、文字とボタンのある所だけにする。境目の見えない、停止点の多いイージングのスクリムを下に敷き、画面の全体は暗くしない。全体を暗くすると写真が引っ込み、主役が消える。コントラストは、文字の後ろがいちばん明るくなるコマで測る (1-1)
2. 素材集っぽさは、選び方と束ね方で消す。顔を出さず、手元と寄りの画、湯気・注ぐ・割る・すくうを選ぶ。何本も使うなら、地の明るさ (暗い地か明るい地か) と光の向きをそろえ、同じ色の処理と粒子で束ねる (1-7、2-2)
3. 動画は飾りとして扱い、いつでも静止画に落ちる組みにする。最初のコマを先に出しておき、再生できたら重ねる。動きを減らす設定、ビデオの自動再生がオフ、低電力モード、発熱のときは止めたままにする。5 秒を超えて動き続けるなら、止める手段が要る (WCAG 2.2.2)。5 秒以内に止まる組みなら要らない (1-5)
4. 2 つのログインのボタンは、ブランドの決まりでガラスや半透明にできない。暗い写真の上では、Apple は白、Google はライト (白) かダーク (墨) にし、同じ大きさと形で並べる。ボタンの後ろの写真は、ボタンの周りの縁の分だけ守ればよい (1-2、1-3)
5. 起動の画面は、ようこそと日々の両方の前に出るので、写真や動画は載せられない。今の起動の画面 (紙面の色と、真ん中の横組みのロゴ) から、色、最初のコマ、動画の順に溶かしてつなぐ (1-6)
6. 写真の上の明朝は、ヒラギノ明朝の W3 か W6 だけ (OS に入っている)。細い明朝は写真に負けるので、大きく使い、スクリムの上に置く。影は使うなら、文字に近く、ぼかしの小さい控えめなものにする (1-4)
7. 縦の全画面の動画の実例の目安は、3〜10 秒、縦 9:16、カットなし、音の線なし、数 MB (Spotify の Canvas、大学の Web の指針)。素材は、Pexels の縦の食の動画がいちばん質がそろう。直接の URL で埋め込める 32 本を確かめた (2-1)

## 1. 作法

### 1-1. 文字を読めるようにする手段

| 手段 | 上質に見える使い方 | 安っぽく見える使い方 | 出典 |
| --- | --- | --- | --- |
| 下だけのスクリム (グラデーション) | 文字のある所だけを守る。長く取り、暗い端から 0 へなめらかに薄れる。濃さは暗いスクリムで 20〜40% ほどから測って決める | 直線の 2 点のグラデーションで、帯の端が線に見える。画像全体を覆う | Material (M1) の Imagery、NN/g |
| イージングをかけたスクリム | ease-in-out の曲線を停止点 13 ほどで近づけると、境目が消える。5 点では帯が出る | — | CSS-Tricks「Easing Linear Gradients」 |
| 全体を暗くする | 測って決める (NN/g の例では 30% では足りず、50% で基準を満たした) | 写真が引っ込み、主役が弱る。メディアが主役の画面と食い合う | NN/g、Smashing Magazine |
| ぼかし | 文字の背景がそろう。読みやすさの実験では、ぼかしと半透明のスクリムを組み合わせると最良 | 見た目とブランドの印象が変わる。全面のぼかしは写真を殺す | NN/g、Sawyer ら (Ergonomics, 2020) |
| Liquid Glass (iOS のガラス) | 操作の層に限り、数を控える。写真や動画の上の部品は clear にし、下が明るければ 35% の暗い層を足す | コンテンツの層に使う。ログインのボタンに使う (ブランドの決まりに触れる。1-2、1-3) | HIG Materials |
| 写真の選び方 | 文字を、写真のいちばん静かな所 (暗く、強い縁の少ない所) に置く。素材を、下が暗く静かなものから選ぶ | 込み入った所の上に文字を置き、スクリムで無理に押さえる | Smashing、CSS-Tricks「Design Considerations: Text on Images」 |
| 文字の影 | 補助として少しだけ。写真を暗くする量を減らせる。文字ごとの手段では影が最良 | 「強い影は安っぽい」と書いた確かな出典は見つからない (未確認)。明朝に離れた影を付けると線がにじむ | CSS-Tricks、Ergonomics、富士フイルム |

**WCAG のコントラストを動く背景で満たす**

- 1.4.3 (AA): ふつうの文字は 4.5:1、大きい文字 (18pt 以上、太字なら 14pt 以上。CSS の 24px と 18.66px) は 3:1。ロゴの文字は対象外
- F83 (失敗の例): 画像の上の白い文字は、まず画像のいちばん明るい所と比べる。満たさなければ、文字ごとにすぐ後ろの背景と比べる。G18 は、文字のすぐ隣の画素で測り、文字の後ろだけを暗くしてよいとする
- 1.4.11 (文字でない部品): 文字でボタンと分かるなら、ボタンの縁の 3:1 は要らない。ただし写真の上に置いたボタンの塗りと背景の差は、いちばん差の小さい所で測る
- 動画の上での測り方を書いた W3C の記述は見つからない (未確認)。F83 と NN/g の「最悪の写真と最悪の置き場所」を当てると、文字の後ろがいちばん明るくなるコマで測ることになる (推論)。何本もの動画を切り替えるなら、いちばん明るい 1 本のいちばん明るいコマで測る
- 「コントラストを上げる」(Increase Contrast) と「透明度を下げる」(Reduce Transparency) がオンのときは、スクリムを濃くするか不透明にする (HIG Accessibility、SwiftUI の `accessibilityReduceTransparency`)

### 1-2. Apple の Human Interface Guidelines

**Sign in with Apple のボタン**

- 色は 3 つ。white は「十分なコントラストのある暗い背景」に。white with outline は白や明るい背景に (暗い背景や彩度の高い背景では避ける)。black は明るい背景に (暗い背景では使わない)。写真や動画の上に置くときの決まりは書かれておらず、「背景に合う色を選ぶ」だけ。暗く落とした写真や動画の上では white になる
- 大きさは最小で幅 140pt、高さ 30pt。周りの余白は、ボタンの高さの 1/10 以上。角は既定で丸く、四角やカプセル形にもでき、アプリのほかのボタンに合わせる
- 文言は「Sign in / Sign up / Continue with Apple」の 3 つで、システムが訳す。1 つを選び、どこでも同じものを使う。日本語は「Appleでサインイン」「Appleでサインアップ」「Appleで続ける」(Apple の Web のボタンの配信と macOS の文字列で確かめた。iOS の実機の表示は未確認)
- 自作のボタンでは、ロゴと文言の色、ボタンの全体の色を黒か白にする。控えめな質感やグラデーション、縁の線、影は足してよい。書体と太さは変えてよい。ロゴだけのボタンは 1:1 の円か四角
- 置き方: 目立つ所に置き、ほかのサインインのボタンより小さくしない。スクロールしないと見えない所に置かない
- ガラスのボタンにすると「全体の色は黒か白」に反しかねない (推論)
- 審査ガイドライン 4.8: Google のログインを使うなら、同等のログインも出す。HONOME は、ようこそに段 1 から Apple のボタンを置くと決めている ([`../../../../ux/onboarding.md`](../../../../ux/onboarding.md))

**オンボーディングと起動 (Onboarding、Launching)**

- オンボーディングは速く、楽しく、任意に。起動のあとのもので、起動の一部ではない。スプラッシュは要るときだけ、一目で受け取れる長さにする
- 大きなダウンロードで待たせない。要るメディアはアプリに入れておく
- 起動の画面は、最初の画面とほとんど同じにする。文字は入れない (訳されないため)。宣伝もしない。ロゴは、最初の画面にいつもあるものでなければ入れない
- サインインは、価値と引き換えにできるだけ遅らせる。アカウントが要るなら先に理由を言う (Sign in with Apple の項)。HONOME は最初にアカウントを作ると決めているので、なぜ作るのかを、メディアそのもので見せることになる

**動きと見やすさ (Motion、Accessibility)**

- 動きは目的があるときだけ。動きだけで伝えない
- 動きを減らす設定 (Reduce Motion) がオンのとき: 自動でくり返す動き (ズーム、拡大縮小、画面の端の動き) を減らす。ぼかしに入る・出る動きを避け、移動はフェードに替える。止めた代わりにゆっくりのズーム (Ken Burns) を当てるのも、この「ズーム」に当たる (推論)
- 自動で流す動画には、再生と停止の操作を付ける。「ビデオプレビューを自動再生」の設定 (`isVideoAutoplayEnabled`) を見る。「点滅する光を暗くする」(Dim Flashing Lights) にも応じる
- コントラストは 17pt までが 4.5:1、18pt 以上と太字が 3:1。既定で満たせないなら、コントラストを上げる設定のときに満たす

### 1-3. Google のサインインのボタン

- テーマは 3 つ。ライト (塗り #FFFFFF、内側に 1px の線 #747775、文字 #1F1F1F)、ダーク (塗り #131314、線 #8E918F、文字 #E3E3E3)、ニュートラル (塗り #F2F2F2、線なし、文字 #1F1F1F)。書体は Google Sans Medium 14/20
- 「G」のロゴは標準の色のまま、大きさと色を変えない。ロゴの項は「白い背景に」、禁止の項は「ライト、ダーク、ニュートラル以外の色の背景に置かない」。写真の上に置くことの直接の記述はない。塗りを 3 つのテーマのどれかにし、ガラスや半透明にしない、が決まりから読める線 (推論)
- 文言は「Sign in / Sign up / Continue with Google」。アプリの言語に訳すことは認められ、勧められている。「Google」だけの文言は禁止。iOS の SDK の日本語は「Googleでログイン」。HONOME は「Google で続ける」と決めている ([`../../../../ux/onboarding.md`](../../../../ux/onboarding.md))
- 形は長方形か pill (カプセル)。ロゴだけのボタンは正方形か円。大きさは縦横比を保てば変えてよい。iOS の余白は、ロゴの左 16、ロゴの右 12、文字の右 16
- ほかのサードパーティのボタンと、少なくとも同じくらい目立たせ、ほぼ同じ大きさと重みにする

**2 つを写真の上に並べる (まとめ。推論)**

- Apple の「小さくしない」と Google の「同じくらい目立たせる」を合わせると、2 つは同じ大きさ、同じ形、同じ角の丸みにそろえる
- 暗い写真の上では、Apple の white と Google のライトが対になる。白い塊が 2 つ並ぶのが重いなら、Apple の white と Google のダーク (墨の塗りに細い線) で、上を明、下を暗にする手もある。どちらも塗りは不透明にする
- ボタンの塗りが不透明なら、ボタンの中の文字のコントラストは塗りで決まる。写真から守るのは、ボタンの縁と、その下の同意の文 (小さい文字なので 4.5:1)

### 1-4. 日本語の文字を写真の上に置く

- 明朝は品格と落ち着きを出す。上質な印象には、明朝か上質なゴシックで行間を広めに、という整理の記事がある (Canva、マイナビの Fontworks の談話、Utsubo)
- 細くて小さい明朝は、画面で細い所がかすれる (Adobe)。写真の上では、細い書体は「背景の写真に負けてしまう」ことがある。明朝に影を付けるなら、文字から離しすぎない (富士フイルムの文字と写真の講座)
- 縁取りは、太い文字や画数の多い漢字で縁が重なり、かえって読みにくくなる (富士フイルム)。食の写真の上では使わない (推論)
- HIG は、細い太さ (Ultralight、Thin、Light) を避け、細い書体を使うなら推奨より大きくするよう書いている
- 白か生成りか、字間を広げると上品になるか、は確かな出典が見つからない (未確認)。生成りにするとコントラスト比が下がるので、測り直す。見出しはプロポーショナルメトリクス (palt) で仮名を詰める作法があり、ヒラギノ明朝は対応している (ICS MEDIA)
- iOS で同梱せずに使える日本語の書体は、Hiragino Sans の W3〜W8 と、Hiragino Mincho ProN の W3 と W6 (Apple の System Fonts)。游明朝などは端末ではじめから入っていない。明朝を名前で指定するとカスタムの書体の扱いになり、Dynamic Type と太字の設定には `Font.custom(_:size:relativeTo:)` などで自分で応じる
- HONOME の決まりは、名前と見出しが明朝 (22pt 以上は W3、13pt の名前は W6)、補足と操作は OS の書体 ([`../../../../design/direction.md`](../../../../design/direction.md) の「書体」)。写真の上でもこれを崩さず、明朝は大きい所にだけ使う (推論)

### 1-5. iOS で全画面の動画をくり返す実務

**道具**

- くり返しは `AVQueuePlayer` と `AVPlayerLooper`。終わりの通知で頭に戻すと、通知の遅れと次の再生の準備で継ぎ目が出る。`AVPlayerLooper` は同じ動画の写しをキューに回し、継ぎ目を出さない (WWDC16「Advances in AVFoundation Playback」)。looper は動画の長さを読み込んでから作る
- SwiftUI の `VideoPlayer` は再生の操作の部品が付く。背景には、`AVPlayerLayer` を下地にした `UIView` を `UIViewRepresentable` で包む。全画面は `videoGravity = .resizeAspectFill`
- 音: 既定の音のカテゴリでは、ほかのアプリの音楽を止める。`AVAudioSession` を `.ambient` にし、動画のファイルから音の線を抜いておく (消音にしても音楽が止まった報告がある)
- `preventsDisplaySleepDuringVideoPlayback` は iOS で既定が true で、再生中は画面が消えない。ようこそでは false にする
- アプリが裏に回る・戻るときは、`scenePhase` を見て自分で止め、再開する (第三者の部品も自前で持つ。iOS 26.4 で、画面に出ている video layer の AVPlayer が止まらない不具合の報告がある)

**電池、発熱、重さ**

- HEVC は A9 以降でハードウェアで復号でき、H.264 より 4 割ほど軽くできる (WWDC17)
- Apple の HLS の指針では、1080p の初期の目標は H.264 で 6000〜7800kbps、HEVC で 4500〜5800kbps。本編を見るための値なので、背景はもっと低くてよい (推論)。全画面の背景動画のビットレートの定石は見つからない (未確認)
- 実例の目安: Spotify の Canvas (縦の全画面でくり返す動画) は 3〜8 秒、9:16、高さ 720〜1080px。素早いカットと強い点滅を避け、端は機種によって切れるので大事なものを置かない。大学の Web の指針は、10 秒未満、720p、5〜10MB 未満、音を抜く、黒へ溶かさずにループ、ゆっくり動かす
- 被写界深度が浅いほど (背景がぼけるほど)、ファイルは小さくなる (LSUHSC)
- 低電力モードでは、システム自身が動く壁紙を止め、アプリにもアニメーションを減らすよう勧める (`isLowPowerModeEnabled`、`NSProcessInfoPowerStateDidChange`)。発熱は `thermalState` が serious 以上で止めるのが筋 (推論)

**読み込みと止まった姿**

- `AVPlayerLayer.isReadyForDisplay` が false の間、layer は何も描かない。最初のコマの静止画を下に敷き、true になったらフェードで重ねる
- 動画はアプリに入れておく (HIG Onboarding)。あとで差し替えたいなら Background Assets
- 止める条件: 動きを減らす設定、ビデオプレビューの自動再生がオフ、低電力モード、発熱。止めたら、最初のコマ (か、選んだ 1 コマ) の静止画にする
- WCAG 2.2.2 (Level A): 自動で始まり、5 秒を超えて続き、ほかの内容と並んで出る動きには、止める・隠す手段が要る。W3C の WCAG2ICT は、アプリにもそのまま当てる。注には「飾りだけの動きでも障壁になりうる」とある。ずっとくり返す背景の動画はこれに当たる。5 秒以内に再生を終えて最後のコマで止まる組みなら当たらない (推論。2.2.2 の条件から)
- 読み上げ: 飾りの動画は `accessibilityHidden` にする。ロゴの「ほのめ」、ひとこと、ボタンの順に読む (推論。HIG VoiceOver)

**Web の案 (HTML) で動画を使うとき**

- iOS の Safari は、`muted` (か音の線がない) なら自動で再生する。`playsinline` がないと iPhone では全画面になる。画面に見えている間だけ再生する (WebKit の動画の方針)
- `poster` は、読み込み中に出す画像。なければ最初のコマが出るまで何も出ない (MDN)。素材の多くは poster の URL を持たないので、案では動画の下に地の色を敷き、`loadeddata` か `playing` で動画を溶かし入れる (推論)
- `prefers-reduced-motion: reduce` で止める。iOS では 設定 > アクセシビリティ > 動作 に当たる
- 低電力モードの Safari では、無音の自動再生が止まることがある (WebKit に 2017 年の変更と、2020 年の未解決の報告)。`play()` が拒まれたら静止画のままにする
- 色の処理と粒子は、案では CSS の `filter` (彩度を少し落とす、少し暖色に寄せる) と、SVG の `feTurbulence` の粒子を `mix-blend-mode` で薄く重ねれば試せる (推論)。2-1 の素材はどれも `Access-Control-Allow-Origin: *` を返すので、canvas に描いて処理してもよい

### 1-6. 起動の画面から、動画のようこそへのつなぎ方

- 起動の画面に使えるのは、`UILaunchScreen` の背景の色と画像か、storyboard の基本の部品だけ。動画は入れられない
- HONOME の今の起動の画面は、紙面の色の上に、横組みのロゴを真ん中に出す。ロゴの大きさは、各タブの最初のページの左上のロゴと同じにしてある ([`../../../../tech/ios.md`](../../../../tech/ios.md) の「起動の画面」)。起動の画面は、ようこそにも、ログインしたあとの日々にも、同じものが出る
- このため、起動の画面に動画の最初のコマを置くと、ログインのあとの起動のたびに、写真から日々へちらつく (推論)。メディアは起動の画面に載せず、ようこその側で、紙面の色と横組みのロゴから始め、色、最初のコマ、動画の順に溶かす
- 事例: 動画のスプラッシュの部品は、最初のコマを起動の画像にするよう勧める。同じ絵でも、切り替わりで黒い一瞬が出た報告がある (Unity の掲示板)。tvOS の HIG は「黒から入るので、自分も黒で始めて続ける」と、色を続ける作法を示す
- 動画の背景のようこそは 2014〜2015 年ごろに大手のアプリで流行った (Uber のログインの背後の動画、Spotify のログイン)。Wistia は、トップの自動再生の動画を外したら、自然検索の流入が 53%、登録が 7% 増えたと報告している。理由は、重さ、読み込み中に背景が空になること、見ること自体が主な行動になること。ようこそは「見入る」より「始める」が目的なので、動画は短く静かにし、ボタンを最初のコマから押せるようにする (推論)。食のアプリの事例は [`round5-food.md`](round5-food.md)、動きの型の事例は [`round5-motion.md`](round5-motion.md)

### 1-7. 素材を素材集っぽく見せない作法と、食の映像の定石

**束ね方**

- 基準の 1 本を手で整え、その色の処理 (LUT) を全体にかける。補正は 1 本ずつ、見た目は全体で決める。粒子は控えめに。影は寒色、明るい所は暖色にし、いちばん暗い所は黒、いちばん明るい所は白に保つ (Frame.io)。LUT は 50〜70%、粒子は 8〜15% という目安もある (1 社の目安)
- 避けるもの: 作った環境、作った感情とポーズ、人工の光、作った背景 (Harvard DCE の写真の指針)。いかにも素材に見えるもの、作り込みすぎたもの (Forrester の写真の指針)。選ぶもの: 自然な白の釣り合い、明るい所と影に階調が残るもの
- 人の顔を出さない。Getty の調べ (2024) では、98% が「本物らしい画像と動画は信頼に欠かせない」と答えた
- 2 回目から 4 回目の案のレビューで、5 枚の写真の光、色、卓、器の距離がそろわず寄せ集めに見えた。素材は、同じ撮り手の一連か、同じ地の明るさ・同じ光の向きのものから選ぶ (2-2)

**食の映像の定石**

- 湯気: 背景を暗くし、光を湯気に通す。光は斜め後ろ (10〜11 時か 1〜2 時の向き) から。湯気は光を横切るときにいちばん見える。真上より斜めから撮り、背景の色数を抑える (ExpertPhotography、みんカメ)
- 動き: カメラより食べ物を動かす (注ぐ、伸ばす、割る)。スローモーションは 60〜240fps で撮り、そのぶん光が要る (Adorama、No Film School)
- 角度: 平らな物は真上、層のある物は 45 度前後、高さのある物は真横 (ExpertPhotography)
- 暗い組み (dark and moody): 窓から離れて光を弱め、反射を黒い板で吸う。露出を下げるのではなく、主役に明るい所を残す (Two Loves Studio)。反対に「硬い影は食欲をそそらない」という意見もある (No Film School)
- 上質なブランドの映像: Aesop は映画を店づくりの芯に置き、2024 年の短編の広告を 35mm で撮っている。It's Nice That (2014) は「作る工程の映像は頂点を過ぎ、型どおりのものが続いた」と書いている。Kinfolk、Cereal などの映像の分析は見つからない (未確認)

## 2. 素材

### 2-1. 動画

32 本のすべてで、直接の mp4 の URL が `curl -sI` で 200 を返し、Content-Type が `video/mp4` であることを確かめた (2026-12-19。iPhone の Safari の User-Agent と、`http://127.0.0.1:4175/` の Referer を付けても 200。ファイルは保存していない)。長さと画素は、`ffprobe` で動画の頭だけを読んで確かめた。顔と文字は、各動画の頭・中・終わりのコマで見た。

- 推: ◎ は、条件 (寄りか真上、少しの動き、顔と文字なし、縦) を満たし、まず勧める 22 本。○ は、条件のどれかに弱みがある控えの 10 本 (弱みは「注意」に書く)
- 出所: Pexels はすべて Pexels License、Mixkit はすべて Mixkit Stock Video Free License (各ページの JSON-LD の `license` が `#videoFree`)。どちらも商用可、帰属不要 (2-4)
- 画素の「1080 (540 もあり)」は、720 の版がない動画。表の URL は 1080 で、小さい版は注意に書く

| # | 区分 | 推 | 写っているもの | 長さ | 画素 (縦) | 容量 | 色と光 | 注意 | ページ | mp4 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 朝の一杯 | ◎ | 直火式のエスプレッソの器から、深緑のマグへコーヒーが細く落ちる。横からの寄り | 21.1 秒 | 720×1280 | 4.5MB | 暖かい木の卓。やや暗く、横からの窓の光 | 注ぎは途中で始まり途中で止む。前後が静かなので、ループの継ぎ目を作りやすい | [Pexels](https://www.pexels.com/video/pouring-hot-coffee-to-cup-10571186/) | https://videos.pexels.com/video-files/10571186/10571186-hd_720_1280_30fps.mp4 |
| 2 | 朝の一杯 | ◎ | ペーパーのドリッパーの粉に、細口のケトルから湯を注ぐ。寄り | 16.4 秒 | 720×1280 | 5.7MB | 青みの灰の暗い地に、器のベージュ。冷たい暗さ | 器の木の襟と革のひもが映る (文字はない) | [Mixkit](https://mixkit.co/free-stock-video/pouring-water-over-coffee-grounds-in-filter-brewer-100345/) | https://assets.mixkit.co/active_storage/video_items/100345/1723061931/100345-video-720.mp4 |
| 3 | お茶 | ◎ | 鉄瓶から陶の碗へ、濃い茶を注ぐ。極寄り | 14.0 秒 | 720×1280 | 2.1MB | 暗く暖かい。碗の釉が光る | 上の端に指先が少し映る | [Pexels](https://www.pexels.com/video/close-up-video-of-a-person-pouring-tea-in-a-cup-8507952/) | https://videos.pexels.com/video-files/8507952/8507952-hd_720_1280_25fps.mp4 |
| 4 | お茶 | ○ | 卓上の灯りのそばで、ガラスの急須から白い器へ紅茶を注ぐ。手が受け皿を持つ | 8.9 秒 | 1080×1920 | 7.7MB | 明るめ。灯りの暖色の点 | 720 の版がなく重い。灯りが強く目を引く | [Pexels](https://www.pexels.com/video/pouring-tea-into-cup-with-warm-lighting-35857758/) | https://videos.pexels.com/video-files/35857758/15205987_1080_1920_30fps.mp4 |
| 5 | お茶 | ◎ | ガラスの急須から陶のカップへ茶を注ぐ。上から手と腕が入る | 8.3 秒 | 1080 (540 もあり) | 4.7MB | 白い卓と白い壁。明るい自然光 | 540×960 の版は `https://videos.pexels.com/video-files/7302876/7302876-sd_540_960_25fps.mp4` (1.4MB) | [Pexels](https://www.pexels.com/video/a-person-pouring-tea-on-a-cup-7302876/) | https://videos.pexels.com/video-files/7302876/7302876-hd_1080_1920_25fps.mp4 |
| 6 | お茶 | ◎ | 抹茶の碗と茶筅を、強い日差しの卓に手が置いて離れる | 9.3 秒 | 1080 (540 もあり) | 5.2MB | 白と影の強い明暗。斜めの日差し | 最初のコマは空の卓。540 の版は `https://videos.pexels.com/video-files/8473975/8473975-sd_540_960_25fps.mp4` (1.5MB) | [Pexels](https://www.pexels.com/video/bamboo-whisk-and-matcha-powder-on-a-cup-8473975/) | https://videos.pexels.com/video-files/8473975/8473975-hd_1080_1920_25fps.mp4 |
| 7 | お茶 | ○ | 両手で碗を押さえ、茶筅で抹茶を点てる | 9.8 秒 | 1080 (540 もあり) | 6.0MB | 薄桃の壁。明るく柔らかい | 手と袖が大きく、手元の作業の画。540 の版は `https://videos.pexels.com/video-files/8473988/8473988-sd_540_960_25fps.mp4` (1.7MB) | [Pexels](https://www.pexels.com/video/a-person-mixing-a-matcha-8473988/) | https://videos.pexels.com/video-files/8473988/8473988-hd_1080_1920_25fps.mp4 |
| 8 | パン | ◎ | 厚切りのトーストのバターに、上から蜜を注ぐ | 14.3 秒 | 720×1280 | 3.4MB | 黒い卓と暗い皿。暖かい、斜め上の光 | 器を持つ手が上に入る | [Pexels](https://www.pexels.com/video/close-up-of-toasts-with-butter-and-syrup-5463646/) | https://videos.pexels.com/video-files/5463646/5463646-hd_720_1280_25fps.mp4 |
| 9 | パン | ◎ | 真上。桃色のサテンに、ベリーをのせたトースト、バター、カフェラテ。ラテをかき混ぜる程度の動き | 8.8 秒 | 720×1280 | 2.5MB | 明るく柔らかい | 動きが小さく、ほぼ止まった絵 | [Pexels](https://www.pexels.com/video/breakfast-flat-lay-8106308/) | https://videos.pexels.com/video-files/8106308/8106308-hd_720_1280_30fps.mp4 |
| 10 | パン・おやつ | ◎ | 木の卓のクロワッサンと杏。ピントがゆっくり移る | 20.4 秒 | 720×1280 | 2.7MB | 暖かい午後の光。浅い被写界深度 | — | [Pexels](https://www.pexels.com/video/close-up-of-croissants-and-peaches-8510297/) | https://videos.pexels.com/video-files/8510297/8510297-hd_720_1280_25fps.mp4 |
| 11 | パン | ○ | 外で、両手がクロワッサンを割る | 17.3 秒 | 720×1248 | 4.2MB | 明るい。背景に草の緑 | 背景が外の草で、ほかの品の卓と合いにくい | [Pexels](https://www.pexels.com/video/person-splitting-a-croissant-in-half-6664275/) | https://videos.pexels.com/video-files/6664275/6664275-hd_720_1248_30fps.mp4 |
| 12 | 昼の丼 | ◎ | 牛肉の丼の温泉卵を箸で割り、黄身が流れる。寄り | 7.5 秒 | 720×1280 | 2.4MB | 暖かい、中ほどの明るさ | シズルがいちばん強い | [Pexels](https://www.pexels.com/video/runny-yolk-spilling-over-asian-food-10200313/) | https://videos.pexels.com/video-files/10200313/10200313-hd_720_1280_25fps.mp4 |
| 13 | 昼の麺 | ◎ | 土鍋の煮込みうどん (卵、ねぎ) から湯気が立つ。木の台 | 4.8 秒 | 720×1280 | 2.0MB | 暗めで暖かい。湯気に光が当たる | 短いので、ループの継ぎ目に気を付ける。60fps | [Pexels](https://www.pexels.com/video/a-bowl-of-soup-on-a-wooden-table-with-a-spoon-18048600/) | https://videos.pexels.com/video-files/18048600/18048600-hd_720_1280_60fps.mp4 |
| 14 | 昼の麺 | ○ | ラーメンの麺を箸で持ち上げる。極寄り | 8.3 秒 | 1080×1920 | 4.0MB | 暖かい | 後ろに暗い服の人の胴。途中で顎が少し映るコマがある | [Pexels](https://www.pexels.com/video/close-up-of-scrumptious-ramen-bowl-31745143/) | https://videos.pexels.com/video-files/31745143/13525415_1080_1920_30fps.mp4 |
| 15 | 昼の麺 | ○ | トマトとバジルのスパゲッティを、フォークで巻く。斜め上 | 7.4 秒 | 1080×1920 | 4.8MB | 明るい | 720 の版なし | [Pexels](https://www.pexels.com/video/delicious-spaghetti-with-tomato-sauce-and-basil-36391232/) | https://videos.pexels.com/video-files/36391232/15432510_1080_1920_30fps.mp4 |
| 16 | 昼の麺 | ○ | 暗い石目の地に、麺の器を手が置く。箸が立つ | 20.7 秒 | 720×1280 | 5.9MB | 暗く冷たい | 置き方の演出が強く、広告に寄る | [Pexels](https://www.pexels.com/video/noodles-4223991/) | https://videos.pexels.com/video-files/4223991/4223991-hd_720_1280_30fps.mp4 |
| 17 | おやつ | ◎ | 真上。白いサテンに、ガラスの器のさくらんぼ | 9.2 秒 | 720×1062 | 2.8MB | 明るく柔らかい | 2:3 に近い縦なので、全画面では左右が 3 割ほど切れる。動きはごく小さい | [Pexels](https://www.pexels.com/video/top-view-of-a-cherries-on-bowl-8604848/) | https://videos.pexels.com/video-files/8604848/8604848-hd_720_1062_30fps.mp4 |
| 18 | おやつ | ◎ | 真上。暗い木の卓に、ラズベリーの器を手が置く。洋梨と蜜と布 | 7.9 秒 | 720×1280 | 2.3MB | 暗めの木。窓からの光 | — | [Pexels](https://www.pexels.com/video/a-person-placing-a-bowl-of-milk-with-raspberries-on-a-wooden-surface-5645179/) | https://videos.pexels.com/video-files/5645179/5645179-hd_720_1280_25fps.mp4 |
| 19 | おやつ | ◎ | ドーナツに、茶漉しから粉砂糖が降る。寄り | 12.5 秒 | 720×1280 | 4.4MB | 青みの灰の暗い地 | — | [Mixkit](https://mixkit.co/free-stock-video/dusting-sugar-on-fresh-donut-100268/) | https://assets.mixkit.co/active_storage/video_items/100268/1722627967/100268-video-720.mp4 |
| 20 | おやつ | ◎ | 真上。暗い木の卓に、ベリーの器を両手で置いて離す | 12.0 秒 | 720×1280 | 3.6MB | 暗く、赤が映える | — | [Mixkit](https://mixkit.co/free-stock-video/red-berries-served-in-a-bowl-on-a-wooden-table-10427/) | https://assets.mixkit.co/videos/10427/10427-720.mp4 |
| 21 | おやつ | ○ | キャラメルのかかったバニラのアイスの極寄り。ゆっくり回る | 16.0 秒 | 720×1280 | 4.7MB | 黒い地 | 寄りすぎて、何の品かが一目で分かりにくい | [Mixkit](https://mixkit.co/free-stock-video/ice-cream-with-caramel-on-a-black-background-3547/) | https://assets.mixkit.co/videos/3547/3547-720.mp4 |
| 22 | おやつ | ○ | 窓辺のカフェで、キャロットケーキをスプーンですくう | 13.5 秒 | 720×1280 | 4.5MB | 明るい | 背景に店の中が映る | [Pexels](https://www.pexels.com/video/close-up-of-picking-cake-up-with-spoon-14205886/) | https://videos.pexels.com/video-files/14205886/14205886-hd_720_1280_29fps.mp4 |
| 23 | 夜の料理 | ◎ | 蒸籠から湯気が立つ。暗い地に金色の光のぼけ | 17.7 秒 | 720×1280 | 3.6MB | 暗く暖かい。逆光の湯気 | — | [Pexels](https://www.pexels.com/video/cooking-on-a-bamboo-steamer-8094305/) | https://videos.pexels.com/video-files/8094305/8094305-hd_720_1280_25fps.mp4 |
| 24 | 夜の料理 | ◎ | 暗い台所のこんろの鍋から、湯気が立ちのぼる | 9.6 秒 | 720×1280 | 2.9MB | 暗く、湯気が逆光で白い | 鍋は小さく、引きの画。湯気が主役 | [Pexels](https://www.pexels.com/video/steam-on-pot-8094272/) | https://videos.pexels.com/video-files/8094272/8094272-hd_720_1280_25fps.mp4 |
| 25 | 夜の料理・昼 | ◎ | 蒸籠の蓋を開け、点心を赤い箸で取る。寄り | 10.6 秒 | 1080 (540 もあり) | 3.8MB | 明るめ、暖かい | 540 の版は `https://videos.pexels.com/video-files/7361104/7361104-sd_540_960_25fps.mp4` (1.0MB) | [Pexels](https://www.pexels.com/video/dumplings-on-a-wooden-bowl-7361104/) | https://videos.pexels.com/video-files/7361104/7361104-hd_1080_1920_25fps.mp4 |
| 26 | 夜の料理 | ○ | 波縁の白い皿の料理を、金のフォークで寄せる。斜め上 | 14.5 秒 | 720×1280 | 3.1MB | 明るい白 | 品が何か分かりにくい | [Pexels](https://www.pexels.com/video/hand-with-fork-moving-meat-on-dish-11190034/) | https://videos.pexels.com/video-files/11190034/11190034-hd_720_1280_24fps.mp4 |
| 27 | お酒 (どちらか 1 本) | ◎ | テラコッタ色の壁の前で、空のグラスに赤ワインが注がれる | 13.0 秒 | 720×1280 | 3.4MB | 暖かい夕方の光 | 瓶は首だけで、ラベルは映らない | [Pexels](https://www.pexels.com/video/a-wine-glass-being-filled-with-red-wine-12601457/) | https://videos.pexels.com/video-files/12601457/12601457-hd_720_1280_30fps.mp4 |
| 28 | お酒 (どちらか 1 本) | ◎ | 薄い灰の地で、赤ワインを注ぐ。グラスの影が壁に落ちる | 7.7 秒 | 720×1280 | 2.1MB | 明るく静か | 瓶は首だけ | [Pexels](https://www.pexels.com/video/pouring-red-wine-in-a-glass-7282893/) | https://videos.pexels.com/video-files/7282893/7282893-hd_720_1280_25fps.mp4 |
| 29 | お酒でない一杯 | ◎ | 氷とレモンの輪切りのアイスティーに、スプーンが入る。寄り | 9.8 秒 | 720×1280 | 3.2MB | 暖かい金色、暗い背景 | — | [Pexels](https://www.pexels.com/video/pouring-liquid-to-glass-with-lemon-slice-14461052/) | https://videos.pexels.com/video-files/14461052/14461052-hd_720_1280_25fps.mp4 |
| 30 | お酒でない一杯 | ◎ | 柑橘の輪切りの入った炭酸水。泡が上る | 10.8 秒 | 1080×1920 | 3.0MB | 暖かい。秋の草花のぼけ | 720 の版なし (それでも軽い) | [Pexels](https://www.pexels.com/video/refreshing-lemon-sparkling-water-on-table-41641200/) | https://videos.pexels.com/video-files/41641200/17850690_1080_1920_30fps.mp4 |
| 31 | お酒でない一杯 | ◎ | グラスの中の炭酸の泡の極寄り | 7.2 秒 | 1080 (540 もあり) | 4.1MB | 灰色の単色。冷たい | 品より質感。540 の版は `https://videos.pexels.com/video-files/8676946/8676946-sd_540_960_30fps.mp4` (1.2MB) | [Pexels](https://www.pexels.com/video/extreme-close-up-of-soda-water-in-a-glass-8676946/) | https://videos.pexels.com/video-files/8676946/8676946-hd_1080_1920_30fps.mp4 |
| 32 | お酒でない一杯 | ○ | 白い地に、ワイングラスの炭酸水。泡が上る | 9.8 秒 | 720×1280 | 2.9MB | 明るい白 | 白い地は、ほかの暗い品と並べにくい | [Pexels](https://www.pexels.com/video/sparkling-water-in-glass-4622856/) | https://videos.pexels.com/video-files/4622856/4622856-hd_720_1280_30fps.mp4 |

見送ったもの (理由): ラーメンの専門店の器を真上から撮った 2 本 (Pexels 31387604、31387608) は、器に店の印と文字がある。冷たいコーヒーの紙のコップ (32383407) は店名が印刷されている。チョコのケーキにガナッシュをかける 1 本 (30335428) は、ほかの社の菓子が載り、25MB と重い。クレープのケーキ (7131630) は顔が映る。おでんの鍋の 2 本 (30776363、30776422) は良い画だが、4K の元のファイルしか直接の URL がない。横長の Mixkit のラーメン (46401、46789) は、赤い地が派手で、縦に切ると成り立たない。

### 2-2. そろえて使うときの組 (推論)

2〜4 回目の案は、品ごとに光と卓がばらばらで寄せ集めに見えた。何本も使うなら、どちらかの組の中から選ぶ。

- **暗く暖かい組** (白い文字が乗りやすく、湯気が見える): 1 コーヒー、3 お茶、8 トースト、12 丼、13 うどん、18 ラズベリー、20 ベリー、23 蒸籠、24 鍋の湯気、27 ワイン、29 アイスティー。冷たい暗さの 2・19 を混ぜるなら、色の処理で暖色に寄せる
- **明るく柔らかい組** (文字は墨で乗せるか、下に紙面の帯を敷く): 5 お茶、6 抹茶、9 朝の卓、10 クロワッサン、17 さくらんぼ、25 点心、28 ワイン、30 炭酸水

### 2-3. 写真

真上から撮った、暗めで光のそろった縦長の写真。すべて `curl -sI` で 200 と `image/jpeg` を確かめた (表の URL は幅 1080 の版)。Unsplash の写真は、Unsplash+ (有料) ではないものだけを選んだ。縦横比はどれも 2:3 前後なので、全画面 (393×852) では左右が 3 割ほど切れる。

| # | 区分 | 写っているもの | 縦横 | 色と光 | ページ | 画像の URL |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 朝の一杯 | 白い器のブラックコーヒー | 約 5:7 | 黒い地。強い明暗 | Unsplash (ページの URL は未確認。検索「coffee top view dark」) | https://images.unsplash.com/photo-1658418467495-134ce7d69430?w=1080&q=72&auto=format |
| 2 | 朝の一杯・パン | コーヒーとパン | 2:3 | 黒い大理石と灰の布 | [Pexels](https://www.pexels.com/photo/a-cup-of-tea-beside-a-basket-of-breads-7123538/) | https://images.pexels.com/photos/7123538/pexels-photo-7123538.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 3 | パン | ねじりパン、橙のマグのコーヒー、トマト、オリーブ | 2:3 | 黒い板。暖色の点 | [Pexels](https://www.pexels.com/photo/tomatoes-bread-and-coffee-20200306/) | https://images.pexels.com/photos/20200306/pexels-photo-20200306/free-photo-of-tomatoes-bread-and-coffee.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 4 | 昼の麺 | 黒い器の麺 (ゆで卵、唐辛子、ねぎ) | 2:3 | 灰の地。柔らかい光 | Unsplash (ページの URL は未確認。検索「dark food flat lay」) | https://images.unsplash.com/photo-1612927601601-6638404737ce?w=1080&q=72&auto=format |
| 5 | 昼の麺 | 黒い皿の焼いた麺と箸。網と唐辛子 | 2:3 | 暗い灰の地 | Unsplash (同上) | https://images.unsplash.com/photo-1612929633738-8fe44f7ec841?w=1080&q=72&auto=format |
| 6 | 昼の麺 | 木の卓の麺の器と箸。窓の光の縞 | 2:3 | 暗い木に、斜めの日差しの縞 | [Pexels](https://www.pexels.com/photo/meal-in-bowl-in-sunlight-and-shadow-4223916/) | https://images.pexels.com/photos/4223916/pexels-photo-4223916.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 7 | 夜の料理 | 鮭、ご飯、焼いたパン、葉の皿 | 2:3 | 暗い卓。斜め上の光 | [Pexels](https://www.pexels.com/photo/toast-and-rice-on-dish-10506640/) | https://images.pexels.com/photos/10506640/pexels-photo-10506640.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 8 | 夜の料理 | 暗い皿の、葉と木の実の一皿 | 2:3 | 暗い地。皿の中だけ明るい | [Pexels](https://www.pexels.com/photo/food-on-plate-24245839/) | https://images.pexels.com/photos/24245839/pexels-photo-24245839/free-photo-of-food-on-plate.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 9 | おやつ | ブルーベリーのチョコのケーキ | 2:3 | 黒い布と板 | [Pexels](https://www.pexels.com/photo/top-view-of-a-cake-5702857/) | https://images.pexels.com/photos/5702857/pexels-photo-5702857.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 10 | おやつ | 金の皿のベリーのタルト | 2:3 | 紺の布。赤が映える | [Pexels](https://www.pexels.com/photo/overhead-shot-of-raspberries-and-blueberries-on-a-gold-plate-4051666/) | https://images.pexels.com/photos/4051666/pexels-photo-4051666.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 11 | おやつ | いちじくのケーキと蜜 | 2:3 | 灰の地。柔らかい | [Pexels](https://www.pexels.com/photo/cake-with-fruit-and-honey-13085212/) | https://images.pexels.com/photos/13085212/pexels-photo-13085212.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 12 | お茶 | 鉄の急須と、ハイビスカスの茶 | 約 2:3 | 暗い紫の地 | [Pexels](https://www.pexels.com/photo/black-teapot-beside-the-glass-cup-5623945/) | https://images.pexels.com/photos/5623945/pexels-photo-5623945.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 13 | お酒でない一杯 | ガラスの器の、スパイスの茶 | 3:4 | 暗い地 | [Pexels](https://www.pexels.com/photo/warm-spiced-tea-with-aromatic-ingredients-38958678/) | https://images.pexels.com/photos/38958678/pexels-photo-38958678/free-photo-of-warm-spiced-tea-with-aromatic-ingredients.jpeg?auto=compress&cs=tinysrgb&w=1080 |
| 14 | お茶 | 器の抹茶の粉。寄り | 2:3 | 黒い地に緑 | [Pexels](https://www.pexels.com/photo/ceramic-bowl-with-matcha-powder-6833704/) | https://images.pexels.com/photos/6833704/pexels-photo-6833704.jpeg?auto=compress&cs=tinysrgb&w=1080 |

写真 6 (Pexels 4223916) と動画 16 (4223991) は、同じ撮り手の一連に見える (器と箸と地が同じ)。写真と動画を混ぜるなら、こうした同じ一連から選ぶとそろう (推論)。

### 2-4. 直接の URL の作り方とライセンス

- **Pexels**: Pexels License。写真も動画も無料で、帰属は不要、変えてよい。禁止は、写った人を悪く見せる、変えずに売る、写った人やブランドが勧めているように見せる、ほかの素材の場で配る、商標や店の名前の一部に使う
  - 直接の URL: `https://www.pexels.com/download/video/<ID>/` に HEAD を送ると、元のファイルへの転送先 (`https://videos.pexels.com/video-files/<ID>/<ID>-uhd_2160_3840_25fps.mp4` のような名前) が返る。旧い形の名前 (`<ID>-` で始まる) なら、同じ fps で `<ID>-hd_720_1280_<fps>fps.mp4` (横長は `hd_1280_720`、縦横比の違う動画は `hd_720_1366` など) の小さい版がある。新しい形の名前 (`<別の番号>_1080_1920_30fps.mp4`。ID がおおむね 2,700 万より大きいもの) は、元のファイルしか直接の URL がない
  - `videos.pexels.com` と `images.pexels.com` は `Access-Control-Allow-Origin: *` を返す。`www.pexels.com` の検索のページは、curl には 403 を返す (ブラウザと WebFetch では開ける)。`/download/video/<ID>/` への HEAD は通る
- **Mixkit**: 各動画のページの JSON-LD に、`contentUrl` (720p の mp4) と `license` がある。今回の 4 本はどれも `#videoFree` (Mixkit Stock Video Free License)。Free License は商用可、帰属不要。Restricted License の動画は商用に使えないので、1 本ずつ確かめる。720p の URL は `https://assets.mixkit.co/videos/<ID>/<ID>-720.mp4` か、新しいものは `https://assets.mixkit.co/active_storage/video_items/<ID>/<番号>/<ID>-video-720.mp4`。ファイルは `Content-Disposition: attachment` を返すが、`<video>` の再生には効かない (推論。ブラウザでは試していない)
- **Coverr**: ページの JSON に `urls.mp4` (`https://cdn.coverr.co/videos/<名前>/1080p.mp4`) がある。ただし AI で作った動画が混ざり (検索の結果に `user-ai-generation-` の名前があり、絞り込みに「AI-Generated Only」がある)、本物らしさを損なうので、今回は使わなかった
- **Unsplash**: Unsplash License。無料で、商用可、帰属は不要。禁止は、大きく変えずに売る、集めて似た場や競合する場を作る。Unsplash+ (`plus.unsplash.com`) の写真は別の有料の決まりなので使わない

## 出典

**読めるようにする手段、WCAG**

- Material Design (M1), Imagery: https://m1.material.io/style/imagery.html
- NN/g, Ensure High Contrast for Text Over Images: https://www.nngroup.com/articles/text-over-images/
- CSS-Tricks, Easing Linear Gradients: https://css-tricks.com/easing-linear-gradients/
- CSS-Tricks, Design Considerations: Text on Images: https://css-tricks.com/design-considerations-text-images/
- Smashing Magazine, Designing Accessible Text Over Images (Part 1): https://www.smashingmagazine.com/2023/08/designing-accessible-text-over-images-part1/
- Sawyer ら, Ergonomics (2020): https://doi.org/10.1080/00140139.2020.1758348
- W3C, Understanding SC 1.4.3 Contrast (Minimum): https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html
- W3C, Failure F83: https://www.w3.org/WAI/WCAG22/Techniques/failures/F83
- W3C, Technique G18: https://www.w3.org/WAI/WCAG22/Techniques/general/G18
- W3C, Understanding SC 1.4.11 Non-text Contrast: https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html
- W3C, Understanding SC 2.2.2 Pause, Stop, Hide: https://www.w3.org/WAI/WCAG22/Understanding/pause-stop-hide.html
- W3C, WCAG2ICT: https://www.w3.org/TR/wcag2ict-22/
- W3C, Understanding SC 2.3.3 Animation from Interactions: https://www.w3.org/WAI/WCAG22/Understanding/animation-from-interactions.html

**Apple**

- HIG, Sign in with Apple: https://developer.apple.com/design/human-interface-guidelines/sign-in-with-apple
- HIG, Onboarding: https://developer.apple.com/design/human-interface-guidelines/onboarding
- HIG, Launching: https://developer.apple.com/design/human-interface-guidelines/launching
- HIG, Motion: https://developer.apple.com/design/human-interface-guidelines/motion
- HIG, Accessibility: https://developer.apple.com/design/human-interface-guidelines/accessibility
- HIG, Materials: https://developer.apple.com/design/human-interface-guidelines/materials
- HIG, Typography: https://developer.apple.com/design/human-interface-guidelines/typography
- HIG, VoiceOver: https://developer.apple.com/design/human-interface-guidelines/voiceover
- HIG, Dark Mode: https://developer.apple.com/design/human-interface-guidelines/dark-mode
- HIG, Playing video (tvOS): https://developer.apple.com/design/human-interface-guidelines/playing-video
- App Review Guidelines: https://developer.apple.com/app-store/review/guidelines/
- App Store Connect, Reduced Motion evaluation criteria: https://developer.apple.com/help/app-store-connect/manage-app-accessibility/reduced-motion-evaluation-criteria
- Apple Fonts, System fonts: https://developer.apple.com/fonts/system-fonts/
- SwiftUI, `Font.custom(_:size:relativeTo:)`: https://developer.apple.com/documentation/swiftui/font/custom(_:size:relativeto:)
- SwiftUI, `accessibilityReduceTransparency`: https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducetransparency
- AVFoundation, `AVPlayerLooper`: https://developer.apple.com/documentation/avfoundation/avplayerlooper
- AVFoundation, `AVPlayerLayer`: https://developer.apple.com/documentation/avfoundation/avplayerlayer
- AVFoundation, `AVPlayerLayer.isReadyForDisplay`: https://developer.apple.com/documentation/avfoundation/avplayerlayer/isreadyfordisplay
- AVFoundation, `AVPlayerItem.status`: https://developer.apple.com/documentation/avfoundation/avplayeritem/status-swift.property
- AVFoundation, `preventsDisplaySleepDuringVideoPlayback`: https://developer.apple.com/documentation/avfoundation/avplayer/preventsdisplaysleepduringvideoplayback
- AVKit, `VideoPlayer`: https://developer.apple.com/documentation/avkit/videoplayer
- AVFAudio, `AVAudioSession.Category.ambient`: https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/ambient
- UIKit, `isVideoAutoplayEnabled`: https://developer.apple.com/documentation/uikit/uiaccessibility/isvideoautoplayenabled
- Foundation, `isLowPowerModeEnabled`: https://developer.apple.com/documentation/foundation/processinfo/islowpowermodeenabled
- Foundation, `ProcessInfo.ThermalState`: https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum
- Energy Efficiency Guide for iOS Apps, Low Power Mode: https://developer.apple.com/library/archive/documentation/Performance/Conceptual/EnergyGuide-iOS/LowPowerMode.html
- HLS Authoring Specification: https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html
- `UILaunchScreen`: https://developer.apple.com/documentation/bundleresources/information-property-list/uilaunchscreen
- Background Assets: https://developer.apple.com/documentation/backgroundassets
- WWDC16 503 Advances in AVFoundation Playback (書き起こし): https://nonstrict.eu/wwdcindex/wwdc2016/503/
- WWDC17 503 Introducing HEIF and HEVC (書き起こし): https://nonstrict.eu/wwdcindex/wwdc2017/503/
- WWDC19 244 Visual Design and Accessibility (書き起こし): https://nonstrict.eu/wwdcindex/wwdc2019/244/
- Apple Developer Forums, iOS 26.4 の AVPlayer の報告: https://developer.apple.com/forums/thread/822612

**Google**

- Sign in with Google Branding Guidelines: https://developers.google.com/identity/branding-guidelines
- GoogleSignIn-iOS: https://github.com/google/GoogleSignIn-iOS

**日本語の文字**

- Canva, 明朝体とは: https://www.canva.com/ja_jp/learn/mincho-fonts/
- マイナビニュース (Fontworks の談話): https://news.mynavi.jp/itsearch/article/web/1962
- Utsubo, 日本語の Web デザインの型: https://www.utsubo.com/ja/blog/japanese-web-design-style-guide
- Adobe, Web フォント: https://www.adobe.com/jp/creativecloud/design/discover/web-fonts.html
- 富士フイルム, デザインの講座 8: https://www.fujifilm.com/fb/ja/support/colorprint/howto/design/seminar-08
- 富士フイルム, デザインの講座 9: https://www.fujifilm.com/fb/ja/support/colorprint/howto/design/seminar-09
- ICS MEDIA, 文字詰め (palt): https://ics.media/en/entry/14087/
- At a Distance, Apple の日本語のシステム書体: https://atadistance.net/2020/08/04/apples-once-and-future-japanese-variable-system-font

**動画の実務と Web**

- swiftui-background-video: https://github.com/ivan-magda/swiftui-background-video
- SwiftVideoBackground: https://github.com/dingwilson/SwiftVideoBackground
- TBVideoSplashScreen: https://github.com/terrybu/TBVideoSplashScreen
- Spotify, Canvas guidelines: https://support.spotify.com/na-en/artists/article/canvas-guidelines/
- WKU, Hero video standards: https://www.wku.edu/web-cms/hero-video-standards/
- LSUHSC, Hero video guidance: https://www.lsuhsc.edu/webredesign/hero_video_guidance.aspx
- Cloudinary, Optimize background videos: https://cloudinary.com/blog/optimize-background-videos
- WebKit, New video policies for iOS: https://webkit.org/blog/6784/new-video-policies-for-ios/
- WebKit Bugzilla 168985 (低電力モードと自動再生): https://bugs.webkit.org/show_bug.cgi?id=168985
- WebKit Bugzilla 216887: https://bugs.webkit.org/show_bug.cgi?id=216887
- MDN, `<video>`: https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/video
- MDN, `prefers-reduced-motion`: https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-reduced-motion
- Unity Discussions, 切り替わりの黒い一瞬: https://discussions.unity.com/t/playfullscreenmovie-without-wipe-transition/492313
- LiveCode Forums, Uber のログインの背後の動画 (2014): https://forums.livecode.com/viewtopic.php?p=115168
- Wistia, Against autoplaying homepage videos: https://wistia.com/blog/against-autoplaying-homepage-videos

**素材っぽさ、食の映像**

- Frame.io, Emulating the film look: https://blog.frame.io/2019/10/21/emulating-film-look/
- invideo, LUTs and film grain: https://invideo.io/blog/luts-film-grain-ai-video/
- Harvard DCE, Stock photography guidelines: https://docs.dce.harvard.edu/photography-guidelines/stock-photography
- Forrester, Photography guidelines: https://go.forrester.com/brand/design-system/photography/
- Getty Images, AI と本物らしさの調べ (2024): https://newsroom.gettyimages.com/en/getty-images/nearly-90-of-consumers-want-transparency-on-ai-images-finds-getty-images-report
- ExpertPhotography, How to photograph steam: https://expertphotography.com/how-to-photograph-steam
- ExpertPhotography, Best camera angles for food photography: https://expertphotography.com/best-camera-angles-food-photography
- みんカメ, 湯気の撮り方: https://www.minnacamera.com/mags/1662
- Adorama, Food photography and videography tips: https://www.adorama.com/alc/tips-food-photography-videography
- No Film School, How to shoot the best cooking video: https://nofilmschool.com/2020/07/shoot-best-cooking-video
- Two Loves Studio, Dark food photography tips: https://twolovesstudio.com/blog/dark-food-photography-tips/
- Wallpaper, Aesop cinema: https://www.wallpaper.com/fashion-beauty/agnes-varda-luca-guadagnino-and-wim-wenders-aesop-cinema
- It's Nice That, Aesop Guild of Artisans: https://www.itsnicethat.com/articles/aesop-guild-of-artisans

**素材の場とライセンス**

- Pexels License: https://www.pexels.com/license/
- Mixkit License: https://mixkit.co/license/
- Unsplash License: https://unsplash.com/license
- Coverr: https://coverr.co/
