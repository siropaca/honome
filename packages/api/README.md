# HONOME API の契約

> **状態: 決めた**。段 1 の共有契約。API を配布したときの契約は、ここにビルドごとに保存する。経緯は末尾。

要求と応答の形は Zod で定義し、`apiJsonSchema()` で JSON Schema として書き出せる。通信の見本は `examples/` に置き、`task test` で元の Zod と書き出した形の両方で読む。認証、本文のバイト数の制限、診断のハッシュの再計算は、サーバーの処理で行う。決まりは [サーバーとデータの「API のバージョンと契約」](../../docs/tech/server.md#api-のバージョンと契約-packagesapi)。

- 標準出力への書き出しは `mise exec -- pnpm --silent --filter @honome/api schema`。
- `routes` の各キーは、`examples/<キー>.json` と対応する。本文がない場合、見本では `null` を使う。通信では本文を送らない。本文にある `updateUrl: null` は値がないことを表す。
- `auth-attempts` の要求は 2 つの形を持つ。書き出しには `attemptRequests` に形ごとのスキーマも入る。エラーの共通の形、状態番号の対応、拡張は `error` にある。

## 配布時に保存するもの

`task ios:install` でアプリを配るとき、前回から形が変わっていれば、次を `released/<ビルド番号>/` に保存してコミットする。

- `contract.json` にそのビルドの JSON Schema の書き出しを保存する。
- `examples/` にその時点の通信の見本を保存する。

保存済みのビルドの写しは書き換えない。サーバーのテストでは、`@honome/api/released` の `checkReleasedContracts(minBuild)` で、止めていないビルドの要求を現在の Zod が読めるかを確かめる。返された各経路の `examples` をサーバーにも送り、完了時の本文とエラーを `assertReleasedResponse` と `assertReleasedProblem` に渡す。古いアプリが知らない応答のキーと列挙値も読めることを含めて確かめる。

## 段 2 の同期

`records/changes` は一覧の外枠と本文を分けて読む。受信側は `entry.body` の UTF-8 を保ち、`readRecordBody` または Swift の各 `*RecordBody` で 1 件ずつ解読する。確定時には持ち主・操作 ID・本文のハッシュと、関連する操作を照合する。記録に足す欄は `body` の内側に置く。旧版で読み取れない列挙値のある本文は、原文ごと 1 件ずつ保留する。外枠の追加欄は旧版で読み飛ばす。

配布後の互換検査では、記録の本文を控えと現在の型で読み、転送ヘッダ・上限・412 の契約も照合する。

写真の PUT と取得の原本はバイナリで渡す。`binaryTransfer` が原本のヘッダと PUT の既存応答を示す。見本の `null` は JSON の欄を使わないことを表す。使い方の受付は `usageEventsEnvelope` で外枠を読み、各行を `usageEvent` で検査する。

## 経緯

- 2026-12-22　段 1 の実装で、共有契約、通信の見本、配布後の互換性を検査する仕組みを作った。
