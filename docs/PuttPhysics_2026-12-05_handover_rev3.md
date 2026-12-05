# PuttPhysics 開発引継ぎ — 2026年12月5日 Rev.3

旧Rev.2を更新する最新版。STEP8-5-⑨-㉒：⑪-Cまで保存確認済み。実機回帰試験は一部残っている。

## 1. 保存状態
- Mac作業場所：`~/Developer/putt_physics_build_test`
- ブランチ：`feature/native-analysis-speedup`
- GitHub：https://github.com/makusufukuda/PuttPhysics.git
- 最新：`7bc8d02 Integrate adaptive white ball analysis for pre-impact putter speed`
- Push成功、HEADとoriginの追跡参照一致（0 0）、追跡対象ファイルの変更なし。
- 今回の変更は `lib/screens/camera_screen.dart` のみ（+210/-21）。diff check=0、flutter analyze lib正常。
- 未追跡のバックアップ、画像、実験テストは残す。`git add .`、`git clean` は使用しない。
- Gitコミッター自動設定警告あり。Pushには影響なし。

## 2. コミット履歴
| ID | 内容 |
|---|---|
| 7b8a9aa | 白ボール初期設定・プレビュー操作改善 |
| ff5b39b | 白ボール動画追跡・ROI診断統合 |
| 6f6f18e | 彩度上限変更・円フィット誤差追加 |
| 2996ea5 | バッファ画像による白ボール局所再解析 |
| 7559715 | 彩度自動選択 |
| 516d221 | 指定フレーム間の厳密なパター速度計算 |
| 7bc8d02 | アプリ統合・結果表示・リセット |

## 3. 設計方針・実装済み機能
最終目標：三脚固定iPhoneで毎パットのインパクト直前パターヘッド速度を自動測定・表示。まず録画済み動画で確立する。白ボールと赤黄ボールの経路を分ける。

- 初期設定：白ボールの中心・半径、4点マーカーを確定。拡大時も円・十字線の太さを維持し、確定後は誤タップを防ぐロックを使用。「ボール位置を再調整」で解除。永続保存は未確認。
- 白ボール検出：200×200 ROI、通常彩度上限0.40、明度下限0.65、3×3中央値フィルタ、右上円弧、固定半径、予測中心から探索。円残差中央値も診断に使用。
- 通常のBallTrackerは20px以上の連続移動・方向一致で暫定移動開始を判定。実PTSによる予測。既存8フレームのパター画像バッファを再利用。
- 暫定移動開始検知時、バッファを固定し彩度0.40と0.25で独立して局所再解析。直前履歴を種にし、実PTSで速度・予測を計算。欠落区間をまたぐ速度計算はしない。
- 局所判定：連続2区間5px以上かつ方向一致、静止時最大2px以下、方向変化15度以下。速度変動率は移動開始区間を除く。通常彩度を優先し、通常の変動率50%超かつ低彩度30%以下など共通区間で明確な改善がある場合に0.25採用。不確実なら未確定。フレームごとの彩度混在はしない。
- ボール移動開始N、最終静止N-1、パター計測N-2→N-1。指定した連続フレームが存在しない場合は別区間へフォールバックしない（白ボール）。赤黄は従来方式維持。
- 4点マーカーの225×760mm平面へのパース補正、移動距離と実PTSからm/s換算。非有限値を拒否。物理的な接触時刻・マーカー面とヘッドの高さの差は未検証。
- 解析開始時に旧結果をクリア。移動未検知なら計測不可を表示。例外経路の個別検証は未実施。

### 主要ソース
| ファイル（lib/以下） | 役割 |
|---|---|
| screens/camera_screen.dart | 動画解析、局所再解析呼出し、結果表示 |
| screens/frame_preview_dialog.dart | 初期設定、白ボール確定・再調整 |
| services/white_ball_detector.dart | 白ボール検出 |
| services/white_ball_initializer.dart | 初期円フィット |
| services/white_ball_frame_detector.dart | フレームROI検出 |
| services/white_ball_buffer_analyzer.dart | バッファ局所再解析 |
| services/white_ball_saturation_selector.dart | 彩度評価・採用・計測区間決定 |
| services/putter_buffer_analyzer.dart | パター追跡・exactFrameSpeed |
| models/putter_tracking_session.dart | 連続フレーム速度 |
| services/ball_tracker.dart | 通常ボール追跡 |
| services/perspective_calibration.dart | 実世界座標換算 |

## 4. IMG_2948.MOV 実機検証（240fps級）
初期円：x=518.781, y=1322.053, r=38.999px、輪郭293点中228点採用、中央値誤差0.581px。
今回の4点マーカー確定座標：
| 位置 | X | Y |
|---|---:|---:|
| topLeft | 373.598 | 724.354 |
| topRight | 635.791 | 741.671 |
| bottomLeft | 278.031 | 1720.773 |
| bottomRight | 762.508 | 1725.681 |

| 局所評価 | 0.40 | 0.25 |
|---|---:|---:|
| 有効フレーム | 8/8 | 8/8 |
| 移動開始 | 725 | 726 |
| 静止最大移動px | 0.632 | 0.632 |
| 速度変動率% | 159.203 | 21.988 |
| 共通727・728変動率% | 62.407 | 21.988 |
| 最大方向変化度 | 6.177 | 6.108 |
| 採用 | いいえ | はい |

- 暫定トリガー728、通常追跡の移動開始727、局所選択726。
- バッファ721〜728、1080×798、origin=(0,1122)。パター8/8追跡。
- 計測724→725、PTS 3085833→3090000μs、差4167μs。
- ピクセル速度2978.888px/s、補正距離7.487mm、**推定速度1.797m/s**。画面とログ一致。
- 以前の725→726では1.541m/sの例あり。今回のマーカー設定も異なるため差の全てを区間変更に帰さない。
- 画面のボール平滑化速度3.524m/sは別指標。通常追跡の彩度0.40は変更していない。
- 729〜732で通常ボール検出失敗、732で追跡終了。通常ボール速度の精度は未確認。
- 局所再解析70ms、全体22252ms（733フレーム）。読み込み9531.7ms、バッファ2191.0ms、デコード41.8ms、画像解析4023.6ms。局所解析は全体の約0.31%。リアルタイム性能全体の保証ではない。
- 元ログ：貼り付けたテキスト（1）(20261205-050142).txt。

## 5. テスト
対象20ファイル122件合格。全テスト合格ではない。過去の全テストには /tmp/puttphysics_video_test の画像不足等による失敗あり。検証画像はGitHub未登録のため新規checkoutで再現できない場合がある。

shaft02（120fps）のfixture結果：彩度0.40、移動開始360、最終静止359、計測358→359、8334μs、3552.540px/s。速度変動率は共通移動区間が1つしかなく評価不能。実機未検証、元動画正式名・iPhone保存有無は未確認。
IMG_2948 fixture：彩度0.25、移動開始726、724→725、4167μs、2978.888px/s。実機結果と一致。

```bash
flutter test \
 test/white_ball_detector_test.dart \
 test/white_ball_initializer_test.dart \
 test/white_ball_frame_detector_test.dart \
 test/white_ball_tracking_integration_test.dart \
 test/white_ball_saturation_test.dart \
 test/putter_frame_buffer_test.dart \
 test/putter_buffer_analyzer_test.dart \
 test/putter_tracking_session_test.dart \
 test/ball_tracker_test.dart \
 test/white_ball_buffer_analyzer_test.dart \
 test/white_ball_buffer_img2948_test.dart \
 test/white_ball_buffer_safety_test.dart \
 test/white_ball_saturation_selector_test.dart \
 test/white_ball_saturation_evaluation_test.dart \
 test/white_ball_saturation_integration_test.dart \
 test/putter_exact_frame_speed_test.dart \
 test/white_ball_putter_speed_integration_test.dart \
 test/marker_calibration_test.dart \
 test/perspective_calibration_test.dart \
 test/real_speed_calculator_test.dart --reporter expanded
```

## 6. Macローカル検証資料
- `~/Pictures/putt_white_test/shaft02_frames/`：shaft02の抽出画像（0、353〜369等）
- `~/Pictures/putt_white_test/tracking_shaft02_v4/results.csv`
- `~/Pictures/putt_white_test/IMG_2948_native_frames/`：421〜430のネイティブ画像
- `~/Pictures/putt_white_test/IMG_2948_impact_native_frames/`：720〜740の21画像
- `test/fixtures/white_ball/`、`test/fixtures/white_ball_img2948/`：テスト画像
- 診断用フルフレーム保存は通常OFF。必要時のみ `--dart-define=SAVE_WHITE_BALL_FULL_FRAMES=true`。

## 7. 次回再開手順（最優先：実機回帰）
今回⑪-Cまで保存済みだが、⑩の実機試験を全て完了したわけではない。IMG_2948成功時点で先行保存した。

```bash
cd ~/Developer/putt_physics_build_test
git status -sb -uno
git --no-pager log -3 --oneline
flutter analyze lib
```
最新7bc8d02を確認。iPhoneのロック解除後：
```bash
flutter run -d 00008150-001D44681E46401C
```
1. IMG_2948を選択し初期設定、動画解析。続けて同じ設定で再解析し、旧結果リセットと再現性を確認。マーカー座標が異なる場合はm/sの差を区別。可能なら移動なし動画で計測不可表示も検証（存在は未確認）。
2. shaft02の元動画をMacで特定し、iPhoneで使用できる状態にして実機検証。期待値は上記fixture結果。
3. 赤黄ボールの実機回帰試験。従来経路に悪影響がないか確認。
4. 結果・処理時間を比較し、残存課題を整理。
5. 白ボール移動後の追跡改善、採用彩度を通常ボール速度へ反映する方法を検討。

実機解析後は画面スクリーンショットとVS Codeログを取得。主なログ：VIDEO ANALYSIS REPORT RESET、WHITE BALL LOCAL ANALYSIS START、WHITE BALL SATURATION EVALUATION、WHITE BALL COMMON SPEED VARIATION、WHITE BALL SATURATION SELECTION、WHITE BALL SELECTED FRAMES、WHITE BALL LOCAL ANALYSIS TIMING、WHITE BALL PUTTER SPEED SELECTION、PUTTER BUFFER TRACK、PUTTER BUFFER REAL SPEED、VIDEO ANALYSIS TIMING。flutter run中は同じターミナルでシェルコマンドを実行せず、終了はq。

## 8. 残存課題・制約
- 通常0.40が移動開始を検知できない場合は局所解析も起動しない。テークバック中の誤トリガーも別途検証。
- 三脚揺れ補正：4点マーカーの動的追跡は未実装。初期設定座標だけで補正している。
- 固定半径のパース変化、物理接触と画像上の移動開始の差、速度絶対精度を検証。
- 利用者・パターごとのキャリブレーション係数保存、ミート率（音等）、ボール回転数、傾斜/AimPoint、リアルタイム自動測定は今後の課題。
- 検証用画像の再現性確保、全テスト環境整備。
- 今回のMDは会話・実機ログ・保存出力を整理した引継ぎであり、Macの現行ソースを再取得して監査したものではない。
