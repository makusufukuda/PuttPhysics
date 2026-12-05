# PuttPhysics 開発引き継ぎ — 2026年12月5日

## 1. 保存状態
- 作業場所: `~/Developer/putt_physics_build_test`
- ブランチ: `feature/native-analysis-speedup`
- GitHub: https://github.com/makusufukuda/PuttPhysics.git
- 最新コミット: `7b8a9aa` — Connect white ball initial setup and improve preview controls
- push 成功確認済み（ea46df6..7b8a9aa）。2ファイル、+228/-21。
- `git diff --check` 問題なし、`flutter analyze lib` 問題なし。
- 未追跡バックアップ・検証画像・実験テストはMacに残す。git add . / git clean は使用しない。

## 2. 本日の完了内容
### STEP 8-1 白ボール初期設定
- `lib/screens/frame_preview_dialog.dart`: BallType.white の場合、従来の赤黄候補描画を抑制し、手動指定した中心付近から WhiteBallInitializer.detect を実行。中心、半径、中央値誤差を表示。FrameSetupResult に ballRadius を追加。
- `lib/screens/camera_screen.dart`: 初期設定でボール種類、中心、半径、4点マーカーを保持。白ボールのプレビューは従来の BallTracker に渡す前に分岐。白ボールの動画解析には実装中メッセージを表示する暫定ガードあり。
- これらの保持は現在のアプリセッション内。永続保存は未確認。
### STEP 8-2 描画・操作改善
- onTapDown を onTapUp に変更。ただし指を離して再拡大すると誤タップで確定解除する事象が残ったため、確定ロックを追加。
- TransformationController と CustomPainter の repaint を接続。白ボール円・十字線は線幅1.5論理px、十字線は縦横各12論理pxを拡大率にかかわらず維持。円の半径は画像に追従。
- `_handleImageTap` 冒頭で `_isWhiteBall && _isBallPositionConfirmed` の場合 return。
- 既存の「白ボールの円を検出」ボタンを確定後「ボール位置を再調整」に切り替え。ボタン総数は増やさない。
- `_unlockWhiteBallPosition` は結果・エラー・確定フラグを解除し、直前の中心を赤い十字位置として保持する。
- 実機スクリーンショットで細い円、十字線、再調整ボタン、測定値保持、初期設定完了ボタン有効を確認。初期設定完了後にカメラ確認画面へ戻ることも確認。
- 再調整ボタンを押した場合の解除・再検出の個別結果、意図的なタップや全ジェスチャーの網羅的確認、赤黄モードの変更後実機回帰は未確認。

## 3. 実機測定結果
動画 IMG_2948.MOV、約234fps（以前のPTS検証234.339fps）、フレーム0。
```
WHITE BALL INITIAL FIT x=518.781 y=1322.053 radius=38.999 boundary=293 accepted=228 medianError=0.581
CONFIRMED WHITE BALL RADIUS radius=38.999px
BALL TYPE CONFIRMED type=white
CONFIRMED BALL x=518.8 y=1322.1
```
直径77.998px、輪郭採用率77.82%。中央値誤差は採用輪郭点と円の残差であり、実際の中心の絶対精度を保証しない。
4点マーカー（本日途中の確定ログ。最終再設定の座標は未取得）:
| 位置 | X px | Y px |
|---|---:|---:|
| 左奥 赤 | 374.210 | 730.182 |
| 右奥 青 | 640.068 | 740.780 |
| 左手前 緑 | 278.598 | 1724.409 |
| 右手前 オレンジ | 762.595 | 1722.737 |

## 4. テスト・既存サービス
前回コミット ea46df6 で WhiteBallDetector、WhiteBallInitializer、BallType、BallTypeDialog を追加済み。
本日初期設定接続後、描画・ロック修正前に以下44テスト合格。最終修正後は静的解析と実機確認のみ。
```bash
flutter test test/white_ball_initializer_test.dart test/white_ball_detector_test.dart test/blob_filter_test.dart test/ball_tracker_test.dart test/putter_buffer_analyzer_test.dart test/putter_tracking_session_test.dart --reporter expanded
```
- WhiteBallInitializer: 200x200 ROI、HSV S<=0.40 V>=0.65、3x3 median、最大白連結領域、輪郭抽出、外れ値除去付き円フィット。fixture結果 x509.114 y1398.964 r43.396、中央値誤差0.759px。Python参照中心との差0.703px、半径差0.309px。
- WhiteBallDetector: Python V4相当の固定半径・右上円弧・予測中心ROI探索。固定参照半径43.705で360〜369の10フレーム一致（表示精度で最大0.000px）、Mac平均約5.7ms。静止フレーム353〜359はPython側で固定中心を使用しており検出検証ではない。
- Dart初期フィットの半径を連続検出に渡す統合検証は未実施。固定半径のパース変化への対応も未検証。
- 検証用画像はMacローカルのみ。`test/fixtures/white_ball/` に frame_0000.png、frame_0353.png〜frame_0369.png、python_v4_results.csv。GitHubには未登録。新規checkoutではこれらのテストに必要な画像が不足する。
- Python元データ: `~/Pictures/putt_white_test/shaft02_frames/`、`~/Pictures/putt_white_test/tracking_shaft02_v4/results.csv`、`tracking_shaft02_v4.py`。

## 5. 次回作業（訂正版：既存実装の接続・統合検証）
STEP 8-3〜8-5 は未着手ではない。以下の基盤は実装済みであり、一から作り直さない。

| STEP | 実装済み | 残作業 |
|---|---|---|
| 8-3 | WhiteBallDetector のDart移植、Pythonとの10フレーム比較、初期中心・半径の保持 | 動画解析ループへの接続、統合検証 |
| 8-4 | BallTracker の連続追跡・予測・移動開始判定 | 白ボール検出との連携、静止時・234fpsでの検証 |
| 8-5 | PutterBufferAnalyzer、PutterTrackingSession、PerspectiveCalibration による既存速度算出・距離照合 | 白ボール追跡との連携、インパクト直前速度の実機検証 |

いずれも部分実装済み。白ボールを使った一連の動画解析はまだ完成していない。次回は既存ソースを確認して再利用する。
### STEP 8-3 実装済み白ボール検出と動画解析の接続
1. 現在のコードを確認し、未確認の再調整・再検出操作と赤黄回帰を必要に応じて検証。
2. `_analyzeRecordedVideoFrames`、`ImageInspector`、`FrameExtractor`、`BallTracker` の実装を確認。白モードの暫定ガードを外すのは検出経路を接続してから。
3. 白ボールの確定中心・半径を初期値に WhiteBallDetector を使用。赤黄モードは従来経路を維持。
4. 実PTSを用いた予測中心、BGRA ROI処理、全画像デコードの負荷を検討。まず既存fixtureで初期フィットから連続検出まで統合テスト。
5. IMG_2948.MOVで実機確認。静止時の誤検出と移動開始誤判定を重点確認。
### STEP 8-4 既存の連続追跡・移動開始判定との連携
- 既存BallTrackerは20px移動と連続検出で移動開始判定。234fpsで遅延・誤判定を検証。
- 以前の白球未対応解析では frame64 付近で誤トリガー。パターバッファとの一致0件。白検出接続後に再検証。
### STEP 8-5 既存のパターヘッド速度算出との連携・検証
- 既存 PutterBufferAnalyzer、PutterTrackingSession、PerspectiveCalibration を活用。
- ボールとパターのフレーム番号・PTS一致、接触直前の有効速度、4点マーカーによる実世界換算を確認。
- 過去動画の接触フレーム371/最接近370は別の検証例。IMG_2948.MOVに流用しない。
- 最終目標は三脚固定iPhoneでパットごとに自動測定・表示。まず録画済み動画で確立。

## 6. 次回開始コマンド（VS Code内ターミナル）
```bash
cd ~/Developer/putt_physics_build_test
git status -sb
git log -3 --oneline
flutter analyze lib
```
実機起動前にiPhoneのロックを解除し、起動完了まで維持。
```bash
flutter run -d 00008150-001D44681E46401C
```
本日Xcodeビルド成功後、CONFIGURATION_BUILD_DIR更新待ちでタイムアウト。Xcode終了・再起動後、VS Code内ターミナルから再実行して成功。ロック解除遅れが原因の可能性はあるが断定不可。
```bash
osascript -e 'tell application "Xcode" to quit'
open ios/Runner.xcworkspace
```
video_thumbnail のSwift Package Manager非対応は現時点で警告。Gitコミッター自動設定も警告でpush成功済み。
