# リリース手順

この文書は、BatteryThresholdWidgetのリリースを作成するリポジトリ所有者向けの手順です。
配布先はGitHub Releasesで、リリースノートの原稿は [release-notes](../release-notes/) に保存します。

## バージョンとリリースノート

- [Semantic Versioning](https://semver.org/)に従い、`version.json` の `x.y.z` とGitタグ `vX.Y.Z` を対応させます。
- `version.json` は `x.y.z` 形式のみをサポートします。プレリリース版を導入する場合は、先にビルド側のバージョン形式チェックを拡張してください。
- 変更の規模に応じて、破壊的変更はメジャー、後方互換性のある機能追加はマイナー、後方互換性のある修正はパッチを上げます。
- `release-notes\TEMPLATE.md` をコピーし、`release-notes\vX.Y.Z.md` として今回の変更を利用者向けに記録します。該当しない見出しは削除してください。
- リリースノートファイルを `main` にコミットしてから、リリース作成スクリプトを実行します。GitHub Releaseには同じファイルの内容が登録されます。

## 公開手順

1. バージョンとリリースノートを更新し、PRをマージします。
2. PRのテストが成功してからマージし、`main` の最新コミットに対するBuildワークフローが成功したことを確認します。作業ツリーに未コミット変更がないことも確認します。
3. PowerShellから次を実行します。

   ```powershell
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
   .\scripts\Publish-Release.ps1
   ```

   GitHub CLI (`gh`) でリポジトリ所有者本人として認証済みである必要があります。スクリプトは、`main` が `origin/main` と一致すること、バージョンとノート、同一コミットの成功済みビルド成果物を確認してから実行します。

4. スクリプトはBuildワークフローの成果物から `BatteryThresholdWidget-vX.Y.Z.zip` を作成し、`vX.Y.Z` の注釈付きタグを作成・pushしてDraft Releaseに登録します。Zipはリポジトリの `dist` フォルダーに残ります。
5. GitHubのDraft Releaseを確認します。タグ、リリースノート、Zipの内容とファイル名を確認し、問題がなければ公開します。安定版を公開する場合は最新リリースとして設定してください。

スクリプトがエラーになった場合は、エラー内容を解消してから再実行してください。タグが既に作成済みでも、そのタグが現在のコミットを指し、同じタグのReleaseがまだ存在しなければ再開できます。既にDraftまたは公開済みReleaseがある場合は、重複作成せずGitHub上で内容を確認してください。

#### Releaseに登録される内容について

「Release」には、上記で作成された「配布Zip」ファイルの他に、
タグ作成時点でリポジトリの内容を含むzipファイルとtarballを
ダウンロードするためのリンクを自動的に含むことに留意してください。
これは、GitHub Release の仕様です。

https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases
> GitHub will automatically include links to download a zip file and a tarball containing the contents of the repository at the point of the tag's creation.
> 


## 配布Zip

Zipには次のファイルをルート直下に含めます。

- `BatteryThresholdWidget.exe`
- `config.json.default`
- `LICENSE`
- `README.md`
- `CONFIGURATION.md`

`config.json` は初回起動時にアプリが作成するため、配布Zipには含めません。これにより、既存環境へZipを上書き展開しても利用者の設定ファイルと衝突しません。GitHub ActionsのArtifactはビルド成果物の受け渡しに使い、利用者向けZipはReleaseのAssetsに別途登録します。GitHubが自動生成するSource codeアーカイブは配布Zipの代わりではありません。

## 所有者チェックについて

スクリプトはGitHub CLIで認証されたアカウントがリポジトリの所有者であることを確認します。リリースを作成する権限そのものはGitHub側で管理されるため、スクリプトのチェックを変更・回避しても、書き込み権限のないアカウントは公開できません。認証情報を共有せず、所有者アカウントを保護してください。

このチェックは通常の実行経路に対するガードであり、リポジトリ内のスクリプト自体を改変して実行することまでは防ぎません。所有者だけがReleaseを作成できる状態を保つには、GitHubのリポジトリアクセス設定でも、他の利用者に書き込み権限を付与しないでください。
