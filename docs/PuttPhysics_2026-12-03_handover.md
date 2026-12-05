# PuttPhysics 開発記録・引き継ぎ

- 日付：2026年12月3日
- 作業フォルダ：`~/Developer/putt_physics_build_test`
- ブランチ：`feature/native-analysis-speedup`
- 最新コミット：`ea46df6`
- コミットメッセージ：Add white ball detection, initial circle fitting and ball type selection
- GitHubへのpush：成功。終了時のHEADとoriginは一致。追跡対象ファイルの未保存変更なし。

## 1. 開発目的

白ボールとパターヘッドのマーカーを別々に検出し、録画動画からインパクト直前のパターヘッド速度を算出する。将来は三脚固定のiPhoneで毎パット自動計測・表示する。赤・黄ボールの既存機能は維持する。

## 2. 本日の実装

| ファイル | 内容 |
|---|---|
| `lib/models/ball_type.dart` | 赤・黄／白の種類定義 |
| `lib/screens/ball_type_dialog.dart` | ボール種類選択ダイアログ |
| `lib/screens/camera_screen.dart` | カメラ・動画初期設定への種類選択接続、選択状態、パターとボールの中心間距離ログ |
| `lib/services/white_ball_detector.dart` | Python V4の白ボール連続検出をDartへ移植 |
| `lib/services/white_ball_initializer.dart` | 初期中心・半径算出 |
| `test/white_ball_detector_test.dart` | Python V4との10フレーム比較 |
| `test/white_ball_initializer_test.dart` | 初期円算出の比較 |

7ファイル、873行追加、3行削除。白ボール選択時は現状、初期設定が実装中である旨を表示して処理を中断する。白ボールの解析経路は未接続。

## 3. 白ボール検出仕様

### 初期設定（WhiteBallInitializer）

- 利用者指定の概略中心を基準に200×200pxのROIを使用。
- HSVのS ≤ 0.40、V ≥ 0.65、3×3メディアンフィルター。
- 最大の4近傍連結白色領域から境界点を抽出。
- 最小二乗円フィッティングと外れ値除外（5→3→2px）。
- 暫定半径範囲10〜90px、概略中心から各軸40px以内、境界点・採用点の最低数40。
- 元のPython初期円算出コードは未復元。今回の方式は再構築したもの。

### 連続追跡（WhiteBallDetector）

- 200×200px ROI、同じHSV白色判定とメディアンフィルター。
- 右上90度の円弧を使用し、初期半径を固定して中心を探索。
- 円周残差2px以内、採用点40以上、内部白色率60%以上。
- 探索刻み5→1→0.2px。予測位置から各軸±50px以内。
- 既存BallTrackerのPTSベース予測を今後利用する方針。検出器とアプリ本体の接続は未実施。

## 4. 最終検証結果

指定6テストファイル、合計44件全件合格。初期円算出サービスおよび変更したcamera_screen.dartの静的解析も問題なし。

| 項目 | Python参照値 | Dart最終結果 |
|---|---:|---:|
| 初期中心X | 509.738 | 509.114 |
| 初期中心Y | 1399.289 | 1398.964 |
| 初期半径 | 43.705px | 43.396px |
| 中心距離誤差 | — | 0.703px |
| 半径誤差 | — | 0.309px |
| 初期円周誤差中央値 | — | 0.759px |
| 初期円周採用点 | — | 253/324 |
| 初期処理時間 | — | 14.218ms |
| 連続検出（360〜369） | 10フレーム | 10/10成功 |
| 最大追跡座標差 | — | 0.000px |
| 連続検出平均時間 | — | 5.725ms |

初期円の合格基準は中心・半径とも1px以内。参照値との一致を確認したもので、物理的真値との比較ではない。連続追跡は既知の初期中心・固定半径を使った120fps画像の検証であり、初期算出値からの一貫した追跡、234fps動画、iPhone実機、全処理時間は未検証。

### 再テストコマンド

```bash
cd ~/Developer/putt_physics_build_test
flutter test \
  test/white_ball_initializer_test.dart \
  test/white_ball_detector_test.dart \
  test/blob_filter_test.dart \
  test/ball_tracker_test.dart \
  test/putter_buffer_analyzer_test.dart \
  test/putter_tracking_session_test.dart \
  --reporter expanded
```

`PUTTER BALL PTS MISMATCH` は意図的な不一致テストのログ。

## 5. テストデータ・保存上の注意

- `test/fixtures/white_ball/` にフレーム0、353〜369のPNGおよび `python_v4_results.csv` を配置済み（約74MB）。GitHubには未登録。
- 元画像：`~/Pictures/putt_white_test/shaft02_frames/`
- Python参照コード：`~/Pictures/putt_white_test/tracking_shaft02_v4.py`
- 参照CSV：`~/Pictures/putt_white_test/tracking_shaft02_v4/results.csv`
- 別環境ではテストデータを復元する必要がある。

```bash
mkdir -p test/fixtures/white_ball
cp ~/Pictures/putt_white_test/shaft02_frames/frame_*.png test/fixtures/white_ball/
cp ~/Pictures/putt_white_test/tracking_shaft02_v4/results.csv test/fixtures/white_ball/python_v4_results.csv
```

多数の未追跡バックアップ・実験用テストがあるため `git add .` や `git clean` は使用しない。Gitコミッター情報の自動設定警告は出たがpushは成功。

## 6. 残存課題

- IMG_2948の234fps実機動画では旧赤・黄検出経路が白ボールを誤認識した可能性が高く、フレーム64でバッファが早期凍結、パター追跡0件、速度未算出。実際のインパクトフレームは未確定。
- 白ボール初期設定画面と動画解析への接続が必要。
- 初期円算出は実画像1枚のみ。照明・背景・誤認識への耐性、固定半径の妥当性は要検証。
- 既存の移動開始判定20px・連続移動条件は高fpsや低速パットで要検証。
- 動画切り替え時のVideoPlayerController disposed例外は未修正。
- パターとボールの中心間距離は物理的な接触そのものではない。インパクト推定方法は未確定。

## 7. 次回：STEP 8-1から再開

1. 白ボール初期設定画面へWhiteBallInitializerを接続する。既存4点マーカーの再利用を維持。
2. 利用者指定の概略中心から円を算出し、画面に中心・円を重ねて確認できるようにする。
3. ボール種類・初期中心・半径を保存する。
4. 動画解析で種類別に検出器を切り替え、白ボール候補を既存BallTrackerへ渡す。赤・黄経路を維持する。
5. 初期算出値を使った連続追跡の統合テストとiPhone実機検証を行う。
6. 移動開始・インパクト推定・バッファ凍結のタイミングを確認し、PTSとパース補正でインパクト直前のパターヘッド速度を算出する。

### 再開時の確認

```bash
cd ~/Developer/putt_physics_build_test
git status -sb
git log -1 --oneline
```

終了時点は `ea46df6`。本記録は会話内の実行ログに基づく。Mac上のファイルを直接再検査したものではない。
