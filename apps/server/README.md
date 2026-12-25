# HONOME サーバー

> **状態: 決めた**。段 1 のログインとアカウントの API。手元では Node と PGlite で動く。経緯は末尾。

要求・応答の形は [共有 API 契約](../../packages/api/README.md)、認証、保存、期限の決まりは [サーバーとデータ](../../docs/tech/server.md) にある。

## 手元で起動する

```sh
mise exec -- pnpm install --frozen-lockfile
mise exec -- task server
curl -fsS http://localhost:8787/v1/health
```

iOS のアプリは `https` の宛先しか受けないので、アプリからつなぐときは `https` の中継を前に置き、その宛先を `HONOME_API_BASE_URL_DEVELOPMENT` に書く。ポートは `HONOME_SERVER_PORT` で変更できる。起動時に移し替えと文書の登録を行う。アカウント、同意、設定は終了時に消える。ログインに使う手元専用の署名鍵は git の管理外の `.wrangler/` に生成する。

### 手元のログイン

`POST /v1/auth/attempts` を呼んで得た `nonce` を渡す。発行されるトークンを同じ試みの `POST /v1/auth/google` の `idToken` に入れる。同じ `SUBJECT` でログインすると、メールアドレスが変わっても同じアカウントに入る。

```sh
mise exec -- task server:token -- "$nonce" local-account local@example.com
```

試みの `secretHash` は、端末が作った秘密の **32 バイトそのもの**を SHA-256 でハッシュし、パディングのない base64url にした値。`attemptSecret` には元の 32 バイトの base64url を送る。共通ヘッダと本文の見本は [サーバーとデータの API](../../docs/tech/server.md#api) と [共有の通信例](../../packages/api/examples/) にある。

### 本物の Google でログインする

`GOOGLE_CLIENT_IDS` に受け付けるクライアント ID を渡して起動すると、テスト用のトークンに加えて、Google が発行した ID トークンを受ける。渡さなければ、Google のトークンはすべて断る。値は `apps/ios/Config/Local.xcconfig` の `HONOME_GOOGLE_CLIENT_ID_DEVELOPMENT` と同じ。8787 をほかの道具が使っているときは、`HONOME_SERVER_PORT` でポートを変える。

```sh
GOOGLE_CLIENT_IDS="<クライアント ID>" HONOME_SERVER_PORT=8790 mise exec -- task server
```

### 開発専用の操作

| 道                                     | 認証             | 操作                                                             |
| -------------------------------------- | ---------------- | ---------------------------------------------------------------- |
| `PUT /v1/dev/config/min_build.ios`     | 開発管理トークン | `{"value": 500}` で最低ビルド番号を変更する                      |
| `PUT /v1/dev/config/paid_gate.enabled` | 開発管理トークン | `{"value": true}` で有料の入口を閉じる                           |
| `GET /v1/dev/gated`                    | アクセストークン | 有料の入口を確かめる                                             |
| `POST /v1/dev/sessions/current/revoke` | アクセストークン | いまのセッションを取り消す                                       |
| `POST /v1/dev/accounts/current/email`  | アクセストークン | `{"email":"changed@example.com"}` でサーバーのアドレスを変更する |

設定の変更は 15 分で切れる。`{"value": null}` で解除できる。管理トークンは `Authorization: Bearer …` で送る。手元で `DEV_ADMIN_TOKEN` を指定せずに起動した場合は、ループバック用の固定値 `honome-local-admin` を使う。

```sh
mise exec -- task server:dev-config -- min_build.ios 500
mise exec -- task server:dev-config -- min_build.ios null
```

`X-HONOME-Fault` には `unavailable`、`slow=20000`、Google ログインの道では `google-rejected` を渡せる。開発の Worker では `TEST_GOOGLE_JWKS` に検証用の公開鍵セット、`TEST_GOOGLE_CLIENT_IDS` にテスト用の audience を指定すると、テスト発行元のトークンを受けられる。

## 検査

```sh
mise exec -- task check
mise exec -- task typecheck
mise exec -- task test
mise exec -- task test:server:postgres
mise exec -- pnpm --filter @honome/server dry-run
```

競合テストは `HONOME_TEST_DATABASE_URL` が指す使い捨ての PostgreSQL 17 で専用スキーマを作る。2 本の接続でトランザクションを進め、別の接続から実際にロックを待っていることを確認する。CI は公式の `postgres:17.7` のサービスコンテナを使う。Workers の dry-run は本番向けのバンドルと設定を検査する。

## データベースの準備

専用データベースで [ロールの SQL](../../infra/db/roles.sql) を適用する。初回は管理者でロールを用意する。移し替え、表の権限付与、文書登録はこの順で `migrator` が行う。次のコマンドには、`migrator` のメンバーである接続用のロールの `DATABASE_URL` を環境から渡す。

```sh
PGOPTIONS='-c role=migrator' mise exec -- pnpm --filter @honome/server migrate
PGOPTIONS='-c role=migrator' mise exec -- pnpm --filter @honome/server exec node scripts/grant-database.ts
PGOPTIONS='-c role=migrator' mise exec -- pnpm --filter @honome/server register-documents
```

Worker は環境ごとに `DATABASE` (Hyperdrive) を受け取る。Hyperdrive の問い合わせキャッシュは無効にし、本番は `app`、開発は `app_development` を使う。受け付ける Google のクライアント ID は `GOOGLE_CLIENT_IDS` にカンマ区切りで渡す。App Store で配る版を扱うときは `UPDATE_URL` に `https://apps.apple.com` の案内先を設定する。設定がないか行き先が異なると、サーバーはその版の要求を設定不備として受け付けない。開発の管理操作には `DEV_ADMIN_TOKEN` を設定する。

## 経緯

- 2026-12-23: 手元のサーバーを、`GOOGLE_CLIENT_IDS` を渡すと本物の Google の ID トークンも受ける形にした。前はテスト用のトークンだけ。
- 2026-12-22　段 1 のサーバー、手元の起動、PGlite と PostgreSQL の検査を追加した。

## 開発環境の配備

- 開発用 DB の管理者で `infra/db/roles.sql` を流してから、専用のログインを `migrator` と `app_development` に結びます。最初は `migrator` を引き受ける接続で `DATABASE_URL` を渡し、`pnpm --dir apps/server exec node --env-file=.dev.vars.migration scripts/migrate.ts` を流します。同じ接続で `scripts/grant-database.ts`、`scripts/register-documents.ts` を続けて流します。
- Cloudflare の開発アカウントに、非公開の Standard バケット `honome-dev-photos`（場所の希望 APAC）と Hyperdrive `honome-dev-db` を作ります。Hyperdrive は `app_development` を継承する接続で PostgreSQL の直接ポート 5432 を使い、クエリキャッシュを無効にします。
- GitHub の `development` 環境には main からの配備だけを許可します。設定をそろえたらリポジトリ変数 `DEV_DEPLOY_ENABLED` を `true` にします。変数に `DEV_HYPERDRIVE_ID`、シークレットに `CLOUDFLARE_ACCOUNT_ID`、`CLOUDFLARE_API_TOKEN`、`DEV_MIGRATOR_DATABASE_URL`、`DEV_GOOGLE_CLIENT_IDS`、開発用の設定を切り替える場合は `DEV_ADMIN_TOKEN` を置きます。Cloudflare のトークンは開発アカウントの Workers 配備用に絞ります。写真用 Worker は Service Binding 専用で、R2 のアクセスキーは不要です。
- `pnpm --filter @honome/server exec node scripts/deploy-development.ts --dry-run` は鍵なしで移行のロックと 4 つの Worker の設定を検査します。CI が通った main は DB の移行 → 表の権限 → 同意文書 → `honome-photos-dev` → `honome-api` → `honome-photo-eraser-dev` → `honome-usage-eraser-dev` の順に配備します。消去用には `photo_eraser` の接続を使う別の Hyperdrive ID を `DEV_PHOTO_ERASER_HYPERDRIVE_ID` に指定します。開発での手動実行と本番の定時設定は[写真の消去を動かす](../../docs/tech/server.md#写真の消去を動かす)を参照してください。API の日次の期限処理は UTC 19 時です。使い方の期限処理は `usage_eraser` の接続を使う別の Hyperdrive ID を `DEV_USAGE_ERASER_HYPERDRIVE_ID` に指定し、UTC 19:23 に動かします。
