# メラトニンの配布

## GitHub Releases

`main` に入ったコミットをApple SiliconのmacOSランナーでテストし、アドホック署名済みの検証用ZIPとSHA-256を [GitHub Releases](https://github.com/kamihicouki/melatonin/releases) にプレリリースとして公開します。バージョンは `AppInfo.plist` の `CFBundleShortVersionString` から読み取ります。同じバージョンが公開済みなら再配布をスキップします。

新バージョンでは `AppInfo.plist` と `project.yml` のバージョンとビルド番号をそろえ、XcodeGenでプロジェクトを再生成します。ZIPの検証には、ZIPと `SHA256SUMS.txt` のあるフォルダで `shasum -a 256 -c SHA256SUMS.txt` を使います。Appleの公証が必要な一般配布向けビルドを作る場合は、Developer ID Applicationでの署名と公証が別途必要です。

## Mac App Store

Appleの審査で使える公開APIのみで輝度を制御する専用スキーム `MelatoninStore` が必要です。現在公開している検証版は非公開のDisplayServicesを使うため、審査用スキームは未作成です。GitHubのリポジトリ変数 `MAC_APP_STORE_ENABLED` は、以下の条件がそろうまで `false` にします。設定ミスで有効にしても、専用スキームが存在しない段階でワークフローは止まります。

1. Mac App Store専用スキームを追加し、公開APIとApp Sandboxを使うことを確認します。アーカイブにはApp Sandboxのエンタイトルメントが必要です。既知の非公開の輝度制御シンボルが含まれるビルドはパッケージ化前に停止します。
2. App Store ConnectにmacOSアプリを登録します。バンドルIDは専用スキームのものを使い、初回の審査に必要な掲載情報、スクリーンショット、サポートURL、プライバシー情報を登録します。
3. GitHubの `mac-app-store` 環境に署名とAPIの設定を登録します。APIキーには審査提出権限が必要です。秘密鍵や証明書はソースに入れず、GitHubの環境シークレットに登録します。

| 種別 | 名前 | 内容 |
| --- | --- | --- |
| 環境変数 | `APPLE_TEAM_ID` | Apple DeveloperのチームID |
| 環境シークレット | `APP_STORE_CERTIFICATES_BASE64` | Apple DistributionとMac Installer Distributionの秘密鍵を含むパスワード付きPKCS#12をBase64化したもの |
| 環境シークレット | `APP_STORE_CERTIFICATES_PASSWORD` | PKCS#12のパスワード |
| 環境シークレット | `APP_STORE_PROFILE_BASE64` | Mac App Store配布用のプロビジョニングプロファイルをBase64化したもの |
| 環境シークレット | `ASC_KEY_ID`、`ASC_ISSUER_ID` | App Store ConnectのチームAPIキーの識別情報 |
| 環境シークレット | `ASC_KEY_BASE64` | チームAPIキーの `.p8` をBase64化したもの |

`MAC_APP_STORE_ENABLED=true` のとき、`AppInfo.plist` を更新したコミットが `main` に入ると審査提出を開始します。手動実行も `main` に限定されます。ジョブは一時キーチェーンで署名し、署名済みパッケージをアップロードして、アーカイブから取得したバージョンとビルドをApp Reviewに提出します。公開はAppleの審査通過後に自動で行われます。

[App Reviewガイドライン](https://developer.apple.com/app-store/review/guidelines/) · [App Store Connectへのアップロード](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) · [審査後の自動公開](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option/)
