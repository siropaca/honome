# 記録をあとから編集する画面の事例 (2026-12-31)

## 結論

- まとめる・分ける・移すは、「写真で選ぶ → 下に出る操作を押す → 件数が変わって見える」の組みが、写真と食事記録のアプリに共通する。いちばん近い手本は iNaturalist (何枚かの写真を 1 件にする) と MacroFactor (品を別の時刻へ移す)。
- 不満が集まるのは、まとめる操作がないことと、元に戻せないこと。Day One と Strava は戻せず、iNaturalist と Fitbit は「片方を削除して、もう片方に足す」で直させている。
- 1 品に写真が何枚もあるときは、代表の 1 枚に重なりのアイコンと枚数を添え (Google フォト、iNaturalist)、いつでもほどける形 (Google フォト) がよい。
- 時刻を変えると別のまとまりに移ることを、確定の前に知らせる事例は見つからなかった。近いのは、元の値を並べて見せる iPhone の写真と、件数をその場で変える iNaturalist。HONOME で組みを起こす所になる。
- 写真だけを撮り直す操作も、画面で確かめられた事例はない。多くは「足してから外す」で、手間と並び順の崩れが残る。

## 確かめた範囲

確かめ方を 3 つに分け、下の表では次の記号で示す。

- **[画]** 画面の絵を実物で見た (公式ヘルプか記事の中の絵。アプリは動かしていない)
- **[文]** 公式ヘルプか記事の本文を読んだ。画面は見ていない
- **[検]** 検索の結果の要約だけで知った。元のページは開いていないので、確かさは低い

| 確かめ方 | アプリ |
| --- | --- |
| [画] | iNaturalist、MacroFactor、MyNetDiary、Google フォト (写真を選んで重ねる画面と設定)、iPhone の写真 (重複の結合、日時と場所の調整)、Instagram (投稿の編集)、Google マップのタイムライン (2017 年の iPhone 版。いまの画面は未確認) |
| [文] | Day One、Strava、Polarsteps、Untappd、MyFitnessPal、Foodnoms、Carb Manager、Apple の Journal、Levels、Airbnb、Google マップのタイムライン (いまの手順)、Arc Timeline と Time Atlas (App Store の更新の記録) |
| [検] | iPhone の人物の結合、バーストの不満、Fitbit の睡眠の記録、Swarm |
| 見つからず | あすけん、Lifesum、Ate、Beli、Retro、Vivino、Vinted の編集の手順。Mobbin は有料の範囲で見られず、Spotted in Prod と Screensdesign は検索で当たる画面がなかった |

iPhone の写真の絵は iOS 15 と 16、Google フォトの絵は 2024〜2025 年のもの。いまの見た目とは違うことがある。

## お題 1: 1 回の食事をまるごと編集する

| アプリ | 入口 | 編集の形 | 確定とやめ方 |
| --- | --- | --- | --- |
| Instagram [画][文] | 投稿の「…」→ 編集 | 投稿と同じ並びのまま、場所と文が書ける欄になる。写真の左上にごみ箱 | 左上がキャンセル、右上が完了。写真を外すときだけ、その場で確認が出る |
| MyFitnessPal [文] | 日記の「Edit」 | 1 日の全部の食事が 1 ページに並ぶ。品を長押しして別の食事へ運ぶ | 右上の Done で確定 |
| Google マップのタイムライン [文] | 日の画面の Edit → Edit day | その日の訪問が並び、場所は候補から選び、時刻は押して変える | 時刻は Save、全体は Done |
| Strava [文] | 活動の「…」→ 編集 | 写真、代表の写真、名前などを 1 ページで変える | 下の更新か保存 |
| Untappd [文] | チェックインの「…」→ 編集 | 飲み物の名前の横の鉛筆で、別の飲み物に替える。写真は外せる | Save。編集の期限はない |

- 結果の見え方: Untappd は元の場所でそのまま替わり、友だちへの知らせも、編集したという表示も出ない。個人の記録では、これで足りる。
- 失敗と不満: Google マップは、外した訪問を戻せない。Instagram は、投稿したあとに写真の順を変えられない (記事の時点)。Cronometer では、1 食 5〜15 件の時刻を 1 つずつ直すのが負担だという声がある [文]。まとまりの値は、まとまりで変えたい。

## お題 2: 食事をまとめる、分ける、1 品だけ移す

| アプリ | 選ばせるもの | 確かめること | 結果 | 取り消し |
| --- | --- | --- | --- | --- |
| Day One、結合 [文] | 一覧で項目を左へ払って「選択」、2 つ以上を選ぶ → 下の「…」→ 結合 | もう一度「結合」を押す | 文、写真、タグが 1 つになる。日時と場所は、いちばん早いものだけになる | できない |
| MacroFactor、移動 [画][文] | 品を押す (何品でも) → 下の「Move」 | 時刻の横の「＋」がすべて送り先の矢のアイコンに替わり、行きたい時刻を押す。確認の記載はない | 押した時刻へ移る (移ったあとの画面は見ていない) | 記載なし |
| MyNetDiary、移動 [画][文] | 食事の下の「まとめて編集」→ 品に丸い選択 → 下の帯の「移動」「時刻」「削除」 | 移す先の日と食事を選ぶ | 選んだ品だけが移る | 記載なし |
| MyFitnessPal、移動 [文] | 編集の中で品を長押しして運ぶ | 完了を押す | 食事の区分だけが変わり、記録した時刻は変わらない | 記載なし |
| Strava、分割 [文] | Web で「…」→ 分割 → 境目の線を動かす | 線の位置をグラフで見る | 2 つか 3 つになり、名前は同じ。コメントは 1 つ目だけに付く | できない。元のファイルを入れ直す |
| Arc Timeline、Time Atlas [文] | 更新の記録に、場所の結合、短い訪問の取り出し、移動の結合と分割がある | 手順は未確認 | 未確認 | 未確認 |

操作がないもの:

- Google マップのタイムラインのヘルプには、訪問をまとめる手順がない [文]。
- Polarsteps は、写真を別の足取りへ運べない。元から外し、移す先に足し直す。足した写真は最後に並ぶ [文]。
- Fitbit は、自動で 2 つに分かれた睡眠を、片方を削除し、もう片方の時刻を延ばして直す。片方が前の日のページにあって見つからず、重なりのエラーだけが出たという声もある [検]。

失敗と不満:

- 分け方は分かっても、先に知らされずに失うものがある (Strava のコメント、Day One の片方の場所と時刻)。
- iPhone の写真の人物は、まとめるのは簡単で、分けるには 1 枚ずつ「この人ではない」とする。直しても、また同じ人にまとめられたという声がある [検]。自動のまとめが、手で直した結果を上書きすると、信用を失う。
- 取り消しの別の形は、Apple の Journal の、削除した記録を 30 日の間は戻せる場所 [文]。まとめる操作の取り消しではない。

## お題 3: 何枚かの写真を 1 品にまとめる、戻す

| アプリ | まとめ方 | 一覧での見え方 | 詳細と編集 | 戻し方 |
| --- | --- | --- | --- | --- |
| iNaturalist [画][文] | 写真の格子で丸い選択 → 下に「まとめる」「ほどく」「外す」の 3 つ | 1 枚になり、右下に重なりのアイコンと枚数。見出しが「9 枚、9 件」から「9 枚、7 件」に変わる | 編集では、いちばん上に写真が小さく横に並び、左端に「＋」 | 同じ画面の「ほどく」(保存の前だけ)。使えないときは灰色 |
| Google フォト [画][文] | 写真を 2 枚以上選ぶ → 下のシートの「重ねる」 | 代表の 1 枚に、右上の数とアイコン | 開くと下に写真の帯。代表を変える、1 枚だけ外す、1 枚だけにして残りを削除 | 「重ねるのをやめる」でいつでも戻る |
| iPhone の写真、重複 [画][文] | 同じ写真の組が並び、組ごとに「結合」。何組も選べる | 組が一覧から消え、1 枚になる | 開くと左右に払って見比べられる。右上に「すべて結合」 | 残りは「最近削除した項目」から戻せる [検] |
| iPhone の写真、バースト [文] | 束を開いて選ぶ → 完了 → 選んだ分だけか、全部か | 1 つの束 | お勧めの写真に点が付く | 選ばなかった分は外れる。戻し方は未確認 |
| Strava [文] | 編集で写真を足す | 代表の写真を長押しで決める | 並べ替えは「メディアを編集」 | 記載なし |

失敗と不満:

- iNaturalist は、入れるときだけ写真をまとめられる。保存したあとは、残す 1 件に写真を足し、ほかを削除する [文]。結合を求める投稿が 2019 年からあり [文]、2024 年にも動きがあった [検]。
- iNaturalist では、慣れない人が写真ごとに別の件にしてしまいやすいという指摘もある [文]。まとめる入口は、品が並んで見える所に要る。
- Google フォトの自動の重ねは、構図の違う写真まで入り、探しにくくなるという記事がある [文]。
- iPhone の写真の結合は、どちらの写真が残るのかが分からないという声がある [検]。

## お題 4: 時刻を変える

| アプリ | 入口と形 | 先に分かること | 戻し方 |
| --- | --- | --- | --- |
| iPhone の写真 [画][文] | 写真の情報 → 調整。シートの上に「元の日時」の行、下にカレンダーと時刻 | 元の値と、選んでいる値が同じ画面に並ぶ | 同じシートの「元に戻す」 |
| Foodnoms [文] | 品を押す | 量、食事の区分、日付、時刻が 1 つの画面にある | 記載なし |
| Carb Manager [文] | 食事のメニュー → 食事の時刻 | 食事の中の全部の品に、まとめて効く | 記載なし |
| Polarsteps [文] | 足取りの編集の日付と時刻 | 地図の線が変わるので場所も見直すよう、ヘルプの文で伝える。旅程が日数に収まらないときは、画面で知らせる | 手で直す |
| Day One [文] | 写真を足すと、写真の日時に合わせるかを聞く | 聞くだけで、前の値は見せない | できない。うっかり「はい」を押し、何件も日付が変わったという相談がある |
| Fitbit [検] | 睡眠の記録の編集 | 重なると、エラーで止める | — |

- 確定の前に「別のまとまりに移る」と知らせる事例は、見つからなかった。
- Levels は「食事を編集」と「食事の時刻を編集」を別の項目に分けている [文]。
- Fitbit のように止めるだけだと、利用者は相手の記録を探しに行くことになる。相手 (どの食事か) を写真と時刻で見せ、そのまま進めるようにしたい。

## お題 5: 写真だけを撮り直す

- Airbnb [文]: ヘルプに差し替えの手順がなく、新しい写真を足してから、古い写真を外す。
- Untappd [文]: 編集で写真を外せる。差し替えられるかは書かれていない。
- Instagram [文]: 外せるが、あとから足せない。外した写真は 30 日の間は戻せて、戻すと最後に並ぶ。
- Time Atlas [文]: 1 日のまとめの写真を、いつでも入れ替えられると説明している。手順は未確認。
- まとめ: 差し替えを 1 つの操作にするだけで、位置と順番が崩れる不満を避けられる。撮った直後に前の写真と見比べる事例は、確かめられなかった。

## 共通する組み

| 組みの名前 | 見られるアプリ | なぜ働くか |
| --- | --- | --- |
| 1. 選んでから、下の帯で動かす | Google フォト、iNaturalist、MyNetDiary、MacroFactor、Day One | 対象が先に決まるので、できる操作だけを出せる。まとめる・分ける・移すを、1 つの覚え方で使える |
| 2. 行き先を、いまの並びの中に出す | MacroFactor (時刻ごとの送り先)、MyFitnessPal (食事の間を運ぶ) | 名前の一覧から選ぶより、前後の関係で分かる |
| 3. 確定の前に、結果を数と形で見せる | iNaturalist (「9 枚、7 件」とボタンの件数)、iPhone の写真 (結合する件数のボタン)、バースト (選んだ枚数) | 確認の文を読まなくても、起きることが分かる |
| 4. 代表の 1 枚に重ね、いつでもほどける | Google フォト、iNaturalist (保存の前だけ) | 一覧は 1 件 1 枚のまま静かで、写真は失われない。戻せるので気軽にまとめられる |
| 5. 元の値を横に置き、同じ所から戻す | iPhone の写真 (日時。場所も同じ所から戻せる)。反対の例は Day One | 比べながら選べ、あとからでも引き返せる |
| 6. 見たままの並びで書き、完了で 1 度に確定する | Instagram、MyFitnessPal、Google マップのタイムライン | 見ていた画面のまま書けて、迷わない |
| 7. 1 つになるときに何が残るかを決め、先に言う | Day One (早いほうの日時と場所)、iPhone の写真 (説明やお気に入りをまとめる [検])。反対の例は Strava と iNaturalist | 失う怖さがなくなり、確認が 1 回で済む |

「なぜ働くか」と下の表は、事例から考えたことで、アプリの作り手の説明ではない。

| 組み | HONOME に当てはめると | 合わない所 |
| --- | --- | --- |
| 1 | 食事の編集のページで品の写真に丸い選択を出し、下に「1品にまとめる」「新しい食事に分ける」「前の食事に移す」を出す | 品が少ない食事では、選択の段が大げさになる。1 品だけの移動と、食事ごとの結合は、「…」から直接始められるほうがよい |
| 2 | 編集のページの上と下に、前の食事と次の食事を小さく出す (場所、時刻、写真)。そこへ移すか、そこと 1 つにする | MacroFactor の 1 時間ごとの枠は、食事の単位に合わない。隣の食事がない日や、隣が別の日にあるときの見せ方が要る |
| 3 | ボタンを「2品を新しい食事に分ける」にする。時刻を変えると、欄のすぐ下に、移る先の食事を写真と時刻で出す | 事例は件数まで。どの食事に移るかを見せる所は、HONOME で起こす |
| 4 | 日々では代表の写真に枚数を添える。詳細では横に払う。編集では写真を小さく並べ、代表を選ぶ、1 枚を別の品に戻す | 品には名前、好み、メモがある。まとめるときにどれを使い、ほどくときに何を戻すかを決める必要がある。自動では重ねない |
| 5 | 時刻の欄に「撮った時刻 19:42」を添え、「元に戻す」を置く | 場所は自動の推定が元の値なので、戻すと間違った店に戻ることがある。時刻だけに使うのがよい |
| 6 | 食事を見る画面と同じ並びで、場所と名前が書ける欄になる。分ける・まとめるも、完了までは下書きにする | 撮り直しは前の写真を持たないと決めている。写真が替わるのは完了のときにし、その前なら戻せるようにする |
| 7 | メモはつなげ、場所が違うときだけ 2 つから選んでもらう。同じ場所なら聞かない | Day One のように早いほうを黙って採ると、間違った店のほうが残ることがある |

## デザインで決めること

- 1 品を隣の食事に移したとき、品の時刻はそのままか (MyFitnessPal は変えない)。時刻の順に並べる日々で、どう見えるか。
- 手で分けた・まとめた食事を、あとの自動のまとめが変えないこと。
- 分ける・まとめるの直後に「元に戻す」を出すか。調べた範囲では、直後の取り消しを説明している事例はなかった。

## 出典

- iNaturalist: [アプリでの記録](https://help.inaturalist.org/en/support/solutions/articles/151000197160)、[あとから 1 件にする方法](https://help.inaturalist.org/en/support/solutions/articles/151000170775-how-to-turn-multiple-observations-into-one-observation)、[結合の要望 1](https://forum.inaturalist.org/t/is-it-possible-to-merge-two-observations/3755)、[同 2](https://forum.inaturalist.org/t/combine-feature-for-observations-edit-mode/2188)
- 食事記録: [MacroFactor](https://help.macrofactorapp.com/en/articles/97-move-foods-to-a-different-time-on-the-timeline)、[MyNetDiary](https://www.mynetdiary.com/help/logging-food/copying-and-moving-food)、[MyFitnessPal](https://support.myfitnesspal.com/hc/en-us/articles/360032270952-How-to-move-a-food-item-to-a-different-meal)、[Foodnoms](https://foodnoms.com/help/edit-entries)、[Carb Manager](https://help.carbmanager.com/docs/change-the-times-of-meals-entered-in-the-daily-log)、[Cronometer の要望](https://forums.cronometer.com/discussion/2047/bulk-timestamp-altering)、[Levels](https://support.levels.com/article/117-how-to-edit-an-existing-log-entry)、[Untappd](https://help.untappd.com/hc/en-us/articles/360034403851-How-to-Edit-Check-Ins)
- Google フォト: [ヘルプ](https://support.google.com/photos/answer/14169846)、[手で重ねる画面](https://www.androidauthority.com/google-photos-stack-manual-3561665/)、[設定の画面](https://9to5google.com/2024/02/23/google-photos-stacks-android/)、[重ねすぎの記事](https://minto.tech/?p=78879)
- iPhone の写真: [重複のヘルプ](https://support.apple.com/guide/iphone/iph1978d9c23)、[重複の画面 1](https://9to5mac.com/2022/09/13/duplicate-iphone-photos/)、[同 2](https://www.macrumors.com/how-to/remove-duplicates-photo-library-ios/)、[日時と場所の画面](https://ios.gadgethacks.com/how-to/revert-spoofed-photos-videos-ios-15-their-original-locations-dates-0384727/)、[バースト](https://www.macrumors.com/how-to/delete-redundant-burst-mode-photos-iphone-ipad/)、[人物の結合の相談](https://discussions.apple.com/thread/250518669) [検]、[結合で残る写真の相談](https://discussions-jp-prz.apple.com/thread/256113865) [検]
- 日記と移動: [Day One の結合](https://dayoneapp.com/guides/day-one-ios/merging-entries-in-day-one/)、[Day One の日時の相談](https://forums.dayoneapp.com/forums/topic/undo-updated-date-time-from-photo)、[Journal](https://support.apple.com/guide/iphone/edit-or-delete-an-entry-iph1607b2f45/ios)、[Google マップ](https://support.google.com/maps/answer/6258979?hl=en&co=GENIE.Platform%3DiOS)、[同、2017 年の画面](https://blog.google/products-and-platforms/products/maps/remember-where-youve-been-and-what-youve-done-your-timeline-ios/)、[Polarsteps の編集](https://support.polarsteps.com/hc/en-us/articles/23760478173586-What-are-steps-and-how-do-I-add-or-edit-them)、[同、旅程](https://support.polarsteps.com/hc/en-us/articles/24265886208914-How-do-I-plan-my-trip)、[同、写真の移動](https://support.polarsteps.com/hc/en-us/articles/36497088196242-How-to-move-photos-between-steps)、[Arc Timeline](https://apps.apple.com/us/app/arc-timeline-trips-places/id1063151918)、[Time Atlas](https://apps.apple.com/app/id6738783076)
- そのほか: [Strava の分割](https://support.strava.com/hc/articles/221033867-Activity-Split-Tool)、[Strava の写真](https://support.strava.com/en-us/articles/15401859-how-do-i-add-videos-and-photos-to-my-activity)、[Instagram](https://www.popsci.com/technology/delete-photo-instagram-carousel/)、[Airbnb](https://www.airbnb.com/help/article/477)、[Fitbit の相談](https://community.fitbit.com/t5/Sleep-Well/Sleep-log-was-split-in-two/td-p/4607308) [検]、[Swarm](https://support.foursquare.com/hc/en-us/articles/12534514074012-Swarm-check-ins) [検]
