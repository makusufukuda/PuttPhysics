import 'dart:math' as math;
import '../services/ball_search_roi.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:video_player/video_player.dart';

import '../services/color_detector.dart';
import '../services/frame_extractor.dart';
import '../services/debug_log.dart';
import '../services/image_inspector.dart';
import '../services/initial_ball_search_region.dart';
import '../models/tracking_session.dart';
import '../models/tracked_ball.dart';
import '../models/marker_calibration_result.dart';
import '../models/marker_candidate.dart';
import '../services/ball_tracker.dart';
import '../services/white_ball_frame_detector.dart';
import '../services/white_ball_buffer_analyzer.dart';
import '../services/white_ball_saturation_selector.dart';
import '../models/ball_candidate.dart';
import '../services/blue_marker_diagnostic.dart';
import '../services/green_marker_diagnostic.dart';
import '../services/pink_marker_diagnostic.dart';
import '../services/putter_buffer_analyzer.dart';
import '../services/putter_frame_buffer.dart';
import '../services/putter_detector.dart';
import '../services/marker_detector.dart';
import '../services/marker_calibration.dart';
import '../services/perspective_calibration.dart';
import '../services/real_speed_calculator.dart';
import '../services/ball_initial_speed_calculator.dart';
import '../models/ball_type.dart';
import 'ball_type_dialog.dart';
import 'frame_preview_dialog.dart';
import 'video_player_view.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _nativeFrameChannel = MethodChannel(
    'com.chainaflower.puttphysics/frame_extractor',
  );

  // 計測終了画面の表示文言
  static const String _sessionEndLabel = '計測終了';
  static const String _sessionEndTitle = '計測を終了しますか？';
  static const String _sessionEndMessage = '終了すると、設定した4つのマーカー座標がリセットされます。';
  static const String _sessionCancelLabel = 'キャンセル';

  bool _isSessionEndDialogOpen = false;

  Future<void> _confirmSessionEnd() async {
    if (_isRecording || _isAnalyzingVideo || _isSessionEndDialogOpen) {
      return;
    }

    _isSessionEndDialogOpen = true;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text(_sessionEndTitle),
        content: const Text(_sessionEndMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(_sessionCancelLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(_sessionEndLabel),
          ),
        ],
      ),
    );

    _isSessionEndDialogOpen = false;

    if (confirmed == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _testNativeFrameChannel() async {
    try {
      final result = await _nativeFrameChannel.invokeMethod<Object?>('ping');

      debugPrint('NATIVE FRAME CHANNEL PING result=$result');
    } on PlatformException catch (error) {
      debugPrint(
        'NATIVE FRAME CHANNEL PING ERROR '
        'code=${error.code} '
        'message=${error.message}',
      );
    } catch (error) {
      debugPrint('NATIVE FRAME CHANNEL PING ERROR $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    final controller = _cameraController;

    if (state == AppLifecycleState.inactive) {
      // 初期化途中なら、ここでは解放しない。
      if (controller == null || !controller.value.isInitialized) {
        return;
      }

      _cameraController = null;
      _initializeCameraFuture = null;

      await controller.dispose();

      if (mounted) {
        setState(() {});
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_cameraController == null) {
        await _initializeCamera();
      }
    }
  }

  double _videoFps = 60.0;
  CameraController? _cameraController;
  Future<void>? _initializeCameraFuture;
  VideoPlayerController? _videoPlayerController;
  String? _recordedVideoPath;
  String? _selectedVideoName;
  Map<String, Offset>? _confirmedMarkerPositions;

  // User-confirmed initial ball position in image coordinates.
  Offset? _confirmedBallPosition;
  BallType? _confirmedBallType;
  double? _confirmedBallRadius;

  final BallTracker _ballTracker = BallTracker();
  final TrackingSession _trackingSession = TrackingSession();

  int _frameAnalysisCount = 0;

  String? _errorMessage;
  String? _analysisResultMessage;
  String? _putterTrackingReport;

  // Numeric results for the compact analysis summary.
  double? _resultPutterSpeedMps;
  double? _resultBallInitialSpeedMps;
  double? _resultSmashFactor;
  bool _showAnalysisDetails = false;
  bool _isRecording = false;
  bool _isAnalyzingVideo = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
    _testNativeFrameChannel();
  }

  Future<void> _readNativeFrameImage(
    String videoPath, {
    required int frameIndex,
  }) async {
    try {
      debugPrint(
        'NATIVE FRAME IMAGE START '
        'frameIndex=$frameIndex '
        'videoPath=$videoPath',
      );

      final result = await _nativeFrameChannel.invokeMapMethod<String, Object?>(
        'readFrameImage',
        <String, Object?>{'videoPath': videoPath, 'frameIndex': frameIndex},
      );

      if (result == null) {
        debugPrint('NATIVE FRAME IMAGE ERROR result=null');
        return;
      }

      final imageBytes = result['imageBytes'];

      final byteLength = imageBytes is Uint8List ? imageBytes.length : -1;

      debugPrint(
        'NATIVE FRAME IMAGE '
        'frameIndex=${result['frameIndex']} '
        'ptsMs=${result['ptsMs']} '
        'width=${result['width']} '
        'height=${result['height']} '
        'jpegBytes=$byteLength',
      );

      if (imageBytes is! Uint8List) {
        debugPrint(
          'NATIVE FRAME INSPECT ERROR '
          'imageBytes is not Uint8List',
        );
        return;
      }

      final imageInfo = ImageInspector.inspect(
        imageBytes,
        debugFrameIndex: frameIndex,
      );

      if (imageInfo == null) {
        debugPrint(
          'NATIVE FRAME INSPECT ERROR '
          'frameIndex=$frameIndex '
          'ImageInspector returned null',
        );
        return;
      }

      debugPrint(
        'NATIVE FRAME INSPECT '
        'frameIndex=$frameIndex '
        'width=${imageInfo.width} '
        'height=${imageInfo.height} '
        'blobCount=${imageInfo.blobCount} '
        'ballCandidateCount=${imageInfo.ballCandidateCount} '
        'bestBallCandidate=${imageInfo.bestBallCandidate}',
      );

      BlueMarkerDiagnostic.inspect(imageBytes, frameIndex: frameIndex);
      GreenMarkerDiagnostic.inspect(imageBytes, frameIndex: frameIndex);
      PinkMarkerDiagnostic.inspect(imageBytes, frameIndex: frameIndex);

      final putterCandidates = PutterDetector.detect(
        imageBytes,
        frameIndex: frameIndex,
      );

      debugPrint(
        'NATIVE FRAME PUTTER DETECTION '
        'frameIndex=$frameIndex '
        'count=${putterCandidates.length} '
        'best=${putterCandidates.isEmpty ? null : putterCandidates.first}',
      );

      final markers = MarkerDetector.detect(imageBytes);

      debugPrint(
        'NATIVE FRAME MARKER DETECTION '
        'frameIndex=$frameIndex '
        'count=${markers.length}',
      );

      for (final marker in markers) {
        debugPrint(
          'NATIVE FRAME MARKER '
          'frameIndex=$frameIndex '
          'position=${marker.position.name} '
          'x=${marker.centerX.toStringAsFixed(1)} '
          'y=${marker.centerY.toStringAsFixed(1)} '
          'width=${marker.width} '
          'height=${marker.height} '
          'pixels=${marker.pixelCount}',
        );
      }
    } on PlatformException catch (error) {
      debugPrint(
        'NATIVE FRAME IMAGE ERROR '
        'code=${error.code} '
        'message=${error.message} '
        'details=${error.details}',
      );
    } catch (error) {
      debugPrint('NATIVE FRAME IMAGE ERROR $error');
    }
  }

  Future<void> _readNativeFrameMetadata(String videoPath) async {
    try {
      debugPrint(
        'NATIVE FRAME METADATA START '
        'videoPath=$videoPath',
      );

      final result = await _nativeFrameChannel.invokeMapMethod<String, Object?>(
        'readFrameMetadata',
        <String, Object?>{'videoPath': videoPath},
      );

      if (result == null) {
        debugPrint('NATIVE FRAME METADATA ERROR result=null');
        return;
      }

      debugPrint(
        'NATIVE FRAME METADATA '
        'frameCount=${result['frameCount']} '
        'firstPtsMs=${result['firstPtsMs']} '
        'lastPtsMs=${result['lastPtsMs']} '
        'minimumStepMs=${result['minimumStepMs']} '
        'maximumStepMs=${result['maximumStepMs']} '
        'duplicateCount=${result['duplicateCount']} '
        'nonIncreasingCount=${result['nonIncreasingCount']} '
        'readerStatus=${result['readerStatus']}',
      );

      final sampleFrames = result['sampleFrames'];

      debugPrint(
        'NATIVE FRAME METADATA SAMPLE '
        '$sampleFrames',
      );

      final frameCount = result['frameCount'];
      final firstPtsMs = result['firstPtsMs'];
      final lastPtsMs = result['lastPtsMs'];
      final minimumStepMs = result['minimumStepMs'];
      final maximumStepMs = result['maximumStepMs'];

      if (frameCount is num &&
          firstPtsMs is num &&
          lastPtsMs is num &&
          minimumStepMs is num &&
          maximumStepMs is num &&
          frameCount > 1 &&
          lastPtsMs > firstPtsMs &&
          minimumStepMs > 0 &&
          maximumStepMs > 0) {
        final fps = (frameCount - 1) * 1000.0 / (lastPtsMs - firstPtsMs);

        if (fps >= 1 && fps <= 240 && mounted) {
          setState(() {
            _videoFps = fps;
          });
          debugPrint('VIDEO FPS DETECTED fps=$_videoFps');
        }
      }
    } on PlatformException catch (error) {
      debugPrint(
        'NATIVE FRAME METADATA ERROR '
        'code=${error.code} '
        'message=${error.message} '
        'details=${error.details}',
      );
    } catch (error) {
      debugPrint('NATIVE FRAME METADATA ERROR $error');
    }
  }

  Future<void> _initializeCamera() async {
    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _errorMessage = '利用できるカメラが見つかりません。';
          });
        }
        return;
      }

      final backCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        fps: 60,
      );

      _cameraController = controller;
      _initializeCameraFuture = controller.initialize();

      await _initializeCameraFuture;

      final minZoom = await controller.getMinZoomLevel();
      final maxZoom = await controller.getMaxZoomLevel();
      const requestedZoom = 1.5;
      final zoom = requestedZoom.clamp(minZoom, maxZoom).toDouble();

      await controller.setZoomLevel(zoom);

      debugPrint(
        'CAMERA ZOOM requested=$requestedZoom '
        'applied=$zoom min=$minZoom max=$maxZoom',
      );

      if (mounted) {
        setState(() {});
      }
    } on CameraException catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'カメラの初期化に失敗しました。\n'
              '${error.code}: ${error.description ?? ''}';
        });
      }
    }
  }

  Future<void> _captureInitialSetupImage() async {
    final camera = _cameraController;
    if (camera == null || !camera.value.isInitialized || _isRecording) {
      _showMessage("カメラの準備ができていません。");
      return;
    }
    if (!mounted || _isAnalyzingVideo) return;

    final selectedBallType = await BallTypeDialog.select(context);

    if (!mounted || selectedBallType == null) return;

    debugPrint('BALL TYPE SELECTED type=${selectedBallType.name}');

    if (_cameraController != camera ||
        !camera.value.isInitialized ||
        _isRecording) {
      return;
    }

    try {
      final photo = await camera.takePicture();
      final bytes = await photo.readAsBytes();
      debugPrint("INITIAL SETUP IMAGE bytes=${bytes.length}");
      final imageInfo = ImageInspector.inspect(bytes, debugFrameIndex: 0);
      debugPrint(
        "INITIAL SETUP INSPECT width=${imageInfo?.width} height=${imageInfo?.height} ballCandidates=${imageInfo?.ballCandidateCount}",
      );
      final markers = MarkerDetector.detect(bytes);
      debugPrint("INITIAL SETUP MARKERS count=${markers.length}");
      if (imageInfo == null || !mounted) return;
      await _showInitialSetupDialog(
        bytes,
        Duration.zero,
        imageInfo,
        markers,
        ballType: selectedBallType,
      );
      _showMessage("初期設定用の画像を取得しました。");
    } catch (error) {
      _showMessage("初期設定用の画像取得に失敗しました。\n$error");
    }
  }

  Future<void> _startRecording() async {
    final controller = _cameraController;

    if (controller == null || !controller.value.isInitialized || _isRecording) {
      return;
    }

    try {
      await controller.startVideoRecording();

      if (mounted) {
        setState(() {
          _isRecording = true;
        });
      }
    } on CameraException catch (error) {
      _showMessage(
        '録画を開始できませんでした。\n'
        '${error.code}: ${error.description ?? ''}',
      );
    }
  }

  Future<void> _stopRecording() async {
    final controller = _cameraController;

    if (controller == null || !_isRecording) {
      return;
    }

    try {
      final videoFile = await controller.stopVideoRecording();

      debugPrint('RECORDED VIDEO path=${videoFile.path}');

      _recordedVideoPath = videoFile.path;

      await _readNativeFrameMetadata(videoFile.path);

      await _readNativeFrameImage(videoFile.path, frameIndex: 0);

      await _initializeVideoPlayer(videoFile);

      if (mounted) {
        setState(() {
          _isRecording = false;
        });

        _showMessage('録画を保存しました。\n${videoFile.path}');
      }
    } on CameraException catch (error) {
      _showMessage(
        '録画を停止できませんでした。\n'
        '${error.code}: ${error.description ?? ''}',
      );
    }
  }

  Future<void> _selectVideo() async {
    if (_isRecording || _isAnalyzingVideo) {
      return;
    }

    try {
      final selection = await _nativeFrameChannel
          .invokeMapMethod<String, Object?>('pickOriginalVideo');

      if (selection == null || !mounted) {
        return;
      }

      final assetIdentifier = selection['assetIdentifier'] as String?;
      if (assetIdentifier == null || assetIdentifier.isEmpty) {
        throw StateError('動画の識別子を取得できませんでした');
      }

      debugPrint('PICKED ORIGINAL ASSET IDENTIFIER: $assetIdentifier');

      final original = await _nativeFrameChannel
          .invokeMapMethod<String, Object?>('exportOriginalVideoByAssetId', {
            'assetIdentifier': assetIdentifier,
          });

      if (original == null) {
        throw StateError('元動画を書き出せませんでした');
      }

      final originalPath = original['path'] as String?;
      final originalName = original['filename'] as String?;

      if (originalPath == null || originalPath.isEmpty) {
        throw StateError('元動画のパスを取得できませんでした');
      }

      final video = XFile(originalPath, name: originalName ?? 'original.mov');

      debugPrint('ORIGINAL VIDEO PATH $originalPath');
      debugPrint('ORIGINAL VIDEO NAME ${video.name}');

      await _readNativeFrameMetadata(originalPath);

      if (!mounted) {
        return;
      }

      await _initializeVideoPlayer(video);

      if (!mounted) {
        return;
      }

      setState(() {
        _recordedVideoPath = originalPath;
        _selectedVideoName = originalName ?? video.name;
        _confirmedBallPosition = null;
        _confirmedBallType = null;
        _confirmedBallRadius = null;
        _analysisResultMessage = null;
        _putterTrackingReport = null;
        _resultPutterSpeedMps = null;
        _resultBallInitialSpeedMps = null;
        _resultSmashFactor = null;
        _showAnalysisDetails = false;
      });

      _showMessage('元動画を読み込みました。');
    } catch (error) {
      debugPrint('VIDEO PICK ERROR $error');
      if (mounted) {
        _showMessage('動画を読み込めませんでした: $error');
      }
    }
  }

  Future<void> _initializeVideoPlayer(XFile videoFile) async {
    await _videoPlayerController?.dispose();

    final controller = VideoPlayerController.file(File(videoFile.path));

    await controller.initialize();

    controller.addListener(_onVideoChanged);
    _videoPlayerController = controller;

    if (mounted) {
      setState(() {});
    }
  }

  void _onVideoChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _toggleVideoPlayback() async {
    final controller = _videoPlayerController;

    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      if (controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }

      await controller.play();
    }

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _seekOneFrame({required bool forward}) async {
    final controller = _videoPlayerController;

    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    await controller.pause();

    final currentMicroseconds = controller.value.position.inMicroseconds;

    final durationMicroseconds = controller.value.duration.inMicroseconds;

    final currentFrame =
        (currentMicroseconds * _videoFps / Duration.microsecondsPerSecond)
            .round();

    final totalFrames =
        (durationMicroseconds * _videoFps / Duration.microsecondsPerSecond)
            .floor();

    final targetFrame = forward
        ? (currentFrame + 1).clamp(0, totalFrames)
        : (currentFrame - 1).clamp(0, totalFrames);

    final targetMicroseconds =
        (targetFrame * Duration.microsecondsPerSecond / _videoFps).round();

    await controller.seekTo(Duration(microseconds: targetMicroseconds));

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _captureCurrentFrame() async {
    final videoController = _videoPlayerController;
    final videoPath = _recordedVideoPath;

    if (videoController == null ||
        !videoController.value.isInitialized ||
        videoPath == null) {
      _showMessage('先に動画を録画してください。');
      return;
    }

    await videoController.pause();

    if (!mounted || _isAnalyzingVideo) return;

    final selectedBallType = await BallTypeDialog.select(context);

    if (!mounted || selectedBallType == null) return;

    debugPrint('BALL TYPE SELECTED type=${selectedBallType.name}');

    final position = videoController.value.position;

    final frameIndex =
        (position.inMicroseconds * _videoFps / Duration.microsecondsPerSecond)
            .round();

    try {
      final frame = await FrameExtractor.extractFrameByIndex(
        videoPath: videoPath,
        frameIndex: frameIndex,
      );

      if (!mounted) {
        return;
      }

      if (frame == null || frame.imageBytes.isEmpty) {
        _showMessage('フレーム画像を取得できませんでした。');
        return;
      }

      final imageBytes = frame.imageBytes;
      final actualPosition = frame.position;

      debugPrint(
        'CAPTURE NATIVE FRAME '
        'requestedFrame=$frameIndex '
        'playerMs=${position.inMilliseconds} '
        'actualMs=${actualPosition.inMilliseconds}',
      );

      final imageInfo = ImageInspector.inspect(
        imageBytes,
        debugFrameIndex: frameIndex,
      );

      if (imageInfo != null) {
        debugPrint(
          'CAPTURE BALL CANDIDATES '
          'frame=$frameIndex '
          'count=${imageInfo.ballCandidates.length}',
        );

        for (var i = 0; i < imageInfo.ballCandidates.length; i++) {
          final candidate = imageInfo.ballCandidates[i];

          debugPrint(
            'CAPTURE BALL CANDIDATE '
            'frame=$frameIndex '
            'index=$i '
            'x=${candidate.centerX.toStringAsFixed(1)} '
            'y=${candidate.centerY.toStringAsFixed(1)} '
            'r=${candidate.radius.toStringAsFixed(1)} '
            'confidence=${candidate.confidence.toStringAsFixed(3)} '
            'combined=${candidate.isCombinedRedYellow} '
            'motionBlur=${candidate.isMotionBlur}',
          );
        }
      }

      GreenMarkerDiagnostic.inspect(imageBytes, frameIndex: frameIndex);
      PinkMarkerDiagnostic.inspect(imageBytes, frameIndex: frameIndex);

      final putterCandidates = PutterDetector.detect(
        imageBytes,
        frameIndex: frameIndex,
      );

      debugPrint(
        'VIDEO FRAME PUTTER DETECTION '
        'frameIndex=$frameIndex '
        'count=${putterCandidates.length} '
        'best=${putterCandidates.isEmpty ? null : putterCandidates.first}',
      );

      final markers = MarkerDetector.detect(imageBytes);

      if (imageInfo == null) {
        _showMessage('フレーム画像を読み込めませんでした。');
        return;
      }
      if (selectedBallType == BallType.white) {
        await _showInitialSetupDialog(
          imageBytes,
          actualPosition,
          imageInfo,
          markers,
          ballType: selectedBallType,
        );
        return;
      }

      _frameAnalysisCount++;

      final trackedBall = _ballTracker.track(
        frameIndex: _frameAnalysisCount,
        timestamp: actualPosition,
        candidates: imageInfo.ballCandidates,
      );

      debugPrint('BallTracker missedFrames=${_ballTracker.missedFrameCount}');
      if (trackedBall != null) {
        _trackingSession.add(trackedBall);
        final trackingMetrics = _trackingSession.latestMetrics();

        if (trackingMetrics != null) {
          debugPrint(
            'TrackingMetrics '
            'dt=${trackingMetrics.deltaTimeSeconds.toStringAsFixed(4)}s '
            'distance=${trackingMetrics.distancePixels.toStringAsFixed(2)}px '
            'speed=${trackingMetrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s',
          );
        }
      }

      if (trackedBall != null) {
        debugPrint(
          'TrackedBall '
          'frame=${trackedBall.frameIndex} '
          'count=${_trackingSession.length} '
          'time=${trackedBall.timestamp.inMilliseconds}ms '
          'x=${trackedBall.centerX.toStringAsFixed(1)} '
          'y=${trackedBall.centerY.toStringAsFixed(1)} '
          'r=${trackedBall.radius.toStringAsFixed(1)} '
          'conf=${(trackedBall.confidence * 100).toStringAsFixed(1)}%',
        );
      }
      await _showInitialSetupDialog(
        imageBytes,
        actualPosition,
        imageInfo,
        markers,
        ballType: selectedBallType,
      );
    } catch (error) {
      _showMessage('フレーム画像の取得中にエラーが発生しました。\n$error');
    }
  }

  Future<void> _showInitialSetupDialog(
    Uint8List imageBytes,
    Duration actualPosition,
    ImageInfoResult imageInfo,
    List<MarkerCandidate> markers, {
    required BallType ballType,
  }) async {
    final largestBlob = imageInfo.largestBlob;

    final savedMarkers = _confirmedMarkerPositions;
    final hasCompleteMarkers =
        savedMarkers != null &&
        MarkerPosition.values.every(
          (position) => savedMarkers.containsKey(position.name),
        );

    final previewBallCandidates = hasCompleteMarkers
        ? imageInfo.ballCandidates.where((candidate) {
            return InitialBallSearchRegion.contains(
              markers: savedMarkers,
              point: Offset(candidate.centerX, candidate.centerY),
            );
          }).toList()
        : imageInfo.ballCandidates;

    final bestBallCandidate = previewBallCandidates.isEmpty
        ? null
        : previewBallCandidates.reduce(
            (a, b) => a.confidence >= b.confidence ? a : b,
          );

    debugPrint(
      'PREVIEW SAVED MARKERS '
      'count=${_confirmedMarkerPositions?.length ?? 0} '
      'positions=$_confirmedMarkerPositions',
    );

    final confirmedSetup = await showDialog<FrameSetupResult>(
      context: context,
      builder: (context) {
        return FramePreviewDialog(
          ballType: ballType,
          imageBytes: imageBytes,
          position: actualPosition,
          imageWidth: imageInfo.width,
          imageHeight: imageInfo.height,
          centerX: imageInfo.centerX,
          centerY: imageInfo.centerY,
          centerRed: imageInfo.centerRed,
          centerGreen: imageInfo.centerGreen,
          centerBlue: imageInfo.centerBlue,
          centerHue: imageInfo.centerHue,
          centerSaturation: imageInfo.centerSaturation,
          centerValue: imageInfo.centerValue,
          centerIsYellow: imageInfo.centerIsYellow,
          centerIsRed: imageInfo.centerIsRed,
          totalPixels: imageInfo.totalPixels,
          yellowPixels: imageInfo.yellowPixels,
          redPixels: imageInfo.redPixels,
          targetColorPixels: imageInfo.targetColorPixels,
          yellowRatio: imageInfo.yellowRatio,
          redRatio: imageInfo.redRatio,
          blobCount: imageInfo.blobCount,
          largestBlobPixelCount: largestBlob?.pixelCount,
          largestBlobCentroidX: largestBlob?.centroidX,
          largestBlobCentroidY: largestBlob?.centroidY,
          largestBlobMinX: largestBlob?.minX,
          largestBlobMinY: largestBlob?.minY,
          largestBlobWidth: largestBlob?.width,
          largestBlobHeight: largestBlob?.height,
          ballCandidateCount: previewBallCandidates.length,
          ballCandidates: previewBallCandidates
              .map(
                (candidate) => BallCandidateViewData(
                  centerX: candidate.centerX,
                  centerY: candidate.centerY,
                  radius: candidate.radius,
                  confidence: candidate.confidence,
                ),
              )
              .toList(),
          bestCandidateCenterX: bestBallCandidate?.centerX,
          bestCandidateCenterY: bestBallCandidate?.centerY,
          bestCandidateRadius: bestBallCandidate?.radius,
          bestCandidateConfidence: bestBallCandidate?.confidence,
          confirmedMarkerPositions: _confirmedMarkerPositions,
          markers: markers
              .map(
                (marker) => MarkerViewData(
                  centerX: marker.centerX,
                  centerY: marker.centerY,
                  width: marker.width,
                  height: marker.height,
                  position: marker.position.name,
                ),
              )
              .toList(),
        );
      },
    );

    if (confirmedSetup != null && mounted) {
      final confirmedMarkers = confirmedSetup.markerPositions;

      setState(() {
        _confirmedMarkerPositions = Map<String, Offset>.from(confirmedMarkers);
        _confirmedBallPosition = confirmedSetup.ballPosition;
        _confirmedBallType = ballType;
        _confirmedBallRadius = confirmedSetup.ballRadius;
      });

      if (_confirmedBallRadius != null) {
        debugPrint(
          'CONFIRMED WHITE BALL RADIUS '
          'radius=${_confirmedBallRadius!.toStringAsFixed(3)}px',
        );
      }

      debugPrint('BALL TYPE CONFIRMED type=${ballType.name}');

      if (_confirmedBallPosition != null) {
        final image = img.decodeImage(imageBytes);
        if (image != null) {
          final x = _confirmedBallPosition!.dx.round().clamp(
            0,
            image.width - 1,
          );
          final y = _confirmedBallPosition!.dy.round().clamp(
            0,
            image.height - 1,
          );
          final pixel = image.getPixel(x, y);
          final red = pixel.r.toInt();
          final green = pixel.g.toInt();
          final blue = pixel.b.toInt();
          final hsv = ColorDetector.rgbToHsv(
            red: red,
            green: green,
            blue: blue,
          );

          debugPrint(
            'CONFIRMED BALL COLOR '
            'x=$x y=$y '
            'RGB=$red,$green,$blue '
            'HSV=${hsv.hue.toStringAsFixed(1)},'
            '${hsv.saturation.toStringAsFixed(3)},'
            '${hsv.value.toStringAsFixed(3)} '
            'isRed=${ColorDetector.isRed(hsv)} '
            'isYellow=${ColorDetector.isYellow(hsv)}',
          );
        }
      }

      debugPrint('CONFIRMED MARKERS count=${confirmedMarkers.length}');
      for (final entry in confirmedMarkers.entries) {
        debugPrint(
          'CONFIRMED MARKER ${entry.key} '
          'x=${entry.value.dx} y=${entry.value.dy}',
        );
      }

      if (_confirmedBallPosition != null) {
        debugPrint(
          'CONFIRMED BALL '
          'x=${_confirmedBallPosition!.dx.toStringAsFixed(1)} '
          'y=${_confirmedBallPosition!.dy.toStringAsFixed(1)}',
        );
      } else {
        debugPrint('BALL POSITION NOT CONFIRMED');
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleMainButton() async {
    final videoController = _videoPlayerController;

    if (videoController != null && videoController.value.isInitialized) {
      await _toggleVideoPlayback();
      return;
    }

    if (_isRecording) {
      await _stopRecording();
    } else {
      await _startRecording();
    }
  }

  IconData _mainButtonIcon() {
    final videoController = _videoPlayerController;

    if (videoController != null && videoController.value.isInitialized) {
      return videoController.value.isPlaying ? Icons.pause : Icons.play_arrow;
    }

    return _isRecording ? Icons.stop : Icons.videocam;
  }

  Future<void> _analyzeRecordedVideoFrames() async {
    final isWhiteBall = _confirmedBallType == BallType.white;
    final whiteBallRadius = _confirmedBallRadius;

    if (isWhiteBall &&
        (whiteBallRadius == null ||
            !whiteBallRadius.isFinite ||
            whiteBallRadius <= 0)) {
      _showMessage('白ボールの初期設定を完了してください。');
      return;
    }

    if (_isAnalyzingVideo) {
      debugPrint('AutoTracking ignored: analysis already running');
      return;
    }

    final videoController = _videoPlayerController;
    final videoPath = _recordedVideoPath;

    if (videoController == null ||
        !videoController.value.isInitialized ||
        videoPath == null) {
      _showMessage('先に動画を録画してください。');
      return;
    }

    final savedMarkers = _confirmedMarkerPositions;
    final ballPosition = _confirmedBallPosition;

    final markersReady =
        savedMarkers != null &&
        MarkerPosition.values.every((position) {
          final point = savedMarkers[position.name];
          return point != null && point.dx.isFinite && point.dy.isFinite;
        });

    final ballReady =
        ballPosition != null &&
        ballPosition.dx.isFinite &&
        ballPosition.dy.isFinite;

    if (!markersReady || !ballReady) {
      _showMessage(
        '動画解析には4点マーカーとボール初期位置の設定が必要です。'
        '初期設定を完了してください。',
      );
      return;
    }

    if (mounted) {
      setState(() {
        _isAnalyzingVideo = true;
        _analysisResultMessage = null;
        _putterTrackingReport = null;
        _resultPutterSpeedMps = null;
        _resultBallInitialSpeedMps = null;
        _resultSmashFactor = null;
        _showAnalysisDetails = false;
      });
    } else {
      _isAnalyzingVideo = true;
      _analysisResultMessage = null;
      _putterTrackingReport = null;
      _resultPutterSpeedMps = null;
      _resultBallInitialSpeedMps = null;
      _resultSmashFactor = null;
      _showAnalysisDetails = false;
    }

    debugPrint('VIDEO ANALYSIS REPORT RESET');

    try {
      _ballTracker.reset();
      _trackingSession.clear();
      final putterFrameBuffer = PutterFrameBuffer(capacity: 8);
      _frameAnalysisCount = 0;
      MarkerCalibrationResult? calibration;
      int? initialSpeedMovementStartFrame;
      double? measuredPutterSpeedMps;
      List<BallInitialSpeedSample>? whiteInitialSpeedSamples;

      int? pendingLocalTriggerFrame;
      double? pendingLocalRadius;
      List<TrackedBall>? pendingLocalHistory;
      WhiteBallSaturationSelection? pendingLocalSelection;
      void Function(WhiteBallSaturationSelection?)? pendingLocalFinalize;

      void finishPendingLocalMeasurement(String reason) {
        final finalize = pendingLocalFinalize;
        if (finalize == null) {
          return;
        }

        final selection = pendingLocalSelection;

        debugPrint(
          'ADAPTIVE LOCAL ANALYSIS FINISHED '
          'triggerFrame=$pendingLocalTriggerFrame '
          'additionalFrames=${putterFrameBuffer.additionalFrameCount} '
          'confirmed=${selection?.isConfirmed} '
          'complete=${selection?.hasRequiredInitialSpeedFrames} '
          'reason=$reason',
        );

        pendingLocalFinalize = null;
        pendingLocalTriggerFrame = null;
        pendingLocalRadius = null;
        pendingLocalHistory = null;
        pendingLocalSelection = null;

        finalize(selection);
      }

      final duration = videoController.value.duration;

      final analysisStopwatch = Stopwatch()..start();
      var imageInspectMicroseconds = 0;
      var imageDecodeMicroseconds = 0;
      var putterBufferMicroseconds = 0;

      const saveWhiteBallFullFrames = bool.fromEnvironment(
        'SAVE_WHITE_BALL_FULL_FRAMES',
        defaultValue: false,
      );

      WhiteBallSaturationSelection analyzeWhiteBallLocally({
        required int videoFrameIndex,
        required double whiteBallRadius,
        required List<TrackedBall> analysisHistory,
      }) {
        final localAnalysisStopwatch = Stopwatch()..start();

        debugPrint(
          'WHITE BALL LOCAL ANALYSIS START '
          'triggerFrame=$videoFrameIndex '
          'storedFrames=${putterFrameBuffer.length} '
          'radius=${whiteBallRadius.toStringAsFixed(3)}',
        );

        final normalAnalysis = WhiteBallBufferAnalyzer.analyze(
          buffer: putterFrameBuffer,
          history: analysisHistory,
          radius: whiteBallRadius,
          maxSaturation: 0.40,
        );

        final lowAnalysis = WhiteBallBufferAnalyzer.analyze(
          buffer: putterFrameBuffer,
          history: analysisHistory,
          radius: whiteBallRadius,
          maxSaturation: 0.25,
        );

        for (final analysis in [normalAnalysis, lowAnalysis]) {
          debugPrint(
            'WHITE BALL LOCAL ANALYSIS '
            'saturation=${analysis.saturation.toStringAsFixed(2)} '
            'complete=${analysis.isComplete} '
            'samples=${analysis.samples.length} '
            'failure=${analysis.failureReason ?? "none"}',
          );

          for (final sample in analysis.samples) {
            debugPrint(
              'WHITE BALL LOCAL SAMPLE '
              'saturation=${analysis.saturation.toStringAsFixed(2)} '
              'frame=${sample.frameIndex} '
              'ptsUs=${sample.timestamp.inMicroseconds} '
              'valid=${sample.isValid} '
              'x=${sample.centerX?.toStringAsFixed(3)} '
              'y=${sample.centerY?.toStringAsFixed(3)} '
              'distance=${sample.distancePixels?.toStringAsFixed(3)} '
              'speed=${sample.speedPixelsPerSecond?.toStringAsFixed(3)} '
              'points=${sample.acceptedPoints} '
              'whiteRatio=${sample.interiorWhiteRatio.toStringAsFixed(3)} '
              'medianError=${sample.medianError?.toStringAsFixed(3)} '
              'failure=${sample.failureReason ?? "none"}',
            );
          }
        }

        final whiteBallSelection = WhiteBallSaturationSelector.analyze(
          normal: normalAnalysis,
          low: lowAnalysis,
        );

        for (final evaluation in [
          whiteBallSelection.normal,
          whiteBallSelection.low,
        ]) {
          debugPrint(
            'WHITE BALL SATURATION EVALUATION '
            'saturation=${evaluation.saturation.toStringAsFixed(2)} '
            'reliable=${evaluation.reliable} '
            'onset=${evaluation.onset} '
            'staticMax=${evaluation.staticMax?.toStringAsFixed(3)} '
            'speedVariation=${evaluation.speedVariation?.toStringAsFixed(3)} '
            'directionMax=${evaluation.directionMax?.toStringAsFixed(3)}',
          );
        }

        debugPrint(
          'WHITE BALL COMMON SPEED VARIATION '
          'frames=${whiteBallSelection.common.frames} '
          'normal=${whiteBallSelection.common.normalVariation?.toStringAsFixed(3)} '
          'low=${whiteBallSelection.common.lowVariation?.toStringAsFixed(3)}',
        );

        debugPrint(
          'WHITE BALL SATURATION SELECTION '
          'triggerFrame=$videoFrameIndex '
          'confirmed=${whiteBallSelection.isConfirmed} '
          'selected=${whiteBallSelection.selectedSaturation} '
          'reason=${whiteBallSelection.reason}',
        );

        debugPrint(
          'WHITE BALL SELECTED FRAMES '
          'originalOnset=${_ballTracker.movementStartFrame} '
          'selectedOnset=${whiteBallSelection.movementStartFrame} '
          'lastStationary=${whiteBallSelection.lastStationaryFrame} '
          'putterPrevious=${whiteBallSelection.putterPreviousFrame} '
          'putterCurrent=${whiteBallSelection.putterCurrentFrame}',
        );

        localAnalysisStopwatch.stop();

        debugPrint(
          'WHITE BALL LOCAL ANALYSIS TIMING '
          'elapsedMs=${localAnalysisStopwatch.elapsedMilliseconds}',
        );

        return whiteBallSelection;
      }

      void finalizeLocalMeasurement({
        required PutterFrameBuffer headBuffer,
        required int videoFrameIndex,
        required int originalMovementStartFrame,
        required WhiteBallSaturationSelection? whiteBallSelection,
        required List<TrackedBall> ballHistory,
        required MarkerCalibrationResult? measurementCalibration,
      }) {
        final bufferedDetections = PutterBufferAnalyzer.analyze(headBuffer);

        final bufferedSession = PutterBufferAnalyzer.trackDetections(
          bufferedDetections,
        );

        for (final putter in bufferedSession.putters) {
          debugPrint(
            'PUTTER BUFFER TRACK '
            'frame=${putter.frameIndex} '
            'ptsUs=${putter.timestamp.inMicroseconds} '
            'x=${putter.centerX.toStringAsFixed(2)} '
            'y=${putter.centerY.toStringAsFixed(2)} '
            'confidence=${putter.confidence.toStringAsFixed(3)}',
          );
        }

        final ballDistances = PutterBufferAnalyzer.matchBallPositions(
          putters: bufferedSession.putters,
          balls: ballHistory,
        );

        debugPrint(
          'PUTTER BALL DISTANCE SUMMARY '
          'triggerFrame=$videoFrameIndex '
          'matched=${ballDistances.length}',
        );

        for (final sample in ballDistances) {
          debugPrint(
            'PUTTER BALL DISTANCE '
            'frame=${sample.frameIndex} '
            'ptsUs=${sample.timestamp.inMicroseconds} '
            'distance=${sample.centerDistancePixels.toStringAsFixed(3)}px',
          );
        }

        final movementStartFrame = isWhiteBall
            ? whiteBallSelection?.movementStartFrame
            : originalMovementStartFrame;

        initialSpeedMovementStartFrame = movementStartFrame;

        if (isWhiteBall) {
          final selected = whiteBallSelection?.selected;

          if (selected != null) {
            whiteInitialSpeedSamples = [
              for (final sample in selected.analysis.samples)
                if (sample.isValid)
                  BallInitialSpeedSample(
                    frameIndex: sample.frameIndex,
                    timestamp: sample.timestamp,
                    centerX: sample.centerX!,
                    centerY: sample.centerY!,
                  ),
            ];
          }
        }

        debugPrint(
          'BALL INITIAL SPEED SOURCE '
          'source=${isWhiteBall ? "white_local" : "global_tracking"} '
          'movementStartFrame=$initialSpeedMovementStartFrame '
          'localSamples=${whiteInitialSpeedSamples?.length ?? 0}',
        );

        final selectedPreviousFrame = whiteBallSelection?.putterPreviousFrame;

        final selectedCurrentFrame = whiteBallSelection?.putterCurrentFrame;

        final preMovementSpeed = isWhiteBall
            ? (whiteBallSelection?.isConfirmed == true &&
                      selectedPreviousFrame != null &&
                      selectedCurrentFrame != null
                  ? PutterBufferAnalyzer.exactFrameSpeed(
                      session: bufferedSession,
                      previousFrame: selectedPreviousFrame,
                      currentFrame: selectedCurrentFrame,
                    )
                  : null)
            : PutterBufferAnalyzer.lastPreMovementSpeed(
                session: bufferedSession,
                movementStartFrame: originalMovementStartFrame,
              );

        if (isWhiteBall) {
          debugPrint(
            'WHITE BALL PUTTER SPEED SELECTION '
            'originalOnset=$originalMovementStartFrame '
            'selectedOnset=$movementStartFrame '
            'requestedPrevious=$selectedPreviousFrame '
            'requestedCurrent=$selectedCurrentFrame '
            'actualPrevious=${preMovementSpeed?.previousFrame} '
            'actualCurrent=${preMovementSpeed?.currentFrame} '
            'speed=${preMovementSpeed?.speedPixelsPerSecond.toStringAsFixed(3)} '
            'success=${preMovementSpeed != null}',
          );

          if (preMovementSpeed == null) {
            debugPrint(
              'WHITE BALL PUTTER SPEED UNAVAILABLE '
              'reason=${whiteBallSelection?.isConfirmed == true ? "Exact frame speed unavailable" : (whiteBallSelection?.reason ?? "Local analysis unavailable")}',
            );
          }
        }

        debugPrint(
          'PUTTER BUFFER PRE-MOVEMENT SPEED '
          'triggerFrame=$videoFrameIndex '
          'movementStartFrame=$movementStartFrame '
          'tracked=${bufferedSession.length} '
          'previousFrame=${preMovementSpeed?.previousFrame ?? "N/A"} '
          'frame=${preMovementSpeed?.currentFrame ?? "N/A"} '
          'speed=${preMovementSpeed?.speedPixelsPerSecond.toStringAsFixed(2) ?? "N/A"}px/s',
        );

        final movementStartLabel = movementStartFrame == null
            ? '未確定'
            : 'フレーム$movementStartFrame';

        final saturationLabel = isWhiteBall
            ? '採用彩度: ${whiteBallSelection?.selectedSaturation?.toStringAsFixed(2) ?? "未確定"}\n'
            : '';

        _putterTrackingReport =
            'パター解析結果\n'
            '$saturationLabel'
            'ボール移動開始: $movementStartLabel\n'
            '追跡成功: ${bufferedSession.length}フレーム\n'
            '推定速度: 計測できませんでした';

        if (measurementCalibration != null && preMovementSpeed != null) {
          final previousPutter = bufferedSession.putters
              .where((p) => p.frameIndex == preMovementSpeed.previousFrame)
              .firstOrNull;
          final currentPutter = bufferedSession.putters
              .where((p) => p.frameIndex == preMovementSpeed.currentFrame)
              .firstOrNull;

          if (previousPutter != null && currentPutter != null) {
            final previousWorld = PerspectiveCalibration.imageToMillimeters(
              calibration: measurementCalibration,
              x: previousPutter.centerX,
              y: previousPutter.centerY,
            );
            final currentWorld = PerspectiveCalibration.imageToMillimeters(
              calibration: measurementCalibration,
              x: currentPutter.centerX,
              y: currentPutter.centerY,
            );

            final dt =
                (currentPutter.timestamp - previousPutter.timestamp)
                    .inMicroseconds /
                Duration.microsecondsPerSecond;

            if (previousWorld != null && currentWorld != null && dt > 0) {
              final dx = currentWorld.xMillimeters - previousWorld.xMillimeters;
              final dy = currentWorld.yMillimeters - previousWorld.yMillimeters;
              final distanceMm = math.sqrt(dx * dx + dy * dy);
              final speedMps = distanceMm / dt / 1000.0;

              if (distanceMm.isFinite && speedMps.isFinite && dt.isFinite) {
                if (speedMps > 0) {
                  measuredPutterSpeedMps = speedMps;
                }

                _putterTrackingReport =
                    'パター解析結果\n'
                    '$saturationLabel'
                    'ボール移動開始: $movementStartLabel\n'
                    '追跡成功: ${bufferedSession.length}フレーム\n'
                    '計測フレーム: ${previousPutter.frameIndex} → ${currentPutter.frameIndex}\n'
                    'インパクト直前の推定速度: ${speedMps.toStringAsFixed(3)} m/s';

                debugPrint(
                  'PUTTER BUFFER REAL SPEED '
                  'previousFrame=${previousPutter.frameIndex} '
                  'frame=${currentPutter.frameIndex} '
                  'distance=${distanceMm.toStringAsFixed(3)}mm '
                  'dt=${dt.toStringAsFixed(6)}s '
                  'speed=${speedMps.toStringAsFixed(3)}m/s',
                );
              } else {
                debugPrint(
                  'PUTTER BUFFER REAL SPEED UNAVAILABLE '
                  'reason=Non-finite calculation '
                  'distance=$distanceMm '
                  'dt=$dt '
                  'speed=$speedMps',
                );
              }
            }
          }
        }

        debugPrint(
          'PUTTER BUFFER FROZEN '
          'triggerFrame=$videoFrameIndex '
          'storedFrames=${headBuffer.length}',
        );

        for (final bufferedFrame in headBuffer.frames) {
          debugPrint(
            'PUTTER BUFFER FRAME '
            'frame=${bufferedFrame.frameIndex} '
            'ptsUs=${bufferedFrame.timestamp.inMicroseconds} '
            'size=${bufferedFrame.image.width}x${bufferedFrame.image.height} '
            'origin=${bufferedFrame.originX},${bufferedFrame.originY}',
          );
        }
      }

      await for (final frame in FrameExtractor.extractFrames(
        videoPath: videoPath,
        duration: duration,
        useBGRA: true,
      )) {
        final videoFrameIndex = frame.frameIndex;
        if (videoFrameIndex == null) {
          throw StateError('Native video frame index is missing.');
        }

        if (saveWhiteBallFullFrames &&
            isWhiteBall &&
            videoFrameIndex >= 720 &&
            videoFrameIndex <= 740) {
          final fullFrameStopwatch = Stopwatch()..start();

          final fullImage = FrameExtractor.decodeFrameRoi(
            frame,
            minX: 0,
            minY: 0,
            maxX: frame.width!,
            maxY: frame.height!,
          );

          if (fullImage == null) {
            throw StateError('Full frame diagnostic decode failed.');
          }

          final directory = Directory(
            '${Directory.systemTemp.parent.path}/Documents',
          );
          await directory.create(recursive: true);

          final frameNumber = videoFrameIndex.toString().padLeft(4, '0');

          final path =
              '${directory.path}/white_ball_full_frame'
              '$frameNumber.png';

          await File(path).writeAsBytes(img.encodePng(fullImage));

          fullFrameStopwatch.stop();

          debugPrint(
            'WHITE BALL FULL FRAME '
            'frame=$videoFrameIndex '
            'ptsUs=${frame.position.inMicroseconds} '
            'size=${fullImage.width}x${fullImage.height} '
            'elapsedMs=${fullFrameStopwatch.elapsedMicroseconds / 1000.0} '
            'path=$path',
          );
        }

        if (pendingLocalFinalize != null) {
          final trigger = pendingLocalTriggerFrame;
          final radius = pendingLocalRadius;
          final history = pendingLocalHistory;
          final width = frame.width;
          final height = frame.height;

          if (trigger == null || radius == null || history == null) {
            finishPendingLocalMeasurement('Missing pending state');
          } else if (!putterFrameBuffer.canAppend) {
            finishPendingLocalMeasurement('Additional frame limit');
          } else if (videoFrameIndex !=
              trigger + putterFrameBuffer.additionalFrameCount + 1) {
            finishPendingLocalMeasurement('Non-consecutive frame');
          } else if (width == null ||
              height == null ||
              width <= 0 ||
              height <= 0) {
            finishPendingLocalMeasurement('Invalid frame dimensions');
          } else {
            final additionalStopwatch = Stopwatch()..start();

            final additionalImage = FrameExtractor.decodeFrameRoi(
              frame,
              minX: 0,
              minY: 0,
              maxX: width,
              maxY: height,
            );

            additionalStopwatch.stop();
            putterBufferMicroseconds += additionalStopwatch.elapsedMicroseconds;

            if (additionalImage == null) {
              finishPendingLocalMeasurement('Additional frame decode failed');
            } else {
              putterFrameBuffer.addCropped(
                image: additionalImage,
                frameIndex: videoFrameIndex,
                timestamp: frame.position,
                originX: 0,
                originY: 0,
              );

              debugPrint(
                'ADAPTIVE LOCAL FRAME ADDED '
                'frame=$videoFrameIndex '
                'ptsUs=${frame.position.inMicroseconds} '
                'storedFrames=${putterFrameBuffer.length} '
                'additionalFrames=${putterFrameBuffer.additionalFrameCount}',
              );

              final candidate = analyzeWhiteBallLocally(
                videoFrameIndex: trigger,
                whiteBallRadius: radius,
                analysisHistory: history,
              );

              final previous = pendingLocalSelection;

              if (previous == null || !previous.isConfirmed) {
                pendingLocalSelection = candidate;
              } else if (candidate.isConfirmed &&
                  candidate.movementStartFrame == previous.movementStartFrame &&
                  candidate.selectedSaturation == previous.selectedSaturation &&
                  candidate.hasRequiredInitialSpeedFrames) {
                pendingLocalSelection = candidate;
              } else {
                debugPrint(
                  'ADAPTIVE LOCAL RESULT RETAINED '
                  'previousOnset=${previous.movementStartFrame} '
                  'candidateOnset=${candidate.movementStartFrame} '
                  'previousSaturation=${previous.selectedSaturation} '
                  'candidateSaturation=${candidate.selectedSaturation} '
                  'candidateConfirmed=${candidate.isConfirmed} '
                  'candidateReason=${candidate.reason}',
                );
              }

              if (pendingLocalSelection?.needsAdditionalFrames == false) {
                finishPendingLocalMeasurement('Required frames available');
              } else if (!putterFrameBuffer.canAppend) {
                finishPendingLocalMeasurement('Additional frame limit');
              }
            }
          }
        }

        // After tracking ends, collect diagnostic images only.
        if (_ballTracker.trackingEnded) {
          if (videoFrameIndex >= 740) {
            break;
          }
          continue;
        }

        // FRAME389 HSV DIAGNOSTIC: read selected BGRA pixels only.
        if (videoFrameIndex == 389 &&
            frame.pixelFormat == 'BGRA8888' &&
            frame.width != null &&
            frame.height != null &&
            frame.bytesPerRow != null) {
          for (final point in <(int, int)>[
            (503, 755),
            (503, 725),
            (503, 685),
            (452, 906),
          ]) {
            final (x, y) = point;
            if (x < 0 || y < 0 || x >= frame.width! || y >= frame.height!) {
              continue;
            }
            final offset = y * frame.bytesPerRow! + x * 4;
            final bytes = frame.imageBytes;
            final blue = bytes[offset];
            final green = bytes[offset + 1];
            final red = bytes[offset + 2];
            final hsv = ColorDetector.rgbToHsv(
              red: red,
              green: green,
              blue: blue,
            );
            debugPrint(
              'FRAME389 HSV DIAGNOSTIC '
              'x=$x y=$y '
              'RGB=($red,$green,$blue) '
              'H=${hsv.hue.toStringAsFixed(1)} '
              'S=${hsv.saturation.toStringAsFixed(3)} '
              'V=${hsv.value.toStringAsFixed(3)} '
              'yellow=${ColorDetector.isYellow(hsv)} '
              'red=${ColorDetector.isRed(hsv)}',
            );
          }
        }

        // FRAME389 MASK DIAGNOSTIC: save original ROI and yellow mask.
        if (videoFrameIndex == 389 && frame.pixelFormat == 'BGRA8888') {
          final roi = FrameExtractor.decodeFrameRoi(
            frame,
            minX: 350,
            minY: 600,
            maxX: 650,
            maxY: 1000,
          );

          if (roi != null) {
            final yellowMask = img.Image(width: roi.width, height: roi.height);

            var yellowCount = 0;

            for (var y = 0; y < roi.height; y++) {
              for (var x = 0; x < roi.width; x++) {
                final pixel = roi.getPixel(x, y);
                final red = pixel.r.toInt();
                final green = pixel.g.toInt();
                final blue = pixel.b.toInt();

                final isTooDark = red < 64 && green < 64 && blue < 64;

                final isYellow =
                    !isTooDark &&
                    ColorDetector.isYellow(
                      ColorDetector.rgbToHsv(
                        red: red,
                        green: green,
                        blue: blue,
                      ),
                    );

                if (isYellow) yellowCount++;

                yellowMask.setPixelRgb(
                  x,
                  y,
                  isYellow ? 255 : 0,
                  isYellow ? 255 : 0,
                  isYellow ? 255 : 0,
                );
              }
            }

            final directory = Directory(
              '${Directory.systemTemp.parent.path}/Documents',
            );
            await directory.create(recursive: true);

            final originalPath =
                '${directory.path}/puttphysics_frame389_original.png';
            final maskPath =
                '${directory.path}/puttphysics_frame389_yellow_mask.png';

            await File(originalPath).writeAsBytes(img.encodePng(roi));
            await File(maskPath).writeAsBytes(img.encodePng(yellowMask));

            debugPrint(
              'FRAME389 MASK DIAGNOSTIC '
              'original=$originalPath '
              'mask=$maskPath '
              'yellowPixels=$yellowCount',
            );
          }
        }

        final imageDecodeStopwatch = Stopwatch()..start();
        final decodedImage = _frameAnalysisCount == 0
            ? FrameExtractor.decodeFrame(frame)
            : null;
        imageDecodeStopwatch.stop();
        imageDecodeMicroseconds += imageDecodeStopwatch.elapsedMicroseconds;

        if (_frameAnalysisCount == 0 && decodedImage == null) {
          continue;
        }

        final frameWidth = frame.width ?? decodedImage?.width;
        final frameHeight = frame.height ?? decodedImage?.height;

        if (frameWidth == null || frameHeight == null) {
          throw StateError('Video frame dimensions are missing.');
        }

        // BGRA diagnostic: save only the first decoded frame.
        if (_frameAnalysisCount == 0 && decodedImage != null) {
          final diagnosticPath =
              '${Directory.systemTemp.parent.path}/Documents/puttphysics_bgra_first_frame.png';
          final pngBytes = img.encodePng(decodedImage);
          await File(diagnosticPath).writeAsBytes(pngBytes);
          debugPrint('BGRA DIAGNOSTIC PNG path=$diagnosticPath');
          debugPrint(
            'BGRA DIAGNOSTIC SIZE '
            'width=${decodedImage.width} '
            'height=${decodedImage.height}',
          );
        }

        // Dynamic ROI: include the last tracked ball and its PTS prediction.
        // Expand the search after misses to allow reacquisition.
        final lastBall = _ballTracker.lastTrackedBall;
        final predictedBall = _ballTracker.predictPosition(frame.position);

        final roiBaseX = lastBall?.centerX ?? ballPosition.dx;
        final roiBaseY = lastBall?.centerY ?? ballPosition.dy;

        final missedFrames = _ballTracker.missedFrameCount;
        final roiMargin = BallSearchRoi.margin(
          movementStarted: _ballTracker.movementStarted,
          movementPending: _ballTracker.movementPending,
          missedFrames: missedFrames,
        );

        final roiMinX =
            [
              roiBaseX,
              if (predictedBall != null) predictedBall.x,
            ].reduce((a, b) => a < b ? a : b) -
            roiMargin;

        final roiMaxX =
            [
              roiBaseX,
              if (predictedBall != null) predictedBall.x,
            ].reduce((a, b) => a > b ? a : b) +
            roiMargin;

        final roiMinY =
            [
              roiBaseY,
              if (predictedBall != null) predictedBall.y,
            ].reduce((a, b) => a < b ? a : b) -
            roiMargin;

        final roiMaxY =
            [
              roiBaseY,
              if (predictedBall != null) predictedBall.y,
            ].reduce((a, b) => a > b ? a : b) +
            roiMargin;

        final imageInspectStopwatch = Stopwatch()..start();
        final roiX1 = roiMinX.floor().clamp(0, frameWidth);
        final roiY1 = roiMinY.floor().clamp(0, frameHeight);
        final roiX2 = roiMaxX.ceil().clamp(0, frameWidth);
        final roiY2 = roiMaxY.ceil().clamp(0, frameHeight);

        final imageInfo = isWhiteBall
            ? null
            : decodedImage != null
            ? ImageInspector.inspectDecoded(
                decodedImage,
                debugFrameIndex: (DebugLog.verbose || videoFrameIndex == 389)
                    ? videoFrameIndex
                    : null,
                minX: roiX1,
                minY: roiY1,
                maxX: roiX2,
                maxY: roiY2,
              )
            : ImageInspector.inspectFrameRoi(
                frame,
                debugFrameIndex: (DebugLog.verbose || videoFrameIndex == 389)
                    ? videoFrameIndex
                    : null,
                minX: roiX1,
                minY: roiY1,
                maxX: roiX2,
                maxY: roiY2,
              );
        final whiteBallResult = isWhiteBall
            ? WhiteBallFrameDetector.detect(
                frame: frame,
                predictedX: predictedBall?.x ?? roiBaseX,
                predictedY: predictedBall?.y ?? roiBaseY,
                radius: whiteBallRadius!,
                diagnostic: videoFrameIndex >= 423 && videoFrameIndex <= 426,
              )
            : null;

        imageInspectStopwatch.stop();
        imageInspectMicroseconds += imageInspectStopwatch.elapsedMicroseconds;

        if (!isWhiteBall && imageInfo == null) {
          throw StateError(
            'Ball ROI inspection failed at frame $videoFrameIndex.',
          );
        }

        if (isWhiteBall &&
            videoFrameIndex >= 423 &&
            videoFrameIndex <= 426 &&
            whiteBallResult != null) {
          final directory = Directory(
            '${Directory.systemTemp.parent.path}/Documents',
          );
          await directory.create(recursive: true);

          final images = <String, img.Image?>{
            'original': whiteBallResult.diagnosticOriginal,
            'mask': whiteBallResult.diagnosticMask,
            'fit': whiteBallResult.diagnosticFit,
          };

          for (final entry in images.entries) {
            final image = entry.value;
            if (image == null) continue;

            final path =
                '${directory.path}/white_ball_frame'
                '${videoFrameIndex}_${entry.key}.png';

            await File(path).writeAsBytes(img.encodePng(image));

            debugPrint(
              'WHITE BALL FIT IMAGE '
              'frame=$videoFrameIndex '
              'type=${entry.key} '
              'path=$path',
            );
          }
        }

        final detectedCandidates = isWhiteBall
            ? <BallCandidate>[?whiteBallResult?.candidate]
            : imageInfo!.ballCandidates;

        if (isWhiteBall &&
            (DebugLog.verbose ||
                _frameAnalysisCount == 0 ||
                whiteBallResult?.candidate == null)) {
          DebugLog.print(
            'WHITE BALL VIDEO DETECT '
            'frame=$videoFrameIndex '
            'ptsUs=${frame.position.inMicroseconds} '
            'x=${whiteBallResult?.candidate?.centerX} '
            'y=${whiteBallResult?.candidate?.centerY} '
            'radius=$whiteBallRadius '
            'points=${whiteBallResult?.acceptedPoints} '
            'whiteRatio=${whiteBallResult?.interiorWhiteRatio}',
          );
        }

        if (_frameAnalysisCount == 0 && decodedImage != null) {
          final saved = _confirmedMarkerPositions;
          final markerPositions = MarkerPosition.values;

          final markers =
              saved != null &&
                  markerPositions.every((p) => saved.containsKey(p.name))
              ? [
                  for (final position in markerPositions)
                    MarkerCandidate(
                      position: position,
                      centerX: saved[position.name]!.dx,
                      centerY: saved[position.name]!.dy,
                      width: 1,
                      height: 1,
                      pixelCount: 1,
                    ),
                ]
              : MarkerDetector.detectDecoded(decodedImage);

          debugPrint(
            'CALIBRATION MARKER SOURCE '
            '${saved != null && markerPositions.every((p) => saved.containsKey(p.name)) ? "manual" : "automatic"}',
          );

          debugPrint('MARKER DETECTION count=${markers.length}');

          for (final marker in markers) {
            debugPrint(
              'MARKER '
              'position=${marker.position.name} '
              'x=${marker.centerX.toStringAsFixed(1)} '
              'y=${marker.centerY.toStringAsFixed(1)} '
              'width=${marker.width} '
              'height=${marker.height} '
              'pixels=${marker.pixelCount}',
            );
          }

          calibration = MarkerCalibration.calculate(markers);

          if (calibration != null) {
            debugPrint(
              'CALIBRATION '
              'top=${calibration.topDistancePixels.toStringAsFixed(2)}px '
              'topScale=${calibration.topScale.pixelsPerMillimeter.toStringAsFixed(4)}px/mm',
            );

            debugPrint(
              'CALIBRATION '
              'bottom=${calibration.bottomDistancePixels.toStringAsFixed(2)}px '
              'bottomScale=${calibration.bottomScale.pixelsPerMillimeter.toStringAsFixed(4)}px/mm',
            );

            final leftVerticalScale =
                calibration.leftDistancePixels /
                MarkerCalibration.verticalMarkerDistanceMillimeters;

            final rightVerticalScale =
                calibration.rightDistancePixels /
                MarkerCalibration.verticalMarkerDistanceMillimeters;

            debugPrint(
              'CALIBRATION VERTICAL '
              'left=${calibration.leftDistancePixels.toStringAsFixed(2)}px '
              'leftScale=${leftVerticalScale.toStringAsFixed(4)}px/mm',
            );

            debugPrint(
              'CALIBRATION VERTICAL '
              'right=${calibration.rightDistancePixels.toStringAsFixed(2)}px '
              'rightScale=${rightVerticalScale.toStringAsFixed(4)}px/mm',
            );

            debugPrint(
              'CALIBRATION '
              'scaleDifference=${(calibration.scaleDifferenceRatio * 100).toStringAsFixed(1)}%',
            );
          }
        }

        _frameAnalysisCount++;

        if (!_ballTracker.movementStarted) {
          final putterBufferStopwatch = Stopwatch()..start();
          final putterMinY = (ballPosition.dy - 200).floor().clamp(
            0,
            frameHeight,
          );

          final putterImage = FrameExtractor.decodeFrameRoi(
            frame,
            minX: 0,
            minY: putterMinY,
            maxX: frameWidth,
            maxY: frameHeight,
          );

          if (putterImage != null) {
            putterFrameBuffer.addCropped(
              image: putterImage,
              frameIndex: videoFrameIndex,
              timestamp: frame.position,
              originX: 0,
              originY: putterMinY,
            );
          }

          putterBufferStopwatch.stop();
          putterBufferMicroseconds += putterBufferStopwatch.elapsedMicroseconds;
        }

        if (_frameAnalysisCount >= 370 && _frameAnalysisCount <= 395) {
          DebugLog.print(
            'INITIAL CANDIDATES '
            'frame=$_frameAnalysisCount '
            'count=${detectedCandidates.length}',
          );

          for (var i = 0; i < detectedCandidates.length; i++) {
            final candidate = detectedCandidates[i];

            DebugLog.print(
              'INITIAL CANDIDATE '
              'frame=$_frameAnalysisCount '
              'index=$i '
              'x=${candidate.centerX.toStringAsFixed(1)} '
              'y=${candidate.centerY.toStringAsFixed(1)} '
              'r=${candidate.radius.toStringAsFixed(1)} '
              'confidence=${candidate.confidence.toStringAsFixed(3)} '
              'combined=${candidate.isCombinedRedYellow} '
              'motionBlur=${candidate.isMotionBlur}',
            );
          }
        }

        final savedMarkers = _confirmedMarkerPositions;
        final hasCompleteMarkers =
            savedMarkers != null &&
            MarkerPosition.values.every(
              (position) => savedMarkers.containsKey(position.name),
            );

        final initialSearch =
            _ballTracker.lastTrackedBall == null &&
            hasCompleteMarkers &&
            _confirmedBallPosition == null;

        final ballCandidates = initialSearch
            ? detectedCandidates.where((candidate) {
                return InitialBallSearchRegion.contains(
                  markers: savedMarkers,
                  point: Offset(candidate.centerX, candidate.centerY),
                );
              }).toList()
            : detectedCandidates;

        final movementStartedBeforeTrack = _ballTracker.movementStarted;
        final trackingEndedBeforeTrack = _ballTracker.trackingEnded;

        final trackedBall = _ballTracker.track(
          frameIndex: videoFrameIndex,
          timestamp: frame.position,
          candidates: ballCandidates,
          initialPositionX: _confirmedBallPosition?.dx,
          initialPositionY: _confirmedBallPosition?.dy,
        );

        if (isWhiteBall) {
          final previousBall = _trackingSession.length > 0
              ? _trackingSession.balls.last
              : null;

          final detected = whiteBallResult?.candidate;

          final dx = trackedBall != null && previousBall != null
              ? trackedBall.centerX - previousBall.centerX
              : null;

          final dy = trackedBall != null && previousBall != null
              ? trackedBall.centerY - previousBall.centerY
              : null;

          debugPrint(
            'WHITE BALL MOTION DIAGNOSTIC '
            'frame=$videoFrameIndex '
            'ptsUs=${frame.position.inMicroseconds} '
            'detectedX=${detected?.centerX.toStringAsFixed(3)} '
            'detectedY=${detected?.centerY.toStringAsFixed(3)} '
            'x=${trackedBall?.centerX.toStringAsFixed(3)} '
            'y=${trackedBall?.centerY.toStringAsFixed(3)} '
            'previousFrame=${previousBall?.frameIndex} '
            'dx=${dx?.toStringAsFixed(3)} '
            'dy=${dy?.toStringAsFixed(3)} '
            'initialX=${_confirmedBallPosition?.dx} '
            'initialY=${_confirmedBallPosition?.dy} '
            'points=${whiteBallResult?.acceptedPoints} '
            'whiteRatio=${whiteBallResult?.interiorWhiteRatio} '
            'movementStarted=${_ballTracker.movementStarted} '
            'missed=${_ballTracker.missedFrameCount}',
          );
        }

        if ((videoFrameIndex >= 245 && videoFrameIndex <= 255) ||
            (videoFrameIndex >= 370 && videoFrameIndex <= 394)) {
          final previousBall = _trackingSession.length > 0
              ? _trackingSession.balls.last
              : null;
          final dx = trackedBall != null && previousBall != null
              ? trackedBall.centerX - previousBall.centerX
              : null;
          final dy = trackedBall != null && previousBall != null
              ? trackedBall.centerY - previousBall.centerY
              : null;

          debugPrint(
            'BALL DIAGNOSTIC '
            'frame=$videoFrameIndex '
            'candidates=${ballCandidates.length} '
            'x=${trackedBall?.centerX.toStringAsFixed(1) ?? "N/A"} '
            'y=${trackedBall?.centerY.toStringAsFixed(1) ?? "N/A"} '
            'dx=${dx?.toStringAsFixed(1) ?? "N/A"} '
            'dy=${dy?.toStringAsFixed(1) ?? "N/A"} '
            'movementStarted=${_ballTracker.movementStarted} '
            'missed=${_ballTracker.missedFrameCount}',
          );
        }

        if (!trackingEndedBeforeTrack && _ballTracker.trackingEnded) {
          debugPrint(
            'BALL TRACKING ENDED '
            'frame=$videoFrameIndex '
            'ptsUs=${frame.position.inMicroseconds} '
            'missedFrames=${_ballTracker.missedFrameCount}',
          );
          if (saveWhiteBallFullFrames && isWhiteBall && videoFrameIndex < 740) {
            continue;
          }
          break;
        }

        if (!movementStartedBeforeTrack && _ballTracker.movementStarted) {
          final headBuffer = PutterFrameBuffer(
            capacity: putterFrameBuffer.capacity,
            additionalCapacity: 0,
          );

          for (final bufferedFrame in putterFrameBuffer.frames) {
            headBuffer.addCropped(
              image: bufferedFrame.image,
              frameIndex: bufferedFrame.frameIndex,
              timestamp: bufferedFrame.timestamp,
              originX: bufferedFrame.originX,
              originY: bufferedFrame.originY,
            );
          }

          headBuffer.freeze();
          putterFrameBuffer.freeze();

          debugPrint(
            'ADAPTIVE BUFFER INITIALIZED '
            'triggerFrame=$videoFrameIndex '
            'headFrames=${headBuffer.length} '
            'ballFrames=${putterFrameBuffer.length} '
            'maxAdditional=${putterFrameBuffer.additionalCapacity}',
          );

          final analysisHistory = _trackingSession.balls;
          final measurementHistory = [...analysisHistory, ?trackedBall];
          final originalOnset =
              _ballTracker.movementStartFrame ?? videoFrameIndex;
          final measurementCalibration = calibration;

          WhiteBallSaturationSelection? whiteBallSelection;

          if (isWhiteBall && whiteBallRadius != null) {
            whiteBallSelection = analyzeWhiteBallLocally(
              videoFrameIndex: videoFrameIndex,
              whiteBallRadius: whiteBallRadius,
              analysisHistory: analysisHistory,
            );
          }

          void finalizeSelection(WhiteBallSaturationSelection? selection) {
            finalizeLocalMeasurement(
              headBuffer: headBuffer,
              videoFrameIndex: videoFrameIndex,
              originalMovementStartFrame: originalOnset,
              whiteBallSelection: selection,
              ballHistory: measurementHistory,
              measurementCalibration: measurementCalibration,
            );
          }

          if (whiteBallSelection?.needsAdditionalFrames == true &&
              whiteBallRadius != null &&
              putterFrameBuffer.canAppend) {
            pendingLocalTriggerFrame = videoFrameIndex;
            pendingLocalRadius = whiteBallRadius;
            pendingLocalHistory = analysisHistory;
            pendingLocalSelection = whiteBallSelection;
            pendingLocalFinalize = finalizeSelection;

            debugPrint(
              'ADAPTIVE LOCAL ANALYSIS PENDING '
              'triggerFrame=$videoFrameIndex '
              'storedFrames=${putterFrameBuffer.length} '
              'reason=${whiteBallSelection?.reason}',
            );
          } else {
            finalizeSelection(whiteBallSelection);
          }
        }

        if (trackedBall == null) {
          final largestBlob = imageInfo?.largestBlob;

          DebugLog.print(
            'AutoTrackMiss '
            'frame=$_frameAnalysisCount '
            'time=${frame.position.inMilliseconds}ms '
            'candidates=${detectedCandidates.length} '
            'targetPixels=${imageInfo?.targetColorPixels ?? 0} '
            'blobs=${imageInfo?.blobCount ?? 0} '
            'largestPixels=${largestBlob?.pixelCount ?? 0} '
            'largestWidth=${largestBlob?.width ?? 0} '
            'largestHeight=${largestBlob?.height ?? 0} '
            'largestFill=${largestBlob?.fillRatio.toStringAsFixed(3) ?? '-'} '
            'missedFrames=${_ballTracker.missedFrameCount}',
          );
          continue;
        }

        if (_trackingSession.length == 0 && _confirmedBallPosition != null) {
          final dx = trackedBall.centerX - _confirmedBallPosition!.dx;
          final dy = trackedBall.centerY - _confirmedBallPosition!.dy;
          final distance = Offset(dx, dy).distance;

          DebugLog.print(
            'INITIAL BALL POSITION CHECK '
            'confirmedX=${_confirmedBallPosition!.dx.toStringAsFixed(1)} '
            'confirmedY=${_confirmedBallPosition!.dy.toStringAsFixed(1)} '
            'trackedX=${trackedBall.centerX.toStringAsFixed(1)} '
            'trackedY=${trackedBall.centerY.toStringAsFixed(1)} '
            'distance=${distance.toStringAsFixed(1)}px',
          );
        }

        _trackingSession.add(trackedBall);

        final metrics = _trackingSession.latestMetrics();
        final smoothedMetrics = _trackingSession.latestSmoothedMetrics();

        DebugLog.print(
          'AutoTrackedBall '
          'frame=${trackedBall.frameIndex} '
          'time=${trackedBall.timestamp.inMilliseconds}ms '
          'x=${trackedBall.centerX.toStringAsFixed(1)} '
          'y=${trackedBall.centerY.toStringAsFixed(1)} '
          'conf=${(trackedBall.confidence * 100).toStringAsFixed(1)}%',
        );

        if (calibration != null) {
          final pixelsPerMillimeter = calibration.pixelsPerMillimeterAtY(
            trackedBall.centerY,
          );

          DebugLog.print(
            'BALL SCALE '
            'frame=${trackedBall.frameIndex} '
            'y=${trackedBall.centerY.toStringAsFixed(1)} '
            'scale=${pixelsPerMillimeter.toStringAsFixed(4)}px/mm',
          );
        }

        if (metrics != null) {
          DebugLog.print(
            'AutoTrackingMetrics '
            'dt=${metrics.deltaTimeSeconds.toStringAsFixed(4)}s '
            'distance=${metrics.distancePixels.toStringAsFixed(2)}px '
            'speed=${metrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s',
          );

          if (calibration != null &&
              _confirmedBallPosition != null &&
              _trackingSession.length >= 2) {
            final previousBall =
                _trackingSession.balls[_trackingSession.length - 2];

            final realSpeed = RealSpeedCalculator.calculate(
              calibration: calibration,
              previous: previousBall,
              current: trackedBall,
              metrics: metrics,
            );

            if (realSpeed != null) {
              DebugLog.print(
                'REAL SPEED '
                'frame=${previousBall.frameIndex}->${trackedBall.frameIndex} '
                'middleY=${realSpeed.middleY.toStringAsFixed(1)} '
                'scale=${realSpeed.pixelsPerMillimeter.toStringAsFixed(4)}px/mm '
                'speed=${realSpeed.speedMillimetersPerSecond.toStringAsFixed(1)}mm/s '
                'speed=${realSpeed.speedMetersPerSecond.toStringAsFixed(3)}m/s',
              );
            }
          }
        }

        if (smoothedMetrics != null) {
          DebugLog.print(
            'AutoTrackingSmoothed '
            'dt=${smoothedMetrics.deltaTimeSeconds.toStringAsFixed(4)}s '
            'distance=${smoothedMetrics.distancePixels.toStringAsFixed(2)}px '
            'speed=${smoothedMetrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s',
          );
        }
      }

      finishPendingLocalMeasurement('Analysis loop ended');

      analysisStopwatch.stop();
      debugPrint(
        'PUTTER BUFFER TIMING '
        'totalMs=${(putterBufferMicroseconds / 1000).toStringAsFixed(1)}',
      );
      debugPrint(
        'IMAGE DECODE TIMING '
        'totalMs=${(imageDecodeMicroseconds / 1000).toStringAsFixed(1)} '
        'averageMs=${_frameAnalysisCount == 0 ? 0 : (imageDecodeMicroseconds / 1000 / _frameAnalysisCount).toStringAsFixed(2)}',
      );
      debugPrint(
        "IMAGE INSPECT TIMING totalMs=${(imageInspectMicroseconds / 1000).toStringAsFixed(1)} averageMs=${_frameAnalysisCount == 0 ? 0 : (imageInspectMicroseconds / 1000 / _frameAnalysisCount).toStringAsFixed(2)}",
      );
      debugPrint(
        'VIDEO ANALYSIS TIMING '
        'frames=$_frameAnalysisCount '
        'elapsedMs=${analysisStopwatch.elapsedMilliseconds} '
        'elapsedSeconds=${(analysisStopwatch.elapsedMilliseconds / 1000).toStringAsFixed(2)}',
      );

      DebugLog.print(
        'AutoTracking finished '
        'frames=$_frameAnalysisCount '
        'tracked=${_trackingSession.length}',
      );

      final peak = _trackingSession.peakMetrics();
      final smoothedPeak = _trackingSession.smoothedPeakMetrics();

      RealSpeedResult? smoothedRealSpeed;

      if (calibration != null &&
          _confirmedBallPosition != null &&
          smoothedPeak != null) {
        smoothedRealSpeed = RealSpeedCalculator.calculate(
          calibration: calibration,
          previous: smoothedPeak.previous,
          current: smoothedPeak.current,
          metrics: smoothedPeak.metrics,
        );
      }

      if (peak != null) {
        debugPrint(
          'RAW PEAK SPEED '
          'previousFrame=${peak.previous.frameIndex} '
          'frame=${peak.current.frameIndex} '
          'time=${peak.current.timestamp.inMilliseconds}ms '
          'speed=${peak.metrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s '
          'distance=${peak.metrics.distancePixels.toStringAsFixed(2)}px '
          'dt=${peak.metrics.deltaTimeSeconds.toStringAsFixed(4)}s',
        );

        final continuousMetrics = _trackingSession.continuousMetrics();
        final peakIndex = continuousMetrics.indexWhere(
          (item) =>
              item.previous.frameIndex == peak.previous.frameIndex &&
              item.current.frameIndex == peak.current.frameIndex,
        );

        if (peakIndex >= 0) {
          debugPrint('===== PEAK CONTEXT =====');

          final start = peakIndex - 3 < 0 ? 0 : peakIndex - 3;
          final end = peakIndex + 3 >= continuousMetrics.length
              ? continuousMetrics.length - 1
              : peakIndex + 3;

          for (var i = start; i <= end; i++) {
            final item = continuousMetrics[i];

            debugPrint(
              'PEAK CONTEXT '
              'frame=${item.previous.frameIndex}->${item.current.frameIndex} '
              'time=${item.current.timestamp.inMilliseconds}ms '
              'distance=${item.metrics.distancePixels.toStringAsFixed(2)}px '
              'speed=${item.metrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s'
              '${i == peakIndex ? ' <-- PEAK' : ''}',
            );
          }
        }
      }

      if (smoothedPeak != null) {
        debugPrint(
          'SMOOTHED PEAK SPEED '
          'startFrame=${smoothedPeak.previous.frameIndex} '
          'frame=${smoothedPeak.current.frameIndex} '
          'time=${smoothedPeak.current.timestamp.inMilliseconds}ms '
          'speed=${smoothedPeak.metrics.speedPixelsPerSecond.toStringAsFixed(2)}px/s '
          'distance=${smoothedPeak.metrics.distancePixels.toStringAsFixed(2)}px '
          'dt=${smoothedPeak.metrics.deltaTimeSeconds.toStringAsFixed(4)}s',
        );
      }

      BallInitialSpeedResult? ballInitialSpeedResult;

      final initialSpeedSamples = isWhiteBall
          ? (whiteInitialSpeedSamples ?? const <BallInitialSpeedSample>[])
          : [
              for (final ball in _trackingSession.balls)
                BallInitialSpeedSample(
                  frameIndex: ball.frameIndex,
                  timestamp: ball.timestamp,
                  centerX: ball.centerX,
                  centerY: ball.centerY,
                ),
            ];

      final confirmedInitialSpeedFrame = initialSpeedMovementStartFrame;

      if (calibration != null && confirmedInitialSpeedFrame != null) {
        ballInitialSpeedResult = BallInitialSpeedCalculator.calculate(
          calibration: calibration,
          samples: initialSpeedSamples,
          movementStartFrame: confirmedInitialSpeedFrame,
        );
      }

      if (ballInitialSpeedResult != null) {
        debugPrint(
          'BALL INITIAL SPEED RESULT '
          'source=${isWhiteBall ? "white_local" : "global_tracking"} '
          'startFrame=${ballInitialSpeedResult.startFrame} '
          'endFrame=${ballInitialSpeedResult.endFrame} '
          'distance=${ballInitialSpeedResult.distanceMillimeters.toStringAsFixed(3)}mm '
          'dt=${ballInitialSpeedResult.deltaTimeSeconds.toStringAsFixed(6)}s '
          'speed=${ballInitialSpeedResult.speedMetersPerSecond.toStringAsFixed(3)}m/s '
          'intervalSpeeds=${ballInitialSpeedResult.intervalSpeeds.map((v) => v.toStringAsFixed(3)).join(",")}',
        );
      } else {
        final reason = calibration == null
            ? 'Calibration unavailable'
            : initialSpeedMovementStartFrame == null
            ? 'Movement start unavailable'
            : 'Required samples missing or invalid';

        debugPrint(
          'BALL INITIAL SPEED UNAVAILABLE '
          'source=${isWhiteBall ? "white_local" : "global_tracking"} '
          'movementStartFrame=$initialSpeedMovementStartFrame '
          'samples=${initialSpeedSamples.length} '
          'reason=$reason',
        );
      }

      if (_putterTrackingReport == null) {
        final saturationLabel = isWhiteBall ? '採用彩度: 未確定\n' : '';

        _putterTrackingReport =
            'パター解析結果\n'
            '$saturationLabel'
            'ボール移動開始: 未確定\n'
            '推定速度: 計測できませんでした\n'
            '理由: ボール移動開始を検知できませんでした';

        debugPrint(
          'PUTTER TRACKING REPORT UNAVAILABLE '
          'reason=Movement start not detected',
        );
      }

      final confirmedPutterSpeedMps = measuredPutterSpeedMps;

      final smashFactor =
          ballInitialSpeedResult != null && confirmedPutterSpeedMps != null
          ? ballInitialSpeedResult.smashFactor(confirmedPutterSpeedMps)
          : null;

      final initialSpeedReport = ballInitialSpeedResult != null
          ? '\nボール初速計測フレーム: '
                '${ballInitialSpeedResult.startFrame} → '
                '${ballInitialSpeedResult.endFrame}\n'
                'ボール推定初速: '
                '${ballInitialSpeedResult.speedMetersPerSecond.toStringAsFixed(3)} m/s'
          : '\nボール推定初速: 計測できませんでした';

      final smashFactorReport = smashFactor != null
          ? '\nミート率: ${smashFactor.toStringAsFixed(3)}'
          : '\nミート率: 計測できませんでした';

      _putterTrackingReport =
          '${_putterTrackingReport ?? ""}'
          '$initialSpeedReport'
          '$smashFactorReport';

      debugPrint(
        'SMASH FACTOR RESULT '
        'putterSpeed=${measuredPutterSpeedMps?.toStringAsFixed(3) ?? "N/A"} '
        'ballSpeed=${ballInitialSpeedResult?.speedMetersPerSecond.toStringAsFixed(3) ?? "N/A"} '
        'smashFactor=${smashFactor?.toStringAsFixed(3) ?? "N/A"}',
      );

      if (mounted) {
        setState(() {
          _resultPutterSpeedMps = measuredPutterSpeedMps;
          _resultBallInitialSpeedMps =
              ballInitialSpeedResult?.speedMetersPerSecond;
          _resultSmashFactor = smashFactor;

          if (smoothedRealSpeed != null) {
            _analysisResultMessage =
                '解析完了: ${_trackingSession.length}フレーム追跡 / '
                '実速度 ${smoothedRealSpeed.speedMetersPerSecond.toStringAsFixed(3)} m/s '
                '(平滑化)';
          } else if (smoothedPeak != null) {
            _analysisResultMessage =
                '解析完了: ${_trackingSession.length}フレーム追跡 / '
                '最大速度 ${smoothedPeak.metrics.speedPixelsPerSecond.toStringAsFixed(1)} px/s '
                '(平滑化)';
          } else if (peak != null) {
            _analysisResultMessage =
                '解析完了: ${_trackingSession.length}フレーム追跡 / '
                '最大速度 ${peak.metrics.speedPixelsPerSecond.toStringAsFixed(1)} px/s '
                '(Raw)';
          } else {
            _analysisResultMessage = '解析完了: ${_trackingSession.length}フレーム追跡';
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isAnalyzingVideo = false;
        });
      } else {
        _isAnalyzingVideo = false;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _videoPlayerController?.removeListener(_onVideoChanged);
    _videoPlayerController?.dispose();
    _cameraController?.dispose();
    super.dispose();
  }

  Widget _buildResultMetric(String label, double? value, String unit) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value?.toStringAsFixed(3) ?? '—',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          Text(
            unit.isEmpty ? ' ' : unit,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactAnalysisSummary() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        children: [
          _buildResultMetric('ヘッド速度', _resultPutterSpeedMps, 'm/s'),
          _buildResultMetric('ボール初速', _resultBallInitialSpeedMps, 'm/s'),
          _buildResultMetric('ミート率', _resultSmashFactor, ''),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _confirmSessionEnd();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 100,
          leading: TextButton(
            onPressed: (_isRecording || _isAnalyzingVideo)
                ? null
                : _confirmSessionEnd,
            child: const Text(_sessionEndLabel),
          ),
          title: const Text('カメラ確認'),
        ),
        body: Column(
          children: [
            if (_analysisResultMessage != null && !_isAnalyzingVideo) ...[
              _buildCompactAnalysisSummary(),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _showAnalysisDetails = !_showAnalysisDetails;
                  });
                },
                icon: Icon(
                  _showAnalysisDetails ? Icons.expand_less : Icons.expand_more,
                ),
                label: Text(_showAnalysisDetails ? '解析詳細を閉じる' : '解析詳細を表示'),
              ),
              if (_showAnalysisDetails)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: SelectableText(
                      [
                        _analysisResultMessage!,
                        ?_putterTrackingReport,
                      ].join('\n\n'),
                    ),
                  ),
                ),
            ],
            if (_videoPlayerController == null)
              ElevatedButton.icon(
                onPressed: _captureInitialSetupImage,
                icon: const Icon(Icons.tune),
                label: const Text("初期設定"),
              ),
            ElevatedButton.icon(
              onPressed: (_isRecording || _isAnalyzingVideo)
                  ? null
                  : _selectVideo,
              icon: const Icon(Icons.video_library),
              label: const Text("動画を選択"),
            ),
            if (_selectedVideoName != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  '選択中の動画: $_selectedVideoName',
                  textAlign: TextAlign.center,
                ),
              ),
            if (_confirmedBallType != null)
              Padding(
                padding: const EdgeInsets.all(4),
                child: Text('設定済みボール: ${_confirmedBallType!.label}'),
              ),
            Expanded(
              child: VideoPlayerView(
                cameraController: _cameraController,
                initializeCameraFuture: _initializeCameraFuture,
                errorMessage: _errorMessage,
                videoController: _videoPlayerController,
                videoFps: _videoFps,
                onPreviousFrame: () {
                  _seekOneFrame(forward: false);
                },
                onNextFrame: () {
                  _seekOneFrame(forward: true);
                },
                onCaptureFrame: () {
                  _captureCurrentFrame();
                },
                onAnalyzeVideo: () {
                  _analyzeRecordedVideoFrames();
                },
                isAnalyzingVideo: _isAnalyzingVideo,
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _handleMainButton,
          child: Icon(_mainButtonIcon()),
        ),
      ),
    );
  }
}
