# Library（個人用 iPhone 写真アプリ）

利用者への文はすべて日本語。コード・コマンド・固有名詞はそのまま。
報告は短く：手順などの中身はページや README に書き、チャットでは URL と要点だけを伝える（2026-12-21 の利用者の指摘「URLを提示するだけでよかった」）。

## 何か
- SideStore で配布する完全個人用の iOS 26 アプリ（審査なし）。写真・GIF・動画をアプリ内に保存し、フォルダ・詳細表示・スライドショー・編集を行う。iOS の「写真」にある物（1.2.0）も、保存せずに同じ形で見られる。画面の文では「写真アプリ」と書かず「写真」と書く（利用者の指示、2026-12-25）。
- 共有拡張（LibraryShare）は画像と動画を App Group の Inbox に置く。本体が起動時・前面に来た時に設定の「保存先フォルダ」（初期は「未分類」）へ取り込む。
- 通信は共有されたリンクの読み込み（X の投稿のプレビュー確認を含む）と、iOS に任せる iCloud の写真の読み込み・公開用の版の購入。使う間にお金がかかる物は入れない（利用者の希望）。外のサービスとの連携は足さない。X は公式の API が従量課金なので利用者がやめ（2026-12-22）、Google（1.1.0）は自分の Google Cloud を用意する手順が複雑すぎるので 1.3.0 でなくした（利用者の判断。コードは v1.2.0 のタグにある）。
- ゴミ箱など、頼まれていない機能は足さない（ロックは 1.2.0 で利用者が頼んだ）。
- デザイン（利用者の希望、2026-12-21 に変更）：ボタンや操作部品は完全に丸める（Liquid Glass のカプセル形・円形）。一度頼まれた「丸みを控えめに」（コミット bebdcac）は取り消された。四角い面（フォルダのタイルなど）は角丸を大きめにする。ナビゲーションバー・シート・メニューなどシステムが描く部品は iOS 標準のまま。詳細表示に日時は出さない。使い方を説明するだけの文言は画面に出さない（利用者が順に消すよう頼んだ）。

## 構成
- `project.yml`（XcodeGen）から `Library.xcodeproj` を生成する。xcodeproj はコミットしない。
- `Library/`：本体（App・Model・Storage・Import・Device・Lock・Pro・UI・Debug）。`Shared/`：本体と拡張の共通。`LibraryShare/`：共有拡張。
- `LibraryTests/`：単体テスト。`LibraryUITests/`：見本データ（起動引数 `-uiTestSeed`、DEBUG のみ）で画面を回りスクリーンショットを添付。
- データ：SwiftData（Application Support/Library/Library.store）＋写真ファイル（Originals・Edited、完全保護）。サムネイルは Caches。「写真」のフォルダの物は DB に入れず、GIF と共有のために写したファイルを Caches/Device に置く（500MB まで）。
- 編集は非破壊：元ファイルは変えず、`EditRecipe` を DB に、描画結果を Edited に写真は HEIC、動画は MOV、アニメーションは GIF で保存。プレビューの回転は `EditRecipe.imageOrientation`（傾きは rotationEffect）、保存は `EditRenderer.geometry`（両者の一致は単体テストで確認）。

## ビルド・確認（Mac なし）
- GitHub Actions `macos-26`：`.github/workflows/ci.yml` が生成・ビルド・単体/UI テスト・スクリーンショット・アイコン描画・Release IPA 作成まで行う。テストは matrix の 4 ジョブ（tours・flows・media・rest）に分けて同時に走らせ、Release IPA とアイコンは別ジョブ（release-build。macOS のジョブは同時に 5 つまで）。長い UI テストは ci.yml の env `TOURS`・`FLOWS`・`MEDIA` に並べ、それ以外（単体テスト・新しいテスト）は rest で走る。シミュレーターは最初に `simctl boot` を始め、ビルドの後に `bootstatus -b` で待つ（以前は起動に約 4 分かかっていた）。
- スクリーンショットは CI の artifact `screenshots-tours`・`screenshots-flows`・`screenshots-media`・`screenshots-rest`、アイコンは `icon`。`gh run download <id> -p "screenshots-*" -D F:\Claude\.cache\tmp\...` で落として確認する。落ちた UI テストは、録画（mp4）・その時の画面（`UI_Snapshot*`）・探した物の記録（`Debug_description*`）も同じ artifact に入る。
- gh は `F:\Claude\tools\gh\bin\gh.exe`、設定は `GH_CONFIG_DIR=F:\Claude\tools\gh\config`。

## iOS 26 / Xcode 26 で分かった事（CI で確認済み）
- アクセント色：アセット（AccentColor）と Info.plist の NSAccentColorName がそろっていても、部品は既定の青になった。`Shared/Palette.swift` の `Color.libraryAccent` を本体・共有拡張のルートの `.tint()` と `UIWindow.appearance().tintColor` に付ける。`Color.accentColor` は使わない（アセットとの一致は `AppearanceTests` で確認）。
- グリッドのピンチ：ScrollView に付けた SwiftUI のジェスチャー（MagnifyGesture・UIGestureRecognizerRepresentable）は効かなかった。`ScrollViewPinch` で UIScrollView に UIPinchGestureRecognizer を直接付け、同時認識はスクロールの pan だけに限る（写真のタップと同時に認識すると、ピンチで写真が開く）。
- XCUITest の `pinch`：縮める方向（scale < 1）を画面全体の要素に対して行うと指がバーに乗って効かない。写真のセル（例 `photo.4`）に対して行う。縦スクロールでは先にボタンを隠す（指の 1 本がガラスのボタンに乗ると、残りの 1 本でスクロールになった）。CI のシミュレーターでは 1 回のピンチのうち 3〜7 回分の動きしか届かず、まったく効かなかった回もあった（1.2.0 の CI で 1 回。診断では 84 回中 84 回効いた）。
- XCUITest は操作のたびに待つので、「開始から 2 秒」のような短い表示は、タップの直後にすぐ確かめる。
- 確認ダイアログ（confirmationDialog）は iOS 26 で吹き出しになり、修飾子を付けたビューを指す。画面全体に付けると尾の位置がおかしくなる（利用者が指摘）。押したボタン・メニューを開いたセルに付ける。吹き出しには「キャンセル」がなく、外側を押すと閉じる（XCUITest では `PopoverDismissRegion` を押す）。
- XCUITest：シートの子ページで `navigationBars.buttons.element(boundBy: 0)` を押すと、シートの後ろのホームのバーのボタンに当たる。戻るは `buttons["BackButton"]`。
- UIDragInteraction は持ち上げ（lift）の途中で取り消されると、`itemsForBeginning` は呼ばれても `didEndWith` が来ない。並べ替えは `sessionWillBegin` で始める（`GridInteractions`。持ち上げで始めていた時、ホームのフォルダが半透明のまま残った）。
- 押してすぐのドラッグ（`GridInteractions` の `beginQuickDrag`）は、メニューとドラッグの interaction を外して付け直し、この指の分を取り消す。付け直す順は、最初に付けた時と同じ（ドラッグが先）にしている。
- シミュレーターでは、最初のドラッグが始まらないことがある（写真は持ち上がり、UIKit がタッチを引き取る `tc` までは同じだが、指を動かしても `sys` が来ず、離した時に `liftBack`。メニューが十数秒遅れて出ることもある）。2026-12-22 の CI では、ドラッグを確かめるテストのうち、ジョブで最初の 1 つが毎回落ち、診断用のブランチでは 25 回中 2 回（最初の 1 回と、別の起動で 18 秒遅れた 1 回）だった。そのあとのドラッグは始まった。ドラッグを確かめるテストは `warmUpDragging` で 1 回ドラッグしてから確かめる。その後のドラッグ（2 秒押してから動かす方）も時々始まらないので（1.1.0・1.2.0・1.3.0 の CI で 1 回ずつ）、`dragPhoto` と `testFolderDrag` は、始まらなかった時だけ 1 回やり直す。実機では確かめていない。
- 長押しメニューを開いている間は UIDragInteraction の持ち上げが終わらない（メニューが閉じた時に liftBack が来る）。XCUITest はそれを「動きの途中」とみなし、メニューを開いたままの操作のたびに約 60 秒待つ（1.0.6 で写真のドラッグを並び順に関係なく有効にしてから、メニューを開くテストが 1 回あたり約 2 分延びた）。利用者の操作には影響しない。
- ホームのタイルの位置（`FolderTileFrames`）は、画面から消えても消さずに隠す（`hide`／`show`）。フォルダから戻った時はタイルが動かないので位置が記録し直されず、1.0.5 では戻った直後の長押しが当たらずにタップになってフォルダが開いた。
- ホームのフォルダの並べ替えの行き先は、指の下の「場所」（グリッドの何番目か、`FolderTileFrames.places`）で決める。ほかのフォルダの位置は動いた少し後に届くため、フォルダの位置で決めると並びが前後に揺れ、1 つ手前で止まった。
- DEBUG：見本データで起動した時、グリッドの操作の記録（触れた時の遅れ、長押し、メニュー、システムのドラッグ、並びの変化）を `debug.grid` に出す。要素は窓に置く（写真の一覧の中に置いた時、長押しメニューからドラッグに移れなくなった。2 回続けて起き、窓に移すと通った）。並べ替えの UI テストは毎回の記録を添付（CI の成果物の `events-*`）にし、失敗の文にも入れる。
- `ScrollPosition.scrollTo(id:anchor: .center)` で一覧の端の写真を中央へ送ると、上に空白が残ることがあった（触ると消える）。`FolderPhotosModel.revealAnchor` で、端に近い時は `scrollTo(edge:)` を使う。直した後、閉じる前後で一覧の位置が同じことを UI テストで確かめている。
- XCUITest：Form（List）の画面外の行はまだ存在しない。設定の Form は `swipeUp()` では動かなかったので、左の余白を `press(forDuration:thenDragTo:)` でなぞって送ってから探す（`reveal`）。トグルは行の中央を押すとラベルに当たるので、右端（スイッチ）を押す（`flip`）。
- XCUITest：`isHittable` は、中央が画面の下にはみ出した行でも true になる（見えているかは `frame` で確かめる）。写真アプリと写真の選択画面の写真では false なので、`coordinate(withNormalizedOffset:)` で押す。写真アプリの 1 枚表示は動画の再生中にボタンが隠れるので、共有は一覧の「Select」から行う。時刻を読み上げるスライダー（「0:04」）に `adjust(toNormalizedSliderPosition:)` は効かないので、つまみを座標でドラッグする。
- 共有シートの `excludedActivityTypes` に自分の共有拡張を入れても、iOS 26 では「Library」が出る（`ExportService`。選ぶと「未分類」に写しが増えるだけ）。その間は本体が前面のままなので、渡した物は次に前面へ来た時に取り込まれる。`testVideosComeIn` はこれを使い、共有拡張で動画を受け取れることを本体だけで確かめる。写真アプリの共有から渡して「未分類」に入ることは、2026-12-22 に別の検査で確かめた。X の共有が動画のファイルを渡すか、投稿のリンクだけかは確かめていない。
- 並び順「カスタム」は `Photo.sortIndex`、「ランダム」は `Photo.shuffleIndex`（どちらも既定値 0、小さいほど前。shuffleIndex は 1.0.4 で追加）。古いデータが開けることは `MigrationTests` で確かめている。新しく入った写真・移動してきた写真はどちらでも先頭に置く（`LibraryStore.lowest(_:in:)`）。ランダムは選ぶたびに `setPhotoSort` が並べ直す。カスタムに切り替えた時は、それまでの並び順を `setPhotoSort` が sortIndex に写す（利用者の希望：直前の並びのまま手で直せる）。並び順のメニューは Picker ではなく Toggle にしている（チェック済みの「ランダム」をもう一度選んでも並べ直すため）。
- 写真の長押しメニューと並び替え：SwiftUI の `.contextMenu` と `.onDrag` を同じセルに付けると、長押しのまま動かしてもメニューからドラッグに移らなかった（XCUITest）。`ScrollViewGridInteractions`（`UI/Components/GridInteractions.swift`。ホームのフォルダにも使う）でグリッドの UIScrollView に UIContextMenuInteraction・UIDragInteraction・UIDropInteraction を付けると、写真アプリと同じく移れた。メニューの操作はメニューが閉じてから行う（シートや確認ダイアログを出すため）。

## リリース
- `git tag v1.2.3 && git push origin v1.2.3`（または Actions の Release を手動実行）。release.yml が IPA を作り GitHub Release に置き、`source.json` の versions 先頭に追加して main に push する。
- バンドル ID：本体 `io.github.wog3366.library`、拡張 `.share`、App Group `group.io.github.wog3366.library`（SideStore が実機でチーム ID を付けて書き換える。`AppGroup.swift` が実際の ID を探す）。
- 権限を増やしたら `source.json` の `appPermissions`（entitlements と Info.plist の NS*UsageDescription）も必ず同じにする。食い違うと SideStore が導入を拒む。
- 導入ページ：`docs/index.html` を GitHub Pages（main の `/docs`）で https://wog3366.github.io/Library/ に公開（外部の読み込みなし・noindex）。ソースの追加は `sidestore://source?url=<エンコードした source.json の URL>`（SideStore 0.6.3〜0.7.0 のコードで確認）。SideStore の手順が変わったら README と一緒に直す。利用者に読ませる手順は GitHub の README ではなくこのページに書く：利用者の PC の Chrome は GitHub のページを自動翻訳し、日本語の文まで訳して意味が逆になる（README の中の `lang="ja"` は効かず、`<code>` の中だけ残る。このページは訳されない。2026-12-23 に確認）。
- LocalDevVPN は 2026-12 に App Store から削除された（どの国でも入手できない）。導入ページと README は WireGuard ＋ SideStore の EMProxy で案内している：Settings › User Customizations の「Export WireGuard Config」と「EMProxy (WireGuard) Server」（0.6.4・0.7.0 のコードで確認）。Developer Options の「Start EMProxy」（Settings を 3 本指で上へ 3 回スワイプすると出る）は、うまくいかない時の対処にだけ書いている。
- 代わりの VPN アプリは勧めない（2026-12-23 に利用者の質問で調べた。望みは「管理せず、継続して、問題なく」）：折り返しの機能（`loopback-address`）を持つアプリは Apple の締め出しの対象と見られ、sing-box は 1.14.9 で App Store 版からこの機能を外した。Clash Mi はまだ使えるが、VPN をつなぐ部品が非公開で、つないだ後に圏外になる報告（KaringX/clashmi#658）もある。手を離したい時の選択肢は、有料の Apple Developer Program（期限が 365 日になる。年 99 米ドル）。更新用アプリを一から自作する案も勧めない：無料の Apple ID で署名したアプリには VPN の機能（Network Extensions）を付けられない（Apple の「Supported capabilities (iOS)」）ので WireGuard は要るままで、サインインと署名を Apple の変更に合わせ続ける仕事だけが増える。
- 自動更新（ショートカットの「Refresh All Apps」）：公式の 0.7.0-alpha では止まるので、直した版を https://github.com/wog3366/sidestore-auto-refresh に作った（利用者の承認。入れ方・直した所・確かめた事はその README）。v1 も v2 も 2026-12-23 に利用者の iPhone で成功した。v2 は、うまくいった時に何も出さない版（利用者の希望）：成功の知らせは、ショートカットが表示する答え（`ProvidesDialog`）と、27 秒を過ぎた時・ウィジェットから更新した時の通知の 2 か所から出ていた。オートメーションの「実行時に通知」は iOS が出すので、SideStore からは消せない。止まる原因は 3 つで、どれも `DeviceEndpointNotInitialized` などと出る。①起動した直後：「Connection Config」の「Device IP」が空だと、WireGuard の握手を待たずに進む。②裏で眠っていた後：iOS が EMProxy の通信口（UDP）を取り上げても、em_proxy は作り直さない（SideStore/SideStore#1839。直す案の SideStore/em_proxy#5 は未マージ）。③②だけを直しても、握手の後に iPhone の番地を探し直さないので届かない（minimuxer と SideStore の Swift の直しも要る）。ほかに、まれに失敗する所を 2 つ直した：em_proxy は 10 回握手すると、その後はつながるまで毎回約 5 秒遅れる（boringtun の `RateLimiter` の数え直しを呼んでいない）。更新の直前の確かめは 0.25 秒を 1 回待つだけで、起動の直後で忙しいと、つながっていても全部失敗する。iOS 27 の rppairing では長くロックした後は失敗する（SideStore/SideStore#1723。アプリでは直せない）ので、きっかけは時刻より充電器がよい。更新に成功しても SideStore は裏に残り、ショートカットから閉じる手段はない。利用者の iPhone は iOS 27 以降と見られる（オートメーションがショートカットの中にある画面だった）。VPN をつないだまま SideStore だけを開き直すと、WireGuard が前の接続を約 15 秒使い続け、その間は届かない（em_proxy の記録に `NoCurrentSession`）。ショートカットは最後に VPN を切るので、ふだんは起きない。利用者に読ませる手順は導入ページの `#auto` に書き、直した版の README と一緒に直す。
- iloader の「Install SideStore (Stable)」は GitHub の latest リリース（2026-12 時点で 0.7.0-alpha）を入れる。
- 2026-11 から、SideStore の既定の On-Device Anisette（既定でオン）ではサインインできない（Apple 側の変更。-45063 など）。導入ページと README は、公式のトラブル対処「Login Errors」と同じ手順を、サインインの前に案内している：On-Device Anisette をオフ → Anisette Servers で SideStore (New)・Enable Auto Rotation をオフ → Anisette Client Configuration で Fetch → Save as Overrides → Reset adi.pb（Keep header customizations）。Anisette Servers の行は On-Device Anisette がオフの時だけ Settings に出る（0.7.0-alpha のコードで確認）。
- SideStore 0.7.0-alpha は自分の更新（7 DAYS）の最後に期限切れ前の通知を予約する（`PipelineRunner` の `ScheduleExpirationWarningNotificationOperation`）。通知が許可されていないとそこで投げ、「更新に失敗」と出る（2026-12-21 に利用者が遭遇）。導入ページで通知の許可と、やり直しの手順（`#routine`：Wi-Fi → WireGuard → SideStore を開き直す → ◯ DAYS／Update）を案内している。EMProxy は「EMProxy (WireGuard) Server」がオンなら SideStore の起動時に自動で始まる（`AppBootManager.startMinimuxer`）。
- Health Check のいちばん上（SideStore Ready／Action Required）は DDI の mount も含めて判定する（`isReady(withDDIMountCheck: true)`）。そのため JIT を使わないと「Action Required」になる。7 DAYS などの判定（`isMinimuxerReady`）は DDI を見ない。案内では Core Requirements の 4 項目を見るよう書いている（2026-12-21 に利用者が DDI の表示で迷った）。
- 無料の Apple ID で Library を入れると「App Contains Extensions」が出る。「Keep App Extensions (Register App ID for Each Extension)」を選ぶよう案内する（Remove だと共有拡張が消える）。

## バックアップ・読み込み・動き（2026-12-21、v1.0.3 で追加）
- バックアップは無圧縮の ZIP（`Storage/ZipArchive.swift` の自前の ZipWriter／ZipReader。外部の依存なし）：`Originals/<fileName>`・`Edited/<editedFileName>`・最後に `manifest.json`（`BackupManifest`。format・version・フォルダ・写真・カスタムスライドショー）。4GB を超える所だけ ZIP64。ファイル App やパソコンでそのまま開ける形にしている（CI の rest で unzip・Python・ditto が単体テストの ZIP を確かめる）。設定（UserDefaults）は含めない。
- 戻す時は今のライブラリにない ID の写真だけを足す（今のデータは変えない）。ファイルは新しい名前で取り出し、`LibraryStore.applyRestore` で記録する。記録に失敗したらファイルを消す。manifest の format が違えば「バックアップではない」、version が新しければ断る。
- 画像の上限（1.0.4 の全体検査）：取り込み・共有・復元では 1億5000万画素を超える画像を断る（`ImageFile.maxPixelCount`。形式によっては小さなサムネイルでも全体を展開し、表紙になると起動のたびに落ちるため）。復元では写真の大きさを manifest ではなくファイルから読み、編集番号は `LibraryStore.maxRevision`（1000）までにする（削除の時に編集番号の数だけサムネイルを消すため）。
- 写真が多い時の時間は `LibraryScaleTests`（1 フォルダ 4 万枚、ディスク上の DB）で測り、CI の rest の「Check the ZIP files written by the unit tests」の最後に出している。CI の機械は速さが 2 倍近く違うことがあるので、版を比べる時は 1 つのジョブで新旧を交互に測る（1.1.0 は 1.0.7 の 1.2〜1.4 倍で、4 万枚を開くのは 1.6 秒 → 1.9 秒。`Photo` に項目を 5 つ足したためと見ている）。
- 写真の読み込み（PHPicker）は `selection = .ordered` にすると、なぞって複数選ぶ操作が効かなくなる（Apple の資料）。既定のままにする。
- 一覧から詳細を開く・閉じる動きは `HeroTransitionView`（UIViewPropertyAnimator。Core Animation が主スレッドの外で描く）。SwiftUI の withAnimation で frame を動かすと、開く時の重い処理（ページャーやバーの作成）でコマが落ちた。
- 削除：一覧は「消えただけ」の時（`FolderPhotosModel.removedIndexes`）だけ withAnimation で更新し、セルの transition で縮んで消える。詳細のページャーは performBatchUpdates の deleteItems（`PagerLayout` が縮めて消す）。
- 並び順「カスタム」の長押し：UIKit のドラッグは押して約 0.43 秒で持ち上げを始め（`itemsForBeginning`）、メニューは約 0.8 秒で出る。どちらの後に動かしても UIKit のドラッグが動かす（CI の記録で確認。0.4 秒押してから動かした時も）。UIKit のメニューとドラッグは、指が少し（約 10pt）動くと長押しを取り消し、その間は自前の長押しも待たされる。そこで `ScrollViewGridInteractions` に UILongPressGestureRecognizer（0.3 秒・14pt まで許す）を足し、UIKit が取り消した後に動いたら、メニューとドラッグの interaction を付け直して取り消し、自前で写真を浮かせて動かす。
- スライドショー（1.0.4 で作り直し）：写真は `SlideshowPager`（UIKit。3 枚のページを Core Animation で動かす）。SwiftUI の DragGesture と withAnimation では、動いている途中の写真を指で止められず、短い間隔で続けたスワイプがうまく効かなかった（利用者の報告）。指が触れた瞬間に時計を止め、切り替えのフェード中なら多く見えている方の写真に揃える（1 秒間隔ではほとんどの時間がフェード中で、長押ししても次へ移っていた）。ピンチの拡大中（`isZoomed`）とアプリが前面にない間（`isAppActive`）も時計は止まる。アプリを離れると `RootView` がスライドショーを終える。タップ（0.5 秒未満・1 本指・スワイプなし）でスライダーを出す。スワイプの計算は `SlidePaging`、拡大の計算は `SlideZoom`（どちらも単体テストあり）。

## 1.0.5 で足した事（2026-12-21）
- フォルダの並び順「カスタム」：`Folder.sortIndex`（小さいほど前。新しいフォルダは先頭）。ホームで長押ししたまま動かすと `setFolderOrder` が並びを保存し、並び順を「カスタム」にする。「カスタム」では未分類も動かせる。設定で「カスタム」に切り替えた時は、それまでの並びを写す。
- カスタムスライドショーの順番：`SlideshowPreset.sortIndex`（新しいものは最後）。設定の「並べ替え」で List の `onMove` → `movePresets`。どちらの sortIndex もバックアップの manifest に入る（無い古いバックアップは 0）。
- 保存先フォルダ：設定の値（`SettingsKeys.shareDestination`、フォルダの ID）を、共有から取り込む時に `LibraryStore.shareDestination` が読む。消えたフォルダなら未分類。
- 共有拡張は `modalPresentationStyle = .overFullScreen` と透明の背景で、ガラスの正方形（`ShareCardView`）だけを出す。`NSExtensionActivationDictionaryVersion` は 2（渡された種類のどれか 1 つに対応すれば出る）。キーがない時の 1 は、渡された種類すべてに対応しないと出ず、画像と一緒に URL なども渡す X の共有に出なくなった（1.0.5。利用者の報告）。Safari の扱いは 1.3.1 の章。
- 言語（設定 › 表示 › 言語）：`Shared/AppLanguage.swift`。本体は自分の defaults の `AppleLanguages` に書き、次の起動から変わる（iOS の設定アプリの「言語」と同じ値）。共有拡張は App Group の `language` ファイルを読み、`AppLanguage.bundle`（その言語の .lproj）で文言を引く。
- 翻訳：`Shared/Localization/<言語>.lproj/Localizable.strings`（両方のターゲット）と `Library/Localization/<言語>.lproj/InfoPlist.strings`（写真の権限の説明）。キーはコードの日本語そのもの（数は %lld、文字列は %@、補間のある文の % は %%）。SwiftUI の Text・Button などの文字列リテラルは自動で引かれ、それ以外（UIKit・アラートの文・メニュー・列挙の title）は `String(localized:)`、共有拡張と Shared は `bundle: AppLanguage.bundle` を付ける。日本語を足したら 7 言語（en・zh-Hans・zh-Hant・ko・es・fr・de）にも足す。`LocalizationTests` が言語ごとのキーの一致と %lld・%@ の並びを確かめる。未分類は DB の名前ではなく、表示の時に訳す（`FolderSummary`）。
- テストは日本語で走らせる：単体テストは project.yml のスキームの test の commandLineArguments（`-AppleLanguages (ja)`。テストを載せる本体だけに届く）、UI テストは起動引数 `-AppleLanguages (ja)`。CI のシミュレーターは英語。xcodebuild の `-testLanguage` は UI テストの起動にも効くはずなので使わない（言語の UI テストが英語・ドイツ語で開き直すため）。
- 詳細表示を開く動きの途中で写真に触ると、`TouchDownObserver`（触れた瞬間に知らせて自分はすぐ失敗する認識器）で開き終える。開く間のページャーは不透明度 0.02（1% 未満だと UIKit が触れたことを下へ通す）。


## 1.0.6 で足した事（2026-12-22）
- スライドショー：始めはボタンを隠し、タップで出し入れ（`SlideshowSession.chromeVisible`、2 秒で消える。VoiceOver 中・スライダー操作中・共有や削除の間は消さない）。上は閉じると間隔のスライダー、下は詳細表示と同じ共有・再生（順番／シャッフル）・削除。今と同じ方の再生ボタンは一時停止（`isPaused`、モードはそのまま）。共有と削除の間は `setHeld` で時計だけを止める（一時停止の表示にはしない）。
- カスタムスライドショーの「終了したとき」：`SlideshowPreset.returnsToStart`（false＝その写真を開く、true＝元の画面に戻る。`AppModel.finishSlideshow`）。
- 写真一覧：並べ替えるのは並び順「カスタム」の時だけで、ほかの並び順でも長押しで写真を動かせ、離すと元の位置に戻る（`ScrollViewGridInteractions` の `dragEnabled`）。
- フォルダの表紙の固定：`Folder.coverPhotoID`（写真がフォルダを離れる・消えると `releaseCovers` が外す。バックアップの manifest にも入る）。写真の長押し「サムネイルに設定」、ホームのフォルダの長押し「サムネイル設定」（`CoverPickerView`）・「使用中のサムネイルを解除」。
- 長押しのプレビューや開く動きで写真が黒くなった（アプリが裏に回ると NSCache が空になるため）：`ImagePipeline` は表示中の画像を弱参照の表（`shown`）でも引き、プレビューの画像は `thumbnailNow`（メモリ → Caches のサムネイルを同期で読む）。メニューのプレビューは項目が見つからない時も nil にしない（nil だとグリッド全体が持ち上がる）。
- 詳細表示：ページが外れた時（`didEndDisplaying`）に拡大を戻す。共有の記号は円の中心より下に見えるので `GlassIconButton.shareSymbolLift`（大きさの 3.5%）だけ上げる。
- 設定の「フォルダの並び順」をなくした（利用者の指示）。ホームの並びは長押しで動かす「カスタム」（`setFolderOrder`）か、初期の「新しい追加順」。
- 写真編集：`EditRecipe` に傾き `angle`（度、画面で時計回り、±45°）と調整 9 項目（露出・ハイライト・シャドウ・ブラックポイント・自然な彩度・暖かみ・色合い・シャープネス・ビネット）を足した。古い記録は `init(from:)` が足りない値を既定値にして読む。切り取りの範囲は「キャンバス」（向きを直した写真を angle だけ回した外接矩形）に正規化し、傾きがなければ従来と同じ。範囲の計算（写真の上にあるか、最大の範囲、ピンチ、角と辺のドラッグ、傾けた時）はすべて `CropSpace`。
- 編集の描画：`EditRenderer.geometry` は quarter turns → 反転 → 傾き（端を `clampedToExtent` で伸ばしてから回し、キャンバスで切る）。プレビューは向きを UIImage の orientation、傾きを `rotationEffect` で表し、色とビネットだけを描き直す（ビネットは調整モードの時だけ、`previewVignette` で切り取りの中心に置く）。シャープネスの半径は写真の長辺 / 1600。
- 編集の操作：切り取り中のピンチと移動は `CropGestureLayer`（UIKit の pinch と pan を同時に認識し、指の数が変わるたびに基準を取り直す）。角と辺のドラッグ中は写真を止め（`EditorLayout.make(canvas:)`）、離すと枠が画面いっぱいに戻る。傾きのスライダーは動かし始めの範囲から計算するので、戻すと範囲も大きく戻る。

## 1.0.7 で足した事（2026-12-22）
- バーを隠すと UIKit が戻るスワイプ（端・画面内の両方）を断るので、一時的に認識器の delegate を差し替えていた。1.3.1 でこの処理を外した。
- スライドショー：上は間隔のスライダーだけ（戻るボタンはない。下へのスワイプで終わる）。設定「スライドショー中にUIを表示する」（`slideshowShowsChrome`、既定オン）がオフなら、タップしても何も出さない。一時停止の間は画面の自動ロックを止めない。
- 共有拡張：iOS 26 は拡張の画面の後ろに不透明な背景を敷くので、`clearContainers` が親のビューすべての背景を透明にする。保存が 10 秒進まない時は、触ると閉じられる。
- 空の「未分類」はホームに出さない（`FolderSummary.isShownOnHome`）。並べ替えの保存では、隠れた未分類を元の位置に残す（`homeOrder`）。保存先の選択と、写真の移動先には今までどおり出る。
- 記録のないファイル：取り込みや復元の途中で終了すると、DB にないファイルが残る。起動時に `removeUnrecordedFiles` が裏で消す（この起動より前にフォルダに入ったものだけ。DB を読めない時と、記録が 1 件もない時は何もしない）。
- 復元の途中で書き込めなくなった時（画面のロック）は、「壊れていた」と数えずに全体を中止する（`checkWritable`）。バックアップの編集の値は `EditRecipe.init(from:)` が範囲に収める。
- `backupManifest(of:appVersion:)` は全部の写真を読むので、主スレッドの外で呼ぶ。
- 並び順「カスタム」の保存は、今ある `sortIndex` の値を並べ直して使い、場所が変わった写真だけを書く。
- 4000 万画素を超える写真のデコードは 1 枚ずつ（`ImagePipeline.hugeQueue`）。小さいサムネイルは、Caches に大きいものがあればそこから作る。
- SwiftUI の `DragGesture` は、システムに取り消されると `onEnded` が来ない。後始末が要る所（`StepSlider`、切り取りの角と辺）は `@GestureState` が戻った時に行う。

## 1.1.0 で足した事（2026-12-22）
- 種類（`MediaKind`：画像・アニメーション・動画）は拡張子ではなくファイルの中身で決める（`MediaFile.inspect`）。DB には `Photo.kindRaw` と `duration`。1.0.7 までに入れた GIF は、起動時に裏で調べて直す（`olderAnimations`）。Live Photos は写真として入る。
- 読み込みと共有：渡す側が先に挙げた画像か動画を取る（`MediaFile.type(from:)`。動画にサムネイルの画像も付けるアプリでは動画、Live Photos は画像）。共有拡張は `SharedInbox.copy`（渡されている間に、隠れた名前で写す）→ `keep`（中身を確かめて本体へ渡す）。写しの日付は今にする（`copyItem` は元の日付を引き継ぎ、本体はそれを追加日にするので、古い動画が一覧の下の方に入る）。URL だけの共有には出さない（すべてのリンクの共有に Library が出てしまうため）。
- 再生：GIF は `FrameAnimator`（1 コマずつ読む。長くてもメモリは増えない）、動画は `VideoPlayback`（AVPlayer。詳細とスライドショーで 1 つずつ）を、`MediaImageView` の中で動かす（拡大・移動が写真と同じになる）。閉じる動きやフェードの前に `freeze()` で今のコマを画像にする（AVPlayerLayer は一時停止中だけコマを渡すので、先に止める）。始めは消音で、ほかのアプリの音楽を止めない。音のトラックがない 1 分までの動画は詳細でも繰り返す（X の GIF は音のない動画なので、GIF と同じにする。`goesRound`）。詳細のページは、画面の向きが変わると別のセルに移ることがあるので、並べ直した後に `updatePlayback` でつなぎ直す（動画は続きから）。画面外に出たページの GIF は `didEndDisplaying` で止める。
- 表示する種類（`Folder.showsImages`・`showsVideos`、写真一覧の並び順のメニュー）は、一覧・枚数・表紙・詳細・スライドショーのすべてに効く。
- 見本データに `-uiTestMedia` を足すと、GIF・動画のフォルダを作る（`SampleMedia` がその場で作る）。

## 1.2.0 で足した事（2026-12-22）
- 縦スクロール（`UI/Reader`）：「写真だけを表示」の代わりに、写真一覧の右下のボタンから開く（利用者の指示）。並び順・シャッフル・拡大はこの画面の間だけで、フォルダの設定は変えない。「自動で写真を拡大する」は効かない。フォルダ名は出さず、並び順のメニューに「ランダム」はない（シャッフルのボタンに任せる）。
- 写真アプリのフォルダ（`Library/Device`。`Folder.sourceRaw` が `DeviceSource`）：写真は DB に入れず、PhotoKit から直接読む。だから並び順「カスタム」はなく、バックアップ・移動先・保存先・名前の変更・削除からも外している。DB にあるのは非表示の記録だけ（`Photo.isOnline`・`isHidden`。更新すると消える）。移動すると `DeviceLibrary.save` がファイルを写し、`sourceKey` を付けて記録する：Library に保存してある物はこのフォルダに出さない（消せばまた出る）。更新のボタンは＋の場所（左下。利用者は「右下（本来＋がある部分）」と書いた）。フルアクセスの時だけ出し（「選択した写真のみ」ではアルバムを読めない）、起動時に許可を求めない。許可がまだの時に PhotoKit に触ると、iOS が許可のダイアログを出してしまう。
- 写真アプリの変化（`DeviceChanges`）：`photoLibraryDidChange` は毎回届いても、`changeDetails(for:)` がどの変化にも nil を返す起動がある（CI の記録で、ある起動では 24 回とも nil、別の起動では毎回返った。足した写真が時々フォルダに映らない原因だった）。だから知らせは合図としてだけ使い、フォルダを読む前に覚えた `currentChangeToken` の後に履歴（`fetchPersistentChanges`）があるかで、読み直すフォルダを決める。前面に来た時にも見る。
- CI で写真アプリを読む単体テスト：`simctl privacy grant photos` だけでは `.authorized` にならない。TCC.db の `auth_version` を 2 にすると読める（ci.yml の「Let Library read the Photos app」）。
- ロック（`Library/Lock`）：別の UIWindow（`LockWindow`）で全部を覆い、アプリが裏に回った時にロックする。覆うのは、その前の操作を受けなくなる時（`willDeactivate`）から：裏に回ってから覆うと、App スイッチャーに写真が映った（画面写真で見つけた）。覆いの作り方は 1.3.1 の章。設定の値と Keychain の両方がある時だけ有効（入れ直しや別の iPhone への復元で開けなくならないように）。Keychain には塩と PBKDF2 の値・間違えた回数・待つ時刻だけを置く。iOS は iPhone のロック中にアプリを裏で起動することがあり、その間は Keychain も DB も読めないので、読めない間はロックのままにし、`LibraryApp` は開いた時にもう一度だけ DB を開く。iPhone に顔が足されたら（`domainState` が変わったら）、パスコードを 1 回求める。
- Face ID の UI テスト：シミュレーターの顔の登録と、合う・合わないは Darwin の通知で起こす（`SimulatedFaceID`）。1.2.0 の CI で 1 回、スイッチを押してもオフのままだった（同じ操作を 52 回繰り返しても再現せず、原因は未確認）。スイッチは尋ねている間もオンなので、オンにならない時だけ押し直す。
- XCUITest：App スイッチャーを開いて `press(.home)` すると、ホームではなく Library に戻ることがある（裏に回らないので、ロックもされない）。裏に回すテストは、`app.state` が前面でなくなるまで押す。シミュレーターが最初のスワイプを遅れて処理し、アプリへの知らせも数秒遅れることがあるので、覆いは時間を決めずに待って確かめる（`isCoveredInAppSwitcher`）。
- 無料版と Pro（`Library/Pro`・`UI/Pro`）：`project.yml` の `LIBRARY_EDITION` が `personal`（利用者の版。Pro で、App Store に触れない）か `store`（公開用）。枚数の上限は `LibraryStore.photoLimit`・`room` で、読み込み・共有・連携フォルダからの移動・復元の 4 か所で効く。Pro でなくなっても写真は消さず、足せなくなるだけ。広告の SDK は入れていない（契約と新しい依存が要る）。公開の時に残っている事は README の「App Store で公開する時に残っていること」。
- 購入のテストは `SKTestSession` と `LibraryTests/Pro.storekit`（単体テスト）、画面は `-uiTestFree` と `PretendShop`（DEBUG のみ。UI テスト。見本の 38 枚でちょうど一杯）。iOS 26.4 以降のシミュレーターを `xcodebuild` から使うと `Pro.storekit` が届かず、商品が空になる（Apple の不具合 FB22237318。同じテストが 26.2 では通り、26.5 では商品なし）。そのため CI の rest で、26.3 以下のシミュレーターでもう一度走らせる。購入した直後の一覧（`currentEntitlements`）には載っていないことがあるので、購入と返金は知らせの中身で決める（`Pro.learn`）。

## 1.3.0 で変えた事（2026-12-25）
- 縦スクロール：縮小は写真が画面の幅いっぱいになる所まで（`smallestZoom = 1`。それより縮めた分は UIScrollView のはね返りで戻る）。ボタンは下へのスクロールで隠れ、上へのスクロールで出る（タップでも）。写真の位置ではなく指の動きで決める（`ScrollDirection`）：端のはね返りやピンチの後の戻りで、勝手に出入りしないようにするため。背景の色は、ボタンを隠しても変えない（向きが変わるたびに写真の間が白黒に入れ替わるため）。バーの出し入れの仕方は 1.3.1 の章。
- 「バックグラウンドで画面を隠す」（`SettingsKeys.hidesInBackground`、パスコードロックの画面の中）：ロックと同じ `AppLock.cover()` で覆う。パスコードがオンの間はいつも隠れるので、スイッチはオンのまま動かせない。サイドボタンで消した時は直前に覆いが外れるので、`didEnterBackground` でも覆う。
- 購入の確かめ直し：公開用の版は、起動のたびに App Store の記録を見る（`Pro.start`。入れ直した直後もここで Pro に戻る）。設定と Library Pro の画面の「購入を復元」は `AppStore.sync` で確かめ直し、結果をアラートで知らせる。
- Google 連携の後始末（`LibraryStore+Google`）：起動の時に、鍵・設定・読んだ画像と、"google." のフォルダを消す。Library に保存した写真は残る。DB の項目（`isOnline` など）の名前は、開けなくならないように変えていない。

## 1.3.1 で変えた事（2026-12-26）
- アプリの切り替え時は `CoverView` で各ウィンドウを直接黒く覆い、描画をすぐに送る。戻ったらすぐに外す。パスコードがある時だけ別の `LockWindow` にロック画面を用意する。iOS が操作を受けなくなったと知らせる前の動きは覆えない。
- 縦スクロールは `ReaderController` でナビゲーションバーの透明度だけを変える。右スワイプは UIKit が扱い、取り消したら透明度も元に戻す。透明にするだけでも上の余白が 116 → 62 pt に変わる（iPhone 17 Pro）。写真が指より先に跳ねないよう、最上部では写真が新しい端を過ぎるか止まるまで元の余白を残す（`roomOfBar`）。
- 「“Library”に保存」は画像・動画があればそちらを優先。ウェブの URL だけなら共有拡張の `ShareSaver` が一時セッションで取り寄せる。HTML の時は先頭 2 MiB で `PagePicture` が探した代表画像（og:image など）を一度だけたどる。以前の Safari 用 JavaScript は外した。Safari のログイン状態は引き継がない。
- iOS 26 の共有シートでは、共有拡張の表示名を変えても「Library」と出ることがある。戻るボタンも同名なので `shareCell` または `cellTitleLabel` を探す。Safari のテストはシミュレーター内のページを使い、画像とリンク先の代表画像が 1 枚ずつ入ったことを枚数と色で確かめる。
- シミュレーターの最初のアプリ切り替えで、画面が約 50 秒動かないことがあった。ホームを連打せず、アプリがバックグラウンドに移るまで待つ。Face ID は錠前が出た後もしばらく応答を受け付けないことがあるので、システムの「Face ID」の表示を待ってから応答を送る。
- 個人用の「無料版として表示」を外した。1.3.0 でオンにしていた人も起動時に個人用の Pro に戻る。公開用の購入・復元と、デバッグ用の `-uiTestFree` は残す。

## 1.3.2 で変えた事（2026-12-27）
- スライドショーはタップ・長押し・一時停止・共有で経過時間を保持。写真の切り替えと間隔変更の時だけリセットする。動画は最初のコマをポスターにし、切り替え中に前のコマを残す。
- 縦スクロールは通常は中央に近い動画か GIF を 1 件だけ再生。先頭と末尾は端の項目を優先。「画面内すべての動画を再生」（SettingsKeys.readerPlayAll）をオンにすると、見えている動画・GIF 全部を再生。`ReaderPositions` は再生位置だけを最大 12 件持ち、遠いものから外す。長押しのプレビューから開く詳細は縦スクロールの並びに従う。
- パスコードがない時の覆いは `didEnterBackground` から。切り替え画面で行き先を選ぶ間は見える。パスコードが有効なら `willDeactivate` から隠す。
- 共有は `MediaFile.shareTypes` でポスターより動画・GIF を優先。ファイルがない時や同じ項目のファイルが読めない時はリンクを試す。ログインやストリーミングの取得はしない。
- 動画・GIF の編集は `MotionRenderer`。時刻・倍率・切り取りなどを `EditRecipe` に保存し、常に元ファイルから書き出す。種類や長さは復元の時も編集後のファイルから読む。

## 1.3.3 で変えた事（2026-12-28）
- 縦スクロールの長押しは、プレビューを押すと UIKit の .pop と同時に詳細を用意する。閉じる時の着地点は ReaderScrollView.pageFrame。一覧・縦スクロール共通の「編集」は Library に保存したものだけに表示する。
- 動画・GIF の「長さ」で再生中は選択範囲を繰り返す。つまみを動かして再生位置が外れた時だけ新しい先頭へ移す。サイズの操作は廃止。旧版で指定した倍率は編集内容に残す。
- 「画面内すべての動画を再生」は設定の「縦スクロール」に移動。従来と同じ SettingsKeys.readerPlayAll を使う。カスタムスライドショーの「縦スクロールで開く」は SlideshowPreset.verticalScroll に保存する。以前のライブラリ・バックアップではオフ。

## 1.3.4 で変えた事（2026-12-29）
- パスコードをオンにする時は 4 桁から始める。設定済みの場合は保存した桁数を使う。設定・解除画面の背景は通常の画面と同じ systemBackground。独立した LockWindow にもアプリの外観設定を適用する。
- 詳細画面右下は「フォルダへ移動」と「削除」（端末の「写真」では「非表示」）を一つの GlassButtonGroup にまとめた。
- 複数選択の印はシステムの写真選択画面に合わせて外径を最大 21.5 pt、白枠を 1.5 pt にした。色は libraryAccent。
- X の公開投稿の共有は、動画・GIF ファイルがあればそれを優先する。リンクや文章、プレビューの静止画とリンクが届いた場合は、XPost が投稿番号だけを使って X の埋め込み表示を一時的な WKWebView で開く。ログインや外部の変換サービスは使わない。mediaDetails の動画・GIF から MP4 を高画質順に試す。X 側の形式が変わった時は readMedia と XPostTests を確認する。
