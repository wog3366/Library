# Library

自分専用の iPhone 写真アプリです。写真アプリとは別に、端末の中だけ（オフライン）で写真をフォルダに整理して眺めます。App Store の審査は通さず、[SideStore](https://sidestore.io) で自分の iPhone に入れて使います。

- 対応：iPhone、iOS 26 以降（ライト／ダーク両対応、Liquid Glass のデザイン）
- 通信：一切しません（ネットワークのコードがありません）

## できること

| 画面 | 内容 |
| --- | --- |
| ホーム | フォルダの一覧（正方形のサムネイル、右下に枚数）。上部に設定ボタンとカスタムスライドショーのボタン。並び順は設定で変更（初期は「新しい追加順」） |
| フォルダ | 正方形のサムネイル。初期 4 列、ピンチで 1〜10 列。右上の「選択」で複数選択して書き出し・移動・削除 |
| 詳細表示 | タップした位置から写真が広がる。ピンチ・ダブルタップで拡大、左右で前後の写真、下にスワイプで閉じる。右上「編集」、下に書き出し・読み込み・スライドショー（順番／シャッフル）・削除 |
| スライドショー | 指定の秒数で自然に切り替わり、最後まで行くと最初に戻る（シャッフルは周ごとに並べ直し）。左右スワイプで前後（秒数は最初から）、触れている間は止まる、下スワイプで終了してその写真の詳細表示へ。開始から 2 秒だけ上部に間隔のスライダーが出て、その回だけ変更できる |
| カスタムスライドショー | 設定 → 「新しいスライドショーを作成」で名前とフォルダの組み合わせを決める。ホームのボタンを長押しで編集 |
| 編集 | 切り取り（自由・正方形・4:3 など）、左 90° 回転、左右反転、明るさ・コントラスト・彩度。元の写真は残り、いつでも「オリジナルに戻す」ことができる |
| 読み込み | 写真アプリから選択。設定「読み込み後に写真アプリから削除」をオンにすると、読み込んだ元の写真を削除（iOS の確認あり） |
| 共有から保存 | Safari や X で画像を長押し → 共有 → 「Library」。自動で保存され「未分類」フォルダに入る |

スライドショーの間隔：1・2・3・5・10・20・30・45・60・180 秒、自動遷移なし。

## はじめて入れる（Windows の PC を使う）

**スマホで開く導入ページ：<https://wog3366.github.io/Library/>**（各ダウンロード先へのリンクと、ボタン 1 つで SideStore に Library を追加するリンクがあります）

PC が要るのは SideStore を入れる最初の 1 回だけです。以下は 2026 年 12 月時点の [SideStore の公式ドキュメント](https://docs.sidestore.io/docs/installation/prerequisites) に沿った手順です。ただし公式ドキュメントが使う LocalDevVPN は 2026 年 12 月に App Store から削除されたため、SideStore のコミュニティが案内している WireGuard を代わりに使います（設定の項目名は SideStore 0.6.4・0.7.0 のソースコードで確認）。

### 用意するもの
1. iPhone に **WireGuard**（[App Store](https://apps.apple.com/app/wireguard/id1441195209)）。入れるだけでよく、設定は下の手順で行う。
2. PC（Windows の 64 ビット版）に **iTunes**（Microsoft Store 版より [Apple から直接ダウンロードする版](https://www.apple.com/itunes/download/win64) が推奨）
3. PC に **iloader**（[Windows 用 MSI](https://github.com/nab138/iloader/releases/latest/download/iloader-windows-x64.msi)。公式の配布先は GitHub と iloader.app だけ）
4. Apple ID（無料のもので可。普段使いと別の ID でも構いません）と Wi-Fi（モバイル通信では入れられません）

### SideStore を入れる
1. iPhone を USB で PC につなぎ、iPhone に出る「このコンピュータを信頼しますか？」で「信頼」。
2. PC で iloader を開き、Apple ID でサインインし、iPhone を選んで **Install SideStore (Stable)** を実行。
3. iPhone の **設定 › 一般 › VPN とデバイス管理** で、「デベロッパ App」の自分の Apple ID を開いて「信頼」。再起動を求められたら許可してパスコードを入れる。
4. **設定 › プライバシーとセキュリティ › デベロッパモード** をオンにして再起動（初回のみ）。
5. サインインに使う設定（Anisette）を変える。2026 年 11 月に Apple 側が変わり、SideStore の最初の設定（On-Device Anisette がオン）のままではサインインできない（公式のトラブル対処「Login Errors」と同じ手順。項目名は SideStore 0.7.0-alpha のコードで確認）。
   1. SideStore を開く（通知の許可を求められたら **許可**。許可しないと 11 の 7 DAYS が失敗する）。**Settings › User Customizations** で **On-Device Anisette** をオフにし、**Restart Now**。SideStore を開き直す。
   2. **Settings** の ADVANCED SETTINGS に出てくる **Anisette Servers** で「SideStore (New)」を選び、いちばん下の **Enable Auto Rotation** をオフ。
   3. **User Customizations › Anisette Client Configuration** の下の方の **Remote Server Sync** で小さな **Fetch** を押し、その下の **Save as Overrides** を押す（上の大きな Save Overrides ではない）。
   4. **User Customizations › Reset adi.pb** を押し、**Keep header customizations** に印が付いたまま **Reset & Sign Out**。
6. 同じ **User Customizations** の「EMPROXY & WIREGUARD」で **Export WireGuard Config** を押し、共有メニューで WireGuard を選んで取り込む（VPN 構成の追加を許可）。
7. 同じ所の **EMProxy (WireGuard) Server** をオンにし、求められたら SideStore を開き直す。
8. **Settings** の画面を 3 本指で上へ素早く 3 回スワイプすると、いちばん下に「DIAGNOSTICS」が出る。**Developer Options › Start EMProxy** を押す。
9. WireGuard で「SideStore」をオンにする。
10. SideStore で iloader と同じ Apple ID でサインイン（確認コードを求められたら、iPhone などに届く 6 桁のコードを入れる）。サインインすると Apple ID のデバイス一覧に Mac が増えることがあるが、Anisette のサーバーが作る架空の Mac（公式 FAQ）。
11. **My Apps** で SideStore の右の **7 DAYS** を押して更新（証明書について聞かれたら Yes か Refresh Now）。ホーム画面に戻って通知が出れば完了。

### Library を入れる
1. 導入ページの **「SideStore に Library を追加」** を iPhone の Safari で押すか、SideStore の **Sources** タブの右上の「+」で次の URL を追加します。

   ```
   https://raw.githubusercontent.com/wog3366/Library/main/source.json
   ```

2. 追加したソースの「Library」を開いて **FREE**（入手）を押す。
3. 権限（App Group と写真ライブラリ）の確認が出たら内容を確かめて続行。
4. **App Contains Extensions** と出たら **Keep App Extensions (Register App ID for Each Extension)** を選ぶ。Remove を選ぶと、Safari や X の共有から保存する機能が使えなくなります。

### うまくいかない時
- サインインできない：上の 5 の設定をもう一度行い、5-2 で選ぶサーバーを「Lill q」「jkcoxson」「SideStore (Windows ADI)」などに変えて再試行（公式のトラブル対処による）。何度も失敗して Apple ID がロックされたら <https://iforgot.apple.com/> で解除する。
- 7 DAYS を押すと数秒後に失敗し、通知（notification）のことが書かれている：SideStore は更新の最後に期限切れ前のお知らせを予約し、通知が許可されていないとそこで失敗する（0.7.0-alpha の `PipelineRunner` で確認）。**設定 › 通知 › SideStore** で「通知を許可」をオンにして、下の「SideStore を使う時の手順」でやり直す。
- 入れる・更新する途中で失敗する：Wi-Fi と WireGuard の「SideStore」がどちらもオンか確かめ、**Developer Options › Start EMProxy** を押してからやり直す。
- iPhone を更新・リセットしたあとに動かない：iloader でペアリングファイルを作り直す（[公式の手順](https://docs.sidestore.io/docs/advanced/pairing-file)）。

## 更新と 7 日ごとの再署名

### SideStore を使う時の手順
入れる・更新する・再署名する時は、毎回この順に行います。iPhone を再起動したあとや、失敗してやり直す時もここから始めます（Anisette の設定・WireGuard への取り込み・サインインはやり直さなくて構いません）。
1. Wi-Fi につなぐ。
2. WireGuard で「SideStore」をオンにする。
3. SideStore が開いていたら上にスワイプして閉じ、開き直す（WireGuard をオンにしてから開く）。
4. **Settings › TECHY THINGS › Health Check** で、「Core Requirements」の項目（Network Connectivity・VPN Tunnel・Device Reachability・Pairing file）がすべて満たされているのを確かめる。下の「Developer Disk Image (DDI)」は JIT 用で Library には不要。DDI が「Not Mounted」だと上は「Action Required」になるが、そのまま進めてよい（7 DAYS の判定は DDI を見ない。0.7.0-alpha のコードで確認）。
5. **My Apps** で、アプリの右の「◯ DAYS」を押す。

- **アプリの更新**：新しい版を公開すると、SideStore の **My Apps** に「Update」が出ます。押すだけで更新され、写真やフォルダはそのまま残ります。
- **7 日ごとの再署名**：無料の Apple ID で入れたアプリは 7 日で期限が切れます。期限前に、上の手順でアプリの右の「7 DAYS」などの表示を押して更新（Refresh）してください。期限が切れてもデータは消えず、再署名すればまた開けます。

### 無料 Apple ID の制限
- 同時に入れておけるアプリは 3 つまで（SideStore 自身を含む。SideStore と Library で 2 つ使います）。
- 1 週間に作れる App ID は 10 個まで。Library は本体と共有拡張で 2 個使います。

## データについての注意

- 写真はアプリの中（端末内）にだけ保存されます。**アプリを削除すると写真も消えます。** 大切な写真は書き出して残してください。
- iCloud やパソコンへの iPhone のバックアップにはアプリのデータも含まれます（サムネイルなどのキャッシュは除く）。
- SideStore で使う **Apple ID を変えると別のアプリとして扱われ、データは引き継がれません。**
- 写真ファイルは「完全保護」で保存され、iPhone のロック中は読み取れません。共有からの保存は、ロックを解除してアプリを開いたときに取り込まれます。
- 写真ライブラリへのアクセスは、書き出した写真を写真アプリに保存するときと、「読み込み後に写真アプリから削除」をオンにしたときだけ使います。

## 新しい版を出す（開発用）

1. `main` にコードを push すると、GitHub Actions の **CI** がビルド・テスト・スクリーンショット作成を行います（Mac は不要）。
2. 版を出すときは、タグを push します。

   ```powershell
   git tag v1.0.1
   ```

   ```powershell
   git push origin v1.0.1
   ```

   または GitHub の **Actions › Release › Run workflow** に版番号と更新内容を入れて実行します。
3. **Release** ワークフローが IPA を作って GitHub Releases に置き、`source.json` に新しい版を追加します。数分後に SideStore の My Apps に更新が出ます。

## 開発メモ

- プロジェクトは [XcodeGen](https://github.com/yonaskolb/XcodeGen) の `project.yml` から生成します（`xcodegen generate`）。生成した `Library.xcodeproj` はコミットしません。
- 単体テスト：`LibraryTests/`。UI テスト：`LibraryUITests/`（起動引数 `-uiTestSeed` で見本のライブラリを作り、ライト／ダークの画面を撮ります。この見本作成は Debug ビルドにだけ入ります）。
- 権限を増やす時は、`source.json` の `appPermissions` も同じ内容にしてください。食い違うと SideStore がインストールを拒否します。
