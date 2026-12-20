# Library（個人用 iPhone 写真アプリ）

利用者への文はすべて日本語。コード・コマンド・固有名詞はそのまま。

## 何か
- SideStore で配布する完全個人用の iOS 26 アプリ（審査なし）。写真をアプリ内だけにオフライン保存し、フォルダ・詳細表示・スライドショー・編集を行う。
- 共有拡張（LibraryShare）は Safari や X の共有から画像を App Group の Inbox に置くだけ。本体が起動時・前面に来た時に「未分類」へ取り込む。
- ネットワークのコードは入れない。Face ID ロック・ゴミ箱など頼まれていない機能は足さない。

## 構成
- `project.yml`（XcodeGen）から `Library.xcodeproj` を生成する。xcodeproj はコミットしない。
- `Library/`：本体（App・Model・Storage・Import・UI・Debug）。`Shared/`：本体と拡張の共通。`LibraryShare/`：共有拡張。
- `LibraryTests/`：単体テスト。`LibraryUITests/`：見本データ（起動引数 `-uiTestSeed`、DEBUG のみ）で画面を回りスクリーンショットを添付。
- データ：SwiftData（Application Support/Library/Library.store）＋写真ファイル（Originals・Edited、完全保護）。サムネイルは Caches。
- 編集は非破壊：元ファイルは変えず、`EditRecipe` を DB に、描画結果を Edited/<id>-r<rev>.heic に保存。プレビューの回転は `EditRecipe.imageOrientation`、保存は `EditRenderer.geometry`（両者の一致は単体テストで確認）。

## ビルド・確認（Mac なし）
- GitHub Actions `macos-26`：`.github/workflows/ci.yml` が生成・ビルド・単体/UI テスト・スクリーンショット・アイコン描画・Release IPA 作成まで行う。
- スクリーンショットは CI の artifact `screenshots`、アイコンは `icon`。`gh run download <id> -n screenshots -D F:\Claude\.cache\tmp\...` で落として確認する。
- gh は `F:\Claude\tools\gh\bin\gh.exe`、設定は `GH_CONFIG_DIR=F:\Claude\tools\gh\config`。

## リリース
- `git tag v1.2.3 && git push origin v1.2.3`（または Actions の Release を手動実行）。release.yml が IPA を作り GitHub Release に置き、`source.json` の versions 先頭に追加して main に push する。
- バンドル ID：本体 `io.github.wog3366.library`、拡張 `.share`、App Group `group.io.github.wog3366.library`（SideStore が実機でチーム ID を付けて書き換える。`AppGroup.swift` が実際の ID を探す）。
- 権限を増やしたら `source.json` の `appPermissions`（entitlements と Info.plist の NS*UsageDescription）も必ず同じにする。食い違うと SideStore が導入を拒む。
