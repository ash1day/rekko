# TODO

2026-12-05 の全体レビュー（自分と Fable の 2 本立て）と、公開に向けた作業をまとめたもの。
各項目の確度: 「確認済み」は SDK のヘッダ・ビルド・実行・録画ログで裏付けたもの、「読解」はコードを追っただけのもの。

## 1. 録画を失う・壊す不具合（最優先）

- [x] 録画中に Quit・ログアウト・再起動すると、その試合の動画が再生できなくなる（確認済み: 終了時の処理がない）
  - mp4 は `finishWriting` まで目次が書かれない。残った `.part1.mp4` は Recent にも自動削除にも出ない
  - `MenuBarAppDelegate` で `applicationShouldTerminate` → `.terminateLater`、`stop()` が終わってから reply する
  - 起動時に孤児の `.partN.mp4` を見つけたら知らせる。`movieFragmentInterval` で途中まで再生できるようにするかも検討（mp4 で効くかは未検証）
  - 対応: Quit・SIGTERM で録画を終えて保存してから終了する。セグメントは 2 秒ごとに断片を書く `.partN.mov`（mp4 に断片を入れると `finishWriting` が -16341 で失敗した）にし、保存時に mp4 へ remux する。クラッシュで残ったセグメントは次の起動で保存して知らせる
- [x] 失敗しても気づけない
  - 保存先のボリュームが外れていると、`/Volumes` の下にフォルダを作れず録画の開始に失敗する（確認済み）。既定の保存先に退避するか、開始前に警告する
  - 録画中に `append` が失敗しても戻り値を捨てていて、試合終了まで「録画中」のまま（`Recorder.handleVideo` / `handleAudio`）
  - `Recorder.stop()` が throw しても `finalizeSession` が正式な名前にリネームし、壊れたファイルが Recent に並ぶ
  - 通知が許可されていないと、失敗の通知が一切出ない。メニューのアイコンや状態表示でも失敗を見せる
  - 最後にサンプルが来た時刻で watchdog をかける（`lastVideoPTS` は今は診断にしか使っていない）
  - 対応: 保存先が外れていたら既定の保存先に退避して知らせる。書き込みの失敗は次のセグメントで続ける。保存の失敗はパーツを残して知らせる。問題があるとメニューバーのアイコンが警告に変わり、メニューに文面が出る。20 秒フレームが来なければ知らせる
- [x] 自動削除（`RecordingRotator`）のロジックが危うい（読解）
  - `planDeletions` は予算に入らない候補を飛ばして次を見るので、新しい大きいファイルを消して古い小さいファイルを残すことがある
  - 保存先以下のすべての `.mp4` が対象。`<yyyy-MM-dd_HHmmss>_TFT.mp4` の形だけに絞る
  - 並び順が mtime 基準。ファイル名の時刻で並べる
  - `removeItem` で即削除している。`trashItem` にする
  - `rotate()` の IO 部分にテストがない
  - 対応: 新しい順に予算に入る間だけ残し、入らなかったものとそれより古いものをすべてゴミ箱に移す。対象は録画のファイル名の形だけで、順序はファイル名の時刻。メニューの文言も「Move Old Recordings to Trash」に変えた。ゴミ箱を空にするまで容量は戻らない
- [x] 最初の映像フレームで、音声が `startSession` より先に append されうる（読解）。`sessionStarted` をロック内で立て、`startSession` をロック外で呼んでいる。映像と音声を同じ直列キューで受ける
- [x] 録画の開始に失敗すると、中身のない `.part1.mp4` が残る（読解）。`Recorder.start()` の失敗経路で `cancelWriting()` を呼ぶ

## 2. 録画の状態管理を作り直す

- [x] 入口が 5 つある（ログの edge、ストリームの停止、ウィンドウの変化、TFT の終了、手動操作）。これらが `await` をまたいで交差すると、ファイルが上書きされたり壊れたりしうる（読解、未再現）
  - `Recorder.stop()` の 2 回目の呼び出しは、1 回目の完了を待たずに return する → finalize が書き込み途中のファイルを扱う
  - セグメント再開中にリサイズ処理が別セッションを始めると、`handleStreamFailure` が古い session で上書きする
  - `.starting` 状態がなく、`startWith` が並走しうる
  - セグメント再開後にウィンドウの監視対象（windowID）を張り替えていない
- [x] イベントを 1 本の直列キューに流し、状態を 1 つの enum で持つ coordinator に切り出す。`RecorderViewModel`（約 500 行、責務 6 つ）から状態機械を外して、テストを書けるようにする
- [x] `startAuto` の「試合が終わったら打ち切る」は、ポーリングループが `startAuto` の中で止まるので、ログの edge では効かない（TFT の終了でしか効かない）

## 3. 新しい macOS への追従

- [x] 対応 OS をそろえる。`Package.swift` と `Info.plist` は 15、README は 26。27 に上げると、下の非推奨の警告が見えるようになる
- [x] `AVAssetWriter` の書き込み API が macOS 27 で非推奨（確認済み）。`inputReceiver(for:)` と `appendImmediately` / `start()`（macOS 26 以降）に移す。失敗を返すようになるので、1 の「失敗に気づけない」もここで直る
  - 注意: `expectsMediaDataInRealTime` は外せない。外すとフレームの大半が落ちる（7 節の 1 つ目）。macOS 27 の SDK では非推奨だが、最低 OS が 26 なので警告は出ない
- [x] ウィンドウを動かすたびに録画ファイルが分かれる（過去 143 回）。`SCStream.updateConfiguration` で `sourceRect` を更新すれば、移動だけなら分割しなくて済む
- [x] タイトルバーの高さが 32pt 固定（`Recorder.titleBarHeightPoints`）。今の環境では合っている（1112 − 1080）が、OS や TFT のウィンドウスタイル次第でずれる。せめて縦横比が 16:9 から外れたら警告する。対応: ウィンドウの高さと 16:9 の差が 20〜40pt ならそれをタイトルバーとみなし、それ以外は 32pt
- [x] 複数ディスプレイに対応する。`displays.first` 固定で、`sourceRect` をディスプレイ座標に変換していない（確認済み: `sourceRect` は display の論理座標）。`SCContentFilter.pointPixelScale` / `contentRect` で `NSScreen` 依存も消せる
- [x] エラーコードの説明が間違っている。コメントと README の `-3817` は「ユーザーが止めた」で、実際にログに出ているのは `-3821`（システムが止めた）。コードで分岐し、ユーザーが止めたときは自動で再開しない
- [x] 録画権限のチェック（`ScreenCapturePermission`）: アクセサリアプリなので、`runModal` の前に `NSApp.activate()` が要りそう（推測）。ダイアログの文言を今のシステム設定の名前に合わせる
- [x] 録画の画素形式を BGRA から 420v に変えると、エンコード前の変換が減る（未計測）
- 見送り: `SCRecordingOutput` はビットレートとキーフレーム間隔を指定できない。`SCClipBufferingOutput`（macOS 27）はリプレイバッファで、用途が違う

## 4. 失敗の原因が見えない

- [x] 自前のエラー型（`RecorderError` / `ConcatenatorError` / `WindowDiscoveryError`）に `.localizedDescription` を使っていて、原因が消える（確認済み: 過去の結合失敗が `ConcatenatorError error 1.` とだけ記録されていた）。`LocalizedError` に準拠させる
- [x] TFT 側のログの書式が変わると、何も言わずに録画されなくなる。TFT が動いているのにログが無い、または判定に使う行を一度も読めていないときに警告する。対応: TFT が起動して 2 分たってもログが無い、または browse の行が 1 つも無ければ、アイコンとメニューと通知で知らせる
- [x] ストリームのエラーが 3 回ログに出る（`Recorder` と `RecorderViewModel` の 2 箇所）

## 5. リファクタ・掃除

- [x] 使われていないコードを消す
  - `RecordingPaths.isTFTRecording`（LoL 時代の判定）
  - `Notifier.postSuccess`、`CLIError.usage` / `.io`、`RecorderError.streamAborted`
  - `Diagnostics.snapshot` の `expectedFrame`、`RecordingRotator.RotationOutcome`、`rotate(excluding:)`（効果がない）、`RecordingSession.startedAt`
  - `deleteLegacyRaws`（2026-04 の移行処理）。起動のたびに保存先全体を走査している
  - テストランナーの `expectThrows` / `expectThrowsKind` / `runAsync`
- [x] 古いコメントを直す: trim・upload・copy chapters への言及、LoL と Rift、もう存在しない `CLIDebug.swift`、`Diagnostics` の「ログ以外の効果はない」（実際は録画を分割する）
- [x] 置き場所を整理する: `CLI.swift` に defaults のキー、`recordingsRoot()`、`DateFormatter`、`Array[safe:]` が同居している。`RecordingsIndex.swift` は名前と中身が合っていない
  - 対応: defaults のキーと保存先は `Preferences.swift`、`DateFormatter` は `RecordingPaths.swift` に移し、`RecordingsIndex.swift` を `RecentRecordings.swift` に改名した。`Array[safe:]` は引数の解析にしか使わないので `CLI.swift` に残した
- [x] テスト
  - Swift Testing は、プラグインのパス（`-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`）を指定すれば今の Command Line Tools で動く（確認済み）。自前のランナーをやめて `swift test` に移す
  - テストの実行が本物の `~/Library/Logs/TFTRecorder/recorder.log` に書き込む。テスト中はログの出力先を差し替える
  - `TFTMatchLogTests` の `TempLog` が一時ディレクトリを消さない
- [x] 小さいもの
  - サブコマンドを打ち間違えると、メニューバーアプリがもう 1 つ起動する（`Entry.swift`）（対応済み）
  - メニューを開くたびに、メインスレッドで保存先を再帰的に走査している（対応済み: 走査をメインスレッドの外に出した）
  - `DateFormatter` のロケールとカレンダーが固定されておらず、和暦の設定だとフォルダ名が変わる（対応済み）
  - ログイン項目が「承認待ち」の状態を無視している。`SMAppService.openSystemSettingsLoginItems()` で案内する（対応済み）
  - `record --seconds` に負数を渡すとクラッシュする（対応済み）
  - `watch-log --once` が過去の edge に現在時刻を付ける（対応済み: ログの行の時刻を出す）

## 6. 公開（Rekko）

### 名前と法務

- [x] 名前を決める。仮の名前は「TFT Screen Recorder」（bundle ID `com.ash1day.tftscreenrecorder`）だった
  - 決定（2026-12-09）: **Rekko**（bundle ID `com.ash1day.rekko`、リポジトリ `ash1day/rekko`）。rec と、時間を巻き戻す LoL のチャンピオン Ekko を掛けた。GitHub・App Store・Homebrew に同名の目立つものはなかった（商標の登録は調べていない）。チャンピオン名そのものは製品名に使わない
  - Riot の方針（2026-12-05 に確認。法的な助言ではない）
    - ファンコンテンツの方針「Legal Jibber Jabber」（https://www.riotgames.com/en/legal）の 5 節: 書面のライセンスがなければ、Riot のロゴと商標はプロジェクトの中でも、サイト・広告・動画でも使えない。商標を含むドメインや SNS アカウントも取れない。「TFT」「Teamfight Tactics」が商標なら、製品名に入れるのはこれに当たりうる
    - 同じく「ゲームとアプリでの Riot の IP の使用は禁止」、App Store / Google Play での配布はライセンスか API キーが要る。このアプリは Riot のアセット（絵・ロゴ・音）を使わず、ログを読んで画面を録るだけ
    - 6 節: 公開するなら次の文を見やすい場所に出す。「[タイトル] was created under Riot Games' "Legal Jibber Jabber" policy using assets owned by Riot Games. Riot Games does not endorse or sponsor this project.」（アセットを使っていないので、後半は合わない）
    - 開発者ポリシー（https://developer.riotgames.com/policies/general、API を使う製品向け）: 「[製品名] isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties. Riot Games, and all associated properties are trademarks or registered trademarks of Riot Games, Inc.」を見える場所に出す。商標の使用は「製品の中核の価値に欠かせない場合」に限る。不公平な有利を生む製品は不可
    - ファンアプリの多くは独自の名前（CommunityDragon、Rifty など）にして、説明文で対象のゲームを書いている
  - おすすめ: 製品名には「TFT」を入れず独自の名前にし、説明に「Teamfight Tactics のための録画アプリ」と書く。どうしても入れるなら Riot に問い合わせる
  - 名前を変えるときは `AppIdentity.swift`・`Resources/Info.plist`・`Makefile`（`APP_NAME` と `BUNDLE_EXECUTABLE`）を変える（ずれていればテストが落ちる）。About と UI の文言は `AppIdentity.name` から名前を取るので、ほかに直すのは README、CI の `codesign --verify` の行、スクリーンショット
- [x] Riot の方針に照らして判断する。上の要点を読み、製品名に「TFT」を入れるか、入れるなら Riot に問い合わせるかを決める
  - 決定: 製品名に「TFT」は入れない（Rekko）。ゲーム名は説明文と免責文にだけ書く
- [x] Riot の公認ではない旨の免責文を README とアプリ（About）に入れる。文面は開発者ポリシーの定型文に合わせた
- [x] ゲームには介入しない（ログの読み取りと画面の録画だけ）ことを README に明記する
- [x] LICENSE を決める（依存ライブラリはなく、Apple のフレームワークだけ）。MIT にした
- [x] プライバシーの説明: `TFT.log` にはアカウントの識別子なども含まれるが、読むのは試合の開始・終了の行だけで、外部には何も送らないことを書く（README の Privacy）

### 名前の変更に伴う作業

- [x] bundle ID（今は `com.ash1day.tftrecorder`）、実行ファイル名、`CFBundleDisplayName`、Logger の subsystem を新しい名前にする
- [x] ログのフォルダ（`~/Library/Logs/TFTRecorder`）と既定の保存先（`~/Movies/TFTRecorder`）を新しい名前にする
- [x] 既存の設定（UserDefaults の保存先・自動削除など）を新しい bundle ID に移す。録画権限は付け直しになる
  - 対応: 名前は `AppIdentity.swift`・`Resources/Info.plist`・`Makefile` の `APP_NAME` の 3 か所（テストでそろっていることを確かめる）。初回の起動で古い bundle ID の設定を引き継ぎ、既定の保存先 `~/Movies/TFTRecorder` があればそこを使い続ける。ログイン時の起動は新しいアプリで入れ直しになる
- [x] 2 回目の改名（TFT Screen Recorder → Rekko、2026-12-09）。引き継ぎ元を `com.ash1day.tftscreenrecorder` と `~/Movies/TFT Screen Recorder` にした。最初の名前（`com.ash1day.tftrecorder`）からの引き継ぎはやめた（公開前で、使っていたのは自分だけで、引き継ぎは済んでいる）。ログは `~/Library/Logs/Rekko/`、多重起動の lock は `~/Library/Application Support/Rekko/` に変わる
- [x] `/Applications` の `TFT Screen Recorder.app` を `Rekko.app` に入れ替え、録画権限・通知・ログイン時の起動を付け直す。古いアプリは消す（ログイン項目が古いアプリを起動しないように）
  - 対応（2026-12-13）: 旧アプリはゴミ箱に移し、旧 bundle ID の録画権限の項目は `tccutil reset` で消した。初回の起動で設定 4 つ（自動録画・保存先・自動削除とその上限）が引き継がれたことをログで確かめた。ログイン時の起動は Setup からオンにした
  - 画面収録は 2026-12-13 にオンにした（開き直した後のログにエラーがない）
  - 通知も 2026-12-13 に許可した（それまでの起動では「Notifications are not allowed」だった。開き直した後のログにエラーがない）
- [x] 入れ替えた後の実際の試合で確かめる（2026-12-13〜24）。62 試合を録って 64 本を保存した（2 本多いのは下の分割）。TFT のログが残っている 12/20〜24 では、試合への参加 20 回がすべて録画の開始と対応していて、取りこぼしはない。最長 44 分の試合も 1 本のファイルで、フレーム落ちはどのセグメントも 0。自動削除は 32 本をゴミ箱に移し、フォルダは 198 GB で上限の 200 GB に収まっている

### 配布

- [x] Developer ID で署名して公証する（Apple Developer Program、Hardened Runtime、`notarytool`、staple）。今の Apple Development 証明書は期限切れで、そもそも配布には使えない
  - 対応: `scripts/release.sh` にまとめた。arm64 でビルドし（TFT 本体が arm64 だけなので x86_64 は作らない）、hardened runtime と timestamp を付けて Developer ID で署名、`notarytool submit --wait`、staple、Gatekeeper の確認、zip と SHA-256 の出力まで。`--skip-notarize` で公証の手前まで確かめられる（ad hoc の hardened runtime 版で録画できることも確認した。entitlement は要らない）
  - 要ユーザー: Apple Developer Program に登録する（年 99 USD）
  - 要ユーザー: 「Developer ID Application」の証明書を作り、秘密鍵ごとログインキーチェーンに入れる
  - 要ユーザー: 公証の資格情報をキーチェーンに保存する（`xcrun notarytool store-credentials tft-notary --apple-id … --team-id … --password <App 用パスワード>`）。そのあと `DEVELOPER_ID=… NOTARY_PROFILE=tft-notary scripts/release.sh` を実行する
- [ ] 要ユーザー: 配布形態を決める: GitHub Releases の zip / dmg、Homebrew cask
  - おすすめ: まず GitHub Releases に `scripts/release.sh` の zip を載せる。cask は `brew` の審査があるので、利用者が増えてから自分の tap で始める（release.sh が SHA-256 を出す）
- [ ] 要ユーザー: 自動アップデート（Sparkle など）を入れるか決める
  - おすすめ: 最初は入れない。Sparkle は外部の依存と、更新情報を取りに行く通信を足すことになり、README の「どこにも通信しない」と合わなくなる。入れるなら設定で切れるようにして README を直す
- [x] GitHub Actions の macOS ランナーで、ビルド・テスト・署名・公証・リリースを自動化する
  - 対応: `.github/workflows/ci.yml` で、push と PR ごとに `macos-26` のランナーで警告をエラーにしたビルド・`make test`・アプリの組み立てを行う（2026-12-06 に GitHub 上で通ることを確認した）
  - 変更（2026-12-12）: 手動で実行するときだけ走らせる（`gh workflow run CI`）。2026-12-09〜10 に 3 回続けて macOS のランナーが割り当てられず、一度も走らないまま main に失敗の印が付いた。テストはコミットの前に手元で回しているので、push ごとに走らせる意味が薄い
  - 確認: 最初は「実時間の 1080p 60 fps の入力でフレームの 95% 以上を残す」テストだけが落ちた（120 枚中 107 枚・113 枚）。ランナーは CPU が少なく、並列に走る、動画を符号化するほかのテストと CPU を取り合っていた。CI ではテストを直列に走らせる（`make test TEST_ARGS=--no-parallel`）。録画で同時に符号化するのは 1 本だけなので、そのほうが実際に近い
  - 要ユーザー: 署名・公証・リリースを CI でもやるなら、Developer ID の証明書（p12）と App Store Connect の API キーをリポジトリの Secrets に入れる。それまでは手元で `scripts/release.sh` を使う
- [ ] 要ユーザー: バージョン番号の付け方を決める（今は `0.1.0` 固定）
  - おすすめ: `CFBundleShortVersionString` は SemVer（最初の公開を `0.1.0`）、`CFBundleVersion` はリリースごとに 1 ずつ増やす整数、git のタグは `v0.1.0`。どちらも `Resources/Info.plist` にあり、release.sh はそこから zip の名前を作る
- [x] `Makefile` の `codesign --deep` を見直す。中に別のコードを含まないので `--deep` は外した

### 他人が使える状態にする

- [x] 初回起動の案内: 録画権限（今は警告を出して終了するだけ）、通知、ログイン時の起動
  - 対応: 初回の起動と、録画権限がないときに「セットアップ」ウィンドウを出す。録画権限・TFT のインストール・ウィンドウモード・TFT のログの 4 項目を 2 秒ごとに確かめ、直すための操作を添える。権限がなくても終了しない
- [x] TFT がウィンドウモードでないことを検出して案内する（`GameUserSettings.ini` の `FullscreenMode`）。セットアップに出すほか、試合の開始時にフルスクリーン・ボーダーレスなら通知する
- [x] TFT がインストールされていない、ログが見つからないときの表示
- [x] 設定画面: 保存先、自動削除、画質（ビットレート・解像度）
  - 対応: 一般・録画・保存の 3 タブ。画質は標準 10 / 高画質 16 / 最高 30 Mbps、解像度は 1080p まで（既定）/ 1440p まで / ネイティブ。Retina ディスプレイで 4K を 16 Mbps で録らないよう、既定を 1080p までにした
- [x] UI を英語と日本語に対応させる。キーは英語の文、`Resources/ja.lproj/Localizable.strings` を `make app` でアプリに入れる。訳の抜けはテストで見つかる
- [x] アプリのアイコン。対応（2026-12-13）: `scripts/make-icon.swift` で描いた。暗い藍のスクワークルに、録画の赤い点と、それを囲む反時計回りの矢印（巻き戻し）。`Resources/AppIcon.icns` を `make app` で入れ、README の冒頭に `docs/images/icon.png` を載せた。メニューバーは SF Symbols のビデオカメラのまま
- [x] 外付けディスクや単一ディスプレイなど、自分の環境の前提を外す（1 と 3 の該当項目）
  - 対応: 保存先のボリュームが外れていれば既定の保存先に退避して知らせる（1）。TFT のウィンドウがあるディスプレイを探して、その座標で切り抜く（3）。既定の保存先は `~/Movies/Rekko`
- [ ] 試合の開始から 15〜20 秒で TFT がウィンドウを広げ（1920x1050 → 1920x1112。中身は 1920x1018 → 1920x1080）、最初の十数秒だけの短いファイルが別にできる（62 試合中 2 回: 2026-12-18 23:26、12-23 02:50）。どちらも中身はロード画面（読み込みの進み具合が 54〜100%）で、試合は 2 本目に入っている
  - 案: 録画の開始から 30 秒以内に大きさが変わったら、それまでのセグメントは捨てて、同じ名前で録り直す。捨てるのはロード画面だけで、利用者には 1 試合 1 本に見える

### リポジトリ

- [x] README を利用者向けに書き直す: インストール、権限、ウィンドウモード、トラブルシューティング、スクリーンショット。非公開の tft-analyzer への言及をどうするか決める
  - 対応: 利用者向け（できること・できないこと、必要なもの、初回起動、使い方、設定、プライバシー、トラブルシューティング）と開発者向け（ビルド、偽のログでの確認、CLI、仕組み）に分けた。非公開の tft-analyzer へのリンクは外した（公開すると 404 になるため）
- [x] README にスクリーンショット（メニュー・セットアップ・設定）を載せる
  - 対応: 英語の UI をウィンドウだけ撮って `docs/images/` に置いた（ゲームの画面は映していない）。「保存」タブはホームのパスが映るので載せていない。名前を変えたら撮り直す
- [x] スクリーンショットを Rekko の名前で撮り直す。`setup.png`（Set Up …）と `menu.png`（About …）に旧名が写っていた。debug ビルドを `-AppleLanguages '(en)' -setupShown NO` で起動して撮った（Terminal の録画権限で動くので、入れたアプリの権限は要らない）。`settings-recording.png` には名前が写っていないのでそのまま
- [x] テスト用の動画（`Tests/TFTRecorderTests/Fixtures/stage1.mp4`）に、他のプレイヤーの名前が映っている。テストの中で合成した映像を作るようにして、動画ファイルは消した
  - 対応: 2026-12-06 に `git filter-repo` で全履歴からも消した。最初のコミットのメッセージにあった `Claude-Session:` の行も消した。書き換えたのは手元の履歴だけで、元の private リポジトリは `ash1day/tft-recorder-old` に改名して残し、新しく作った `ash1day/tft-recorder`（private）に push した。2026-12-09 に `ash1day/rekko` に改名した
- [x] コミット履歴の author メールを確認する。グローバルの `user.email` が個人用でないアドレスになっていて、直近のコミットはそのアドレスで作られている。公開前に履歴を書き換えるか、このリポジトリの `user.email` を設定する
  - 確認: このリポジトリには `user.email` が設定してあり、2026-12-05 時点の全コミットが同じ 1 つのアドレス（個人の Gmail）で作られている
  - 決定（2026-12-06）: Gmail のまま公開する
- [x] リポジトリを public に切り替える（`gh repo edit ash1day/rekko --visibility public --accept-visibility-change-consequences`）。2026-12-13 に切り替えた。旧 URL の `ash1day/tft-recorder` は `ash1day/rekko` に転送される。書き換え前の履歴を持つ `ash1day/tft-recorder-old` は private のまま
- [x] README の `tccutil reset Microphone` を消す（マイクは使っていない）

## 7. 公開前の Fable のレビュー（2026-12-05、2 回目）

指摘はすべて自分で確かめてから直した。「実行」は再現したもの、「読解」はコードを追って確かめたもの。

- [x] 録画の映像が 1 秒ごとにほぼ止まる（実行: d99b621 以降の録画は平均 8〜13 fps、176 秒のうち 154 秒が 0.2 秒を超える穴だった）
  - 原因: `AVAssetWriter` を新しい API（`inputReceiver(for:)` と `appendImmediately`）に移したとき、`expectsMediaDataInRealTime` を外した。新しい API でもこれが無いとエンコーダが大半のフレームで「準備できていない」と返し、フレームが落ちる（1080p60 で 120 中 35）
  - 対応: 両方の input に付け直した（macOS 27 の SDK では非推奨。最低 OS を 27 に上げるときに見直す）。実時間で 1080p60 を流して映像のサンプル数を数えるテストを足した。セグメントごとに、渡されたフレーム数と落としたフレーム数をログに残す。直したあとは TFT のロビーで 57 fps、穴なし
  - 前のテストは、フレームの間に 2 ms 待って全部入るようにしていたので、この退行を隠していた
- [x] 試合の途中で録画を続けられなくなる（ドライブが外れたなど）と、次の試合まで録らない（読解）。対応: そこまでを保存し、保存先を選び直して録画を始め直す。それも失敗したら止まって知らせる。書き込めない保存先も、外れたドライブと同じく既定の保存先に退避する
- [x] 起動時の回復が、録画以外の `*.partN.mov` を自分のセグメントとみなし、同名の `.mp4` を消す（実行）。対応: 録画の名前の形（`<yyyy-MM-dd_HHmmss>_TFT`）だけを対象にし、結合は隠しファイルに書いてから置き換える
- [x] 自動削除を ON にした瞬間、上限を選ぶ前に既定の 50 GB を超える分がゴミ箱に移る（読解）。対応: 上限はいつでも選べるようにし、ON にする・上限を下げるときは移す本数と容量を見せて確認する（キャンセルで元に戻る）
- [x] アプリが 2 つ動くと、もう一方が録画中のセグメントを回復して消す（読解）。対応: `~/Library/Application Support/Rekko/instance.lock` の flock で多重起動を防ぐ。2 つ目はログに書いて終了する
- [x] 既定の保存先に退避した録画が、回復と最近の録画の対象にならない（読解）。対応: 選んだフォルダと既定のフォルダの両方を見る（一方が他方の中にあれば外側だけ）
- [x] タイトルバーのないウィンドウ（フルスクリーン・ボーダーレス）でも上の 32 pt を切る（実行）。対応: ちょうど 16:9 のウィンドウと、ディスプレイ全体を覆うウィンドウは切らない
- [x] フレームが 1 枚も来なかったセグメントで、`finish()` が -11800 で失敗し、0 バイトのファイルと誤った失敗の通知が残る（実行）。対応: 何も書かずに消し、セッションも「録るものがなかった」として通知しない。書き込みの失敗の通知には NSError の中身（ポインタ値）を出さず、説明だけにする
- [x] 文書とコードの食い違い（読解）: About と README は「ログ 1 つを読むだけ」と書いていたが、ウィンドウモードのために TFT の設定ファイルも読む。「該当の行だけを読む」は「ログを読み、使うのは該当の行だけ」に直した。録画中の「Finder で表示」はまだ無い `.mp4` を指していたので、フォルダを開く。TFT を一度も起動していないと、セットアップの「TFT のログ」が緑になっていたので「不明」にした。自動削除が `.rounds.json` も一緒に移すことを README に書いた
- [x] 小さいもの: 自動録画の切り替えに紛れ込んでいた画質の読み直しを消した。起動したときに試合中なら、ウィンドウモードも確かめる
- [x] `SCStream` と `Recorder` が互いを持ち続ける疑い（推測）。確認: 一時的に `deinit` でログを出して CLI で録画したところ、録画の終了後に解放された。直す必要なし
- 見送り: 通知の詳細（`RecorderError` や AVFoundation のエラー）は日本語環境でも英語のまま。通知の本文は日本語の一文で、そのあとに付く詳細はファイル名やエラーコードを含む診断用の情報で、ログにも同じものが残る。訳しても読み手の助けにならない
