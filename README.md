# Library

自分専用の iPhone 写真アプリです。写真アプリとは別に、端末の中だけ（オフライン）で写真・GIF・動画をフォルダに整理して眺めます。写真アプリ・Google フォト・Google ドライブの写真も、同じ形で見られます。App Store の審査は通さず、[SideStore](https://sidestore.io) で自分の iPhone に入れて使います。

- 対応：iPhone、iOS 26 以降（ライト／ダーク両対応、Liquid Glass のデザイン）
- 通信：Google と連携した時だけ、iPhone と Google の間で行います。連携しなければ一切しません（写真アプリのフォルダで、iCloud にだけある写真を表示する時は、iOS が iCloud から読み込みます）

## できること

| 画面 | 内容 |
| --- | --- |
| ホーム | フォルダの一覧（正方形のサムネイル、右下に枚数）。初期 4 列、ピンチで 2〜6 列。上部に設定ボタンとカスタムスライドショーのボタン。フォルダを長押しで名前の変更・削除・サムネイル設定（写真を選んで固定）・使用中のサムネイルを解除。長押ししたまま動かして並べ替え（並び順は「カスタム」になる。初期は「新しい追加順」）。「未分類」は写真がない間は表示しない。Google のフォルダは長押しで更新 |
| フォルダ | 正方形のサムネイル。初期 4 列、ピンチで 1〜10 列。GIF と動画は動かず、「GIF」か動画の長さが付く。写真を長押しで共有・移動・サムネイルに設定・削除。長押ししたまま動かすと、並び順「カスタム」では並べ替え、ほかの並び順では離すと元の位置に戻る。右上に並び順と「選択」（複数選択。横になぞるとまとめて選べる）で書き出し・移動・削除。下に読み込み・スライドショー（順番／シャッフル）・縦スクロール |
| 縦スクロール | 写真・GIF・動画が 1 列に、切れずに並ぶ。ピンチかダブルタップで、並んだ全部を一緒に拡大縮小。タップでボタンを出し入れ。右上の並び順とシャッフルは、この画面を閉じるまで有効（フォルダの並び順は変わらない）。左上のボタンか右へのスワイプで、見ていた写真の所の一覧に戻る。GIF は動き、動画は画面の真ん中に近い 1 本が消音で流れる |
| 並び順 | フォルダごとに追加日・撮影日の順、「ランダム」か「カスタム」。ランダムは選ぶたびに新しい順に並べ直す（もう一度選んでも並べ直す）。カスタムは切り替える直前の並びから始まり、写真を長押ししたまま動かして入れ替え、複数選択の「最初に移動／最後に移動」で選んだ順にまとめて移動。ランダムとカスタムでは、新しく入った写真・移動してきた写真が最初に並ぶ |
| 表示する種類 | フォルダごとに、並び順と同じメニューの「画像」「動画・GIF」のチェックで選ぶ。チェックした種類だけが、一覧・枚数・サムネイル・詳細表示・スライドショーに出る |
| 詳細表示 | タップした位置から写真が広がる。ピンチ・ダブルタップで拡大（別の写真に移ると元の大きさに戻る）、左右で前後の写真、下にスワイプで閉じる。右上に編集（写真アプリと同じスライダーの記号）、下に書き出し・スライドショー（順番／シャッフル）・削除 |
| GIF・動画 | 詳細表示とスライドショーで動く。動画は、詳細表示の下に再生／一時停止・再生位置・音のボタンが出る。始めは消音で、音を出すとアプリを終えるまで出る。音のない 1 分までの動画（X の GIF など）は GIF と同じように繰り返す。スライドショーでは消音で、間隔より長い動画は最後まで、短い動画は繰り返して流れる。編集はできない |
| スライドショー | 指定の秒数で自然に切り替わり、最後まで行くと最初に戻る（シャッフルは周ごとに並べ直し）。左右スワイプで前後（素早く続けても 1 回で 1 枚ずつ進む。秒数は最初から）。触れるとすぐ止まり（切り替えの途中なら、多く見えている方の写真で止まる）、離すと秒数は最初から。ピンチで拡大縮小（拡大中は止まり、次の写真は元の大きさ）。始めはボタンを隠し、写真をタップするとボタンを出し入れ（2 秒で消える。設定の「スライドショー中にUIを表示する」をオフにすると出さない）：上に間隔のスライダー（その回だけ変更）、下に詳細表示と同じ共有・スライドショー（順番／シャッフル）・削除。今と同じ方のスライドショーボタンは一時停止ボタンになる。共有・削除の間は次へ進まない。下スワイプかアプリを離れると終了してその写真の詳細表示へ（コントロールセンターを開いている間なども止まる） |
| スライドショーの設定 | 設定 → 「スライドショー」：切り替えの間隔、切り替え時間（すぐ〜3 秒）、スライドショー中にUIを表示する、自動で写真を拡大する（画面が縦向き・横向きのそれぞれで、写真が画面の何割を占めるまで拡大するかを 4〜10 割で指定。はみ出た部分は切れる） |
| カスタムスライドショー | 設定 → 「新しいスライドショーを作成」で名前とフォルダの組み合わせを決め、終了したときに「その写真を開く」か「元の画面に戻る」かを選ぶ。編集・削除も設定から。「並べ替え」でつまみを動かして順番を変える |
| 表示 | 設定の「外観モード」で iPhone と同じ・ライト・ダーク、「言語」で iPhone と同じ・日本語・English・简体中文・繁體中文・한국어・Español・Français・Deutsch を選べる（言語は Library を開き直すと変わる） |
| 編集 | 切り取り：写真をピンチ・ドラッグして拡大縮小・移動、枠の角と辺を動かす（離すと枠が画面いっぱいに戻る）、比率（自由・正方形・4:3 など）、傾き（±45°）、左 90° 回転、左右反転。調整：露出・ハイライト・シャドウ・明るさ・コントラスト・ブラックポイント・彩度・自然な彩度・暖かみ・色合い・シャープネス・ビネット。開くと切り取りの画面。元の写真は残り、いつでも「オリジナルに戻す」ことができる |
| 読み込み | 写真アプリから写真・GIF・動画を選択（フォルダの画面の「＋」。指でなぞるとまとめて選べる）。設定「読み込み後に写真アプリから削除」をオンにすると、読み込んだ元の写真を削除（iOS の確認あり） |
| 共有から保存 | 写真アプリや X などで画像・GIF・動画の共有 → 「Library」（X の画像は長押し → 共有）。Safari では画像だけを開いたページで共有ボタン → 「Library」。半透明の小窓が出て自動で保存され、「未分類」フォルダ（設定の「保存先フォルダ」で変更できる）に入る。投稿のリンクだけを渡す共有には出ないので、その時は写真アプリに保存してから読み込む |
| Google 連携 | 設定 → 「連携」の「Google」。準備の手順は <https://wog3366.github.io/Library/connect.html>。連携すると「有効にする項目」（Googleフォト・Googleドライブ・ドライブのスター付き）が出て、オンにした物のフォルダがホームに出る。中身は Google から読んで表示し、ほかのフォルダに移すと iPhone に保存される。削除の代わりに非表示があり、次に更新するまで続く。更新は、フォルダの長押しか、写真一覧の「＋」の代わりのボタンで行う。Googleドライブは「さかのぼる期間」（1週間〜1年・すべて）の分を新しい方から 1 万件まで、Googleフォトは更新のたびに Google の画面で選んだ写真（2,000 件まで）を表示する |
| 写真アプリとの連携 | 設定 → 「連携」の「写真アプリ」でフルアクセスを許可すると、Library に保存していない写真・動画も「写真アプリ」フォルダで見られる。「お気に入り」とアルバムも、オンにした物がフォルダになる。写真アプリで足した物・消した物は自動で映る。写真アプリの中身は変えない：削除の代わりに非表示があり（次に更新するまで続く）、ほかのフォルダに移すと Library にも保存される |
| パスコードロック | 設定 → 「パスコードロック」で、iPhone とは別のパスコード（6 桁か 4 桁）と、Face ID を使うかを決める。Library を開いた時と、ほかのアプリから戻った時にロック画面が出る。アプリの切り替え画面に写真は映らない。5 回続けて間違えると 1 分、その後は 5 分・15 分・60 分待つ |
| バックアップ | 設定 → 「バックアップを作成」で、写真（編集後のものも）・フォルダ・並び順・カスタムスライドショーを 1 つの ZIP ファイルにまとめ、ファイル App（iCloud Drive・このiPhone内など）に保存する。「バックアップから戻す」で選んだ ZIP から、今のライブラリにない写真だけを戻す（今の写真は変えない）。表示などの設定と、Google のフォルダは含まない |

スライドショーの間隔：1・2・3・5・10・20・30・45・60・180 秒、自動遷移なし。

## はじめて入れる（Windows の PC を使う）

**スマホで開く導入ページ：<https://wog3366.github.io/Library/>**（各ダウンロード先へのリンクと、ボタン 1 つで SideStore に Library を追加するリンクがあります）

PC が要るのは SideStore を入れる最初の 1 回だけです。手順は 2026 年 12 月時点の [SideStore の公式ドキュメント](https://docs.sidestore.io/docs/installation/prerequisites) に沿っています。ただし、公式の手順にある LocalDevVPN は App Store から削除されたため、代わりに WireGuard と SideStore の EMProxy を使います。設定の項目名は、iloader の「Install SideStore (Stable)」が入れる SideStore 0.7.0-alpha のソースコードで確かめています。

### 用意するもの
- iPhone（iOS 26 以降、パスコードを設定済み）と Wi-Fi（モバイル通信では入れたり更新したりできません）
- Windows の PC（64 ビット版）と USB ケーブル（最初の 1 回だけ）
- Apple ID（無料のもので可。普段使いと別の ID でも構いません）

### 1. WireGuard を入れる（iPhone）
[App Store](https://apps.apple.com/app/wireguard/id1441195209) から入れるだけでよく、設定は 3. で行います。SideStore がアプリを入れる時に使う VPN で、つなぐ先は iPhone の中の SideStore だけです。

### 2. SideStore を入れる（PC）
1. PC に **iTunes**（Microsoft Store 版より [Apple から直接ダウンロードする版](https://www.apple.com/itunes/download/win64) が推奨）と **iloader**（[Windows 用 MSI](https://github.com/nab138/iloader/releases/latest/download/iloader-windows-x64.msi)。公式の配布先は GitHub と iloader.app だけ）を入れる。
2. iPhone を USB で PC につなぎ、iPhone に出る「このコンピュータを信頼しますか？」で「信頼」。
3. iloader で Apple ID にサインインし、iPhone を選んで **Install SideStore (Stable)** を実行。

### 3. SideStore の初期設定（iPhone、最初の 1 回だけ）

**SideStore を使えるようにする**
1. **設定 › 一般 › VPN とデバイス管理** で、「デベロッパ App」の自分の Apple ID を開いて「信頼」（再起動を求められたら許可してパスコードを入れる）。
2. **設定 › プライバシーとセキュリティ › デベロッパモード** をオン。再起動後の確認で「オンにする」。
3. SideStore を開き、通知の許可を求められたら **許可**。SideStore は更新のたびに期限切れ前のお知らせを予約するため、通知が許可されていないと更新が失敗する（0.7.0-alpha の `PipelineRunner` で確認）。

**サインインの準備（Anisette）**：最初の設定（On-Device Anisette がオン）のままではサインインできない（2026 年 11 月の Apple 側の変更による）。公式のトラブル対処「Login Errors」と同じ手順で変える。
1. **Settings › User Customizations** で **On-Device Anisette** をオフにし、**Restart Now**。SideStore を開き直す。
2. **Settings** の ADVANCED SETTINGS に出てくる **Anisette Servers** で「SideStore (New)」を選び、いちばん下の **Enable Auto Rotation** をオフ。
3. **User Customizations › Anisette Client Configuration** の下の方の **Remote Server Sync** で小さな **Fetch** を押し、その下の **Save as Overrides** を押す（上の大きな Save Overrides ではない）。
4. **User Customizations › Reset adi.pb** を押し、**Keep header customizations** に印が付いたまま **Reset & Sign Out**。

**WireGuard とつなぐ**
1. **User Customizations** の「EMPROXY & WIREGUARD」で **Export WireGuard Config** を押し、共有メニューで WireGuard を選んで取り込む（VPN 構成の追加を許可）。
2. 同じ所の **EMProxy (WireGuard) Server** をオンにし、求められたら SideStore を開き直す。以後、EMProxy は SideStore を開くたびに自動で始まる。
3. WireGuard で「SideStore」をオンにする。

**サインインして SideStore を更新する**
1. SideStore を上にスワイプして閉じ、開き直す。
2. iloader と同じ Apple ID でサインイン（確認コードを求められたら、iPhone などに届く 6 桁のコードを入れる）。Apple ID のデバイス一覧に Mac が増えることがあるが、Anisette のサーバーが作る架空の Mac（公式 FAQ）。
3. **My Apps** で SideStore の右の **7 DAYS** を押す（証明書について聞かれたら Yes か Refresh Now）。ホーム画面に戻って通知が出れば完了。

### 4. Library を入れる（iPhone）
1. Wi-Fi につなぎ、WireGuard の「SideStore」をオンにして SideStore を開いてから、導入ページの **「SideStore に Library を追加」** を iPhone の Safari で押す。または SideStore の **Sources** タブの右上の「+」で次の URL を追加する。

   ```
   https://raw.githubusercontent.com/wog3366/Library/main/source.json
   ```

2. 追加したソースの「Library」を開いて **FREE**（入手）を押す。
3. 権限（App Group・写真ライブラリ・Face ID など）の確認が出たら内容を確かめて続行。
4. **App Contains Extensions** と出たら **Keep App Extensions (Register App ID for Each Extension)** を選ぶ。Remove を選ぶと、Safari や X の共有から保存する機能が使えなくなります。

## 使い続けるには

### SideStore を使う時の手順
アプリの追加・更新・再署名は、いつもこの順に行います。iPhone を再起動したあとや、失敗してやり直す時も同じで、初期設定をやり直す必要はありません。
1. Wi-Fi につなぐ。
2. WireGuard で「SideStore」をオンにする。
3. SideStore を開く（開いていたら上にスワイプして閉じてから開き直す。WireGuard をオンにしてから開くのが大事）。
4. **My Apps** で、アプリの右の「◯ DAYS」または「Update」を押す。

- **7 日ごとの再署名**：無料の Apple ID で入れたアプリは 7 日で期限が切れます。期限前に上の手順で「◯ DAYS」を押してください。期限が切れてもデータは消えず、再署名すればまた開けます。
- **アプリの更新**：新しい版を公開すると、SideStore の **My Apps** に「Update」が出ます。上の手順で押すだけで更新され、写真やフォルダはそのまま残ります。
- **SideStore の通知**：オフにしないでください。通知が許可されていないと、SideStore 自身の再署名が失敗します。
- **無料 Apple ID の制限**：同時に入れておけるアプリは 3 つまで（SideStore 自身を含む。SideStore と Library で 2 つ使います）。1 週間に作れる App ID は 10 個まで（Library は本体と共有拡張で 2 個使います）。

### 自動で更新する
「ショートカット」を使うと、iPhone を充電器につなぐたびに自動で更新できます。公式の SideStore 0.7.0-alpha は途中で止まるので、[直した版](https://github.com/wog3366/sidestore-auto-refresh)に入れ替えて使います。手順は導入ページの「[自動で更新する](https://wog3366.github.io/Library/#auto)」にあります。

### うまくいかない時
- サインインできない：「サインインの準備」をもう一度行い、2 で選ぶサーバーを「Lill q」「jkcoxson」「SideStore (Windows ADI)」などに変えて再試行（公式のトラブル対処による）。何度も失敗して Apple ID がロックされたら <https://iforgot.apple.com/> で解除する。
- 更新すると数秒後に失敗し、通知（notification）のことが書かれている：SideStore に通知の許可がない。**設定 › 通知 › SideStore** で「通知を許可」をオンにして、もう一度押す。
- 入れる・更新する途中で失敗する：Wi-Fi と WireGuard の「SideStore」がどちらもオンか確かめ、SideStore を開き直して再試行。直らなければ **Settings › TECHY THINGS › Health Check** で「Core Requirements」の項目（Network Connectivity・VPN Tunnel・Device Reachability・Pairing file）を確かめる。下の「Developer Disk Image (DDI)」は JIT 用で Library には不要なので、上が「Action Required」でも構わない（Health Check の判定は DDI を含むが、7 DAYS の判定は含まない。0.7.0-alpha のコードで確認）。
- Device Reachability が満たされない：WireGuard をいったんオフにしてオンに戻す。直らなければ **Settings** の画面を 3 本指で上へ素早く 3 回スワイプして出る **Developer Options › Start EMProxy** を押すか、iPhone を再起動する。
- Pairing file が満たされない、または iPhone を更新・リセットしたあとに動かない：iloader でペアリングファイルを作り直す（[公式の手順](https://docs.sidestore.io/docs/advanced/pairing-file)）。

## データについての注意

- 写真はアプリの中（端末内）にだけ保存されます。**アプリを削除すると写真も消えます。** 設定の「バックアップを作成」で ZIP ファイルを作り、iCloud Drive などアプリの外に保存しておくと、入れ直した後や別の iPhone で「バックアップから戻す」ことができます。ZIP の中の Originals（元の写真）・Edited（編集後）は、Library がなくてもファイル App やパソコンで開けます。
- バックアップを作る間・戻す間は画面が自動で消えないようにしています。iPhone をロックすると写真を読めなくなるため、終わるまで Library を開いたままにしてください。
- iCloud やパソコンへの iPhone のバックアップにはアプリのデータも含まれます（サムネイルなどのキャッシュは除く）。
- SideStore で使う **Apple ID を変えると別のアプリとして扱われ、データは引き継がれません。**
- 写真ファイルは「完全保護」で保存され、iPhone のロック中は読み取れません。共有からの保存は、ロックを解除してアプリを開いたときに取り込まれます。
- 写真ライブラリへのアクセスは、写真アプリと連携したとき、書き出した写真を写真アプリに保存するとき、「読み込み後に写真アプリから削除」をオンにしたときだけ使います。
- **Library のパスコードを忘れると、戻す方法はありません。** Face ID をオンにしてあれば、開いてバックアップを作り、Library を入れ直して戻せます。設定の「バックアップを作成」で、アプリの外にも写真を残しておくと安心です。
- Google との連携は、読むだけの許可（ドライブの閲覧、フォトで選んだ写真の閲覧）で行い、Google にある写真を変えたり消したりはできません。連携の鍵は iPhone のキーチェーンに置き、バックアップには入りません。Google から読んだ画像は iPhone に一時的に置き（500MB まで、古い物から消える）、連携を解除すると消えます。

## 新しい版を出す（開発用）

1. `main` にコードを push すると、GitHub Actions の **CI** がビルド・テスト・スクリーンショット作成を行います（Mac は不要）。テストは 4 つのジョブに分けて同時に走らせ、Release の IPA は別のジョブで作ります。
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
- 単体テスト：`LibraryTests/`。UI テスト：`LibraryUITests/`（起動引数 `-uiTestSeed` で見本のライブラリを作り、ライト／ダークの画面を撮ります。`-uiTestMedia` を足すと GIF と動画のフォルダも作ります。この見本作成と、テスト用のにせの Google は Debug ビルドにだけ入ります）。
- 権限を増やす時は、`source.json` の `appPermissions` も同じ内容にしてください。食い違うと SideStore がインストールを拒否します。
- `project.yml` の `LIBRARY_EDITION` で版を分けます。`personal`（SideStore で配る自分用）はいつも Pro で、広告も枚数の制限もなく、App Store とは通信しません。`store` は公開用で、無料版（ホームと写真一覧の下にバナー、保存は全部で 500 枚まで。連携しているフォルダは数えない）と、設定から買う Library Pro（買い切り）があります。無料版の画面は、Debug ビルドに起動引数 `-uiTestSeed -uiTestFree` を付けると見られます（お店はにせ物）。

### App Store で公開する時に残っていること

1. Apple Developer Program（有料）に入り、App Store Connect にアプリと、アプリ内課金 `io.github.wog3366.library.pro`（非消耗型・500 円）を登録する。
2. 広告会社と契約して SDK を入れ、`BannerView`（`Library/UI/Pro/ProView.swift`）にその広告を出す。広告がない時は、今の Library Pro の案内を出す。SDK が集める情報に合わせて、App のプライバシーの申告と、追跡の許可（ATT）を用意する。
3. プライバシーポリシーのページを作り、`LIBRARY_EDITION=store` でビルドして、TestFlight で本物の購入・復元・返金を確かめる。
4. Google との連携は、使う人が自分の Google Cloud を用意する今の形のままでは公開に向かない。公開用のクライアント ID を作り、Google の審査を受けるか、この機能を外す。
