import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../lib/services/ball_tracker.dart';
import '../lib/services/white_ball_initializer.dart';
import '../lib/services/white_ball_frame_detector.dart';

import 'white_ball_frame_detector_test.dart' show toBgraFrame;
import '../lib/services/frame_extractor.dart';

void main() {
  test('White ball initialization to continuous tracking', () {
    const directory = 'test/fixtures/white_ball';

    final initialImage = img.decodeImage(
      File('$directory/frame_0000.png').readAsBytesSync(),
    )!;

    final initial = WhiteBallInitializer.detect(
      image: initialImage,
      approximateX: 510,
      approximateY: 1400,
    );

    expect(initial, isNotNull);

    final circle = initial!;

    print(
      'WHITE BALL INTEGRATION INITIAL '
      'x=${circle.centerX.toStringAsFixed(3)} '
      'y=${circle.centerY.toStringAsFixed(3)} '
      'radius=${circle.radius.toStringAsFixed(3)}',
    );

    final rows = File(
      '$directory/python_v4_results.csv',
    ).readAsLinesSync().skip(1).map((line) => line.split(','));

    final tracker = BallTracker();

    var stationaryDetected = 0;
    var movingDetected = 0;
    var trackedCount = 0;
    var falseMovement = false;
    var maximumStationaryError = 0.0;
    var maximumMovingError = 0.0;

    int? confirmedMovementFrame;

    for (final row in rows) {
      final index = int.parse(row[0]);

      if (index < 353 || index > 369) continue;

      final timestamp = Duration(
        microseconds: (double.parse(row[1]) * 1000000).round(),
      );

      final referenceX = double.parse(row[2]);
      final referenceY = double.parse(row[3]);

      final filename = 'frame_${index.toString().padLeft(4, '0')}.png';

      final image = img.decodeImage(
        File('$directory/$filename').readAsBytesSync(),
      )!;

      final rawFrame = toBgraFrame(image, index);

      final frame = ExtractedVideoFrame(
        position: timestamp,
        imageBytes: rawFrame.imageBytes,
        frameIndex: index,
        pixelFormat: rawFrame.pixelFormat,
        width: rawFrame.width,
        height: rawFrame.height,
        bytesPerRow: rawFrame.bytesPerRow,
      );

      final last = tracker.lastTrackedBall;
      final predicted = tracker.predictPosition(timestamp);

      final predictedX = predicted?.x ?? last?.centerX ?? circle.centerX;

      final predictedY = predicted?.y ?? last?.centerY ?? circle.centerY;

      final watch = Stopwatch()..start();

      final result = WhiteBallFrameDetector.detect(
        frame: frame,
        predictedX: predictedX,
        predictedY: predictedY,
        radius: circle.radius,
      );

      watch.stop();

      final candidate = result.candidate;

      if (candidate != null) {
        if (index < 360) {
          stationaryDetected++;
        } else {
          movingDetected++;
        }
      }

      final movementBefore = tracker.movementStarted;

      final tracked = tracker.track(
        frameIndex: index,
        timestamp: timestamp,
        candidates: [?candidate],
        initialPositionX: circle.centerX,
        initialPositionY: circle.centerY,
      );

      if (!movementBefore && tracker.movementStarted) {
        confirmedMovementFrame = index;
      }

      if (index < 360 && tracker.movementStarted) {
        falseMovement = true;
      }

      double? error;

      if (tracked != null) {
        trackedCount++;

        final dx = tracked.centerX - referenceX;
        final dy = tracked.centerY - referenceY;

        error = math.sqrt(dx * dx + dy * dy);

        if (index < 360) {
          maximumStationaryError = math.max(maximumStationaryError, error);
        } else {
          maximumMovingError = math.max(maximumMovingError, error);
        }
      }

      print(
        'WHITE BALL INTEGRATION '
        'frame=$index '
        'ptsUs=${timestamp.inMicroseconds} '
        'predX=${predictedX.toStringAsFixed(3)} '
        'predY=${predictedY.toStringAsFixed(3)} '
        'detected=${candidate != null} '
        'candidateX=${candidate?.centerX.toStringAsFixed(3)} '
        'candidateY=${candidate?.centerY.toStringAsFixed(3)} '
        'tracked=${tracked != null} '
        'x=${tracked?.centerX.toStringAsFixed(3)} '
        'y=${tracked?.centerY.toStringAsFixed(3)} '
        'error=${error?.toStringAsFixed(3)} '
        'points=${result.acceptedPoints} '
        'whiteRatio=${result.interiorWhiteRatio.toStringAsFixed(3)} '
        'pending=${tracker.movementPending} '
        'movement=${tracker.movementStarted} '
        'missed=${tracker.missedFrameCount} '
        'ms=${(watch.elapsedMicroseconds / 1000).toStringAsFixed(3)}',
      );
    }

    print('===== WHITE BALL INTEGRATION SUMMARY =====');
    print('Stationary detected: $stationaryDetected/7');
    print('Moving detected: $movingDetected/10');
    print('Tracked: $trackedCount/17');
    print('False movement: $falseMovement');
    print('Movement start: ${tracker.movementStartFrame}');
    print('Movement confirmed: $confirmedMovementFrame');
    print(
      'Maximum stationary reference error: '
      '${maximumStationaryError.toStringAsFixed(3)}px',
    );
    print(
      'Maximum moving reference error: '
      '${maximumMovingError.toStringAsFixed(3)}px',
    );

    expect(stationaryDetected, 7);
    expect(movingDetected, 10);
    expect(trackedCount, 17);
    expect(falseMovement, isFalse);
    expect(tracker.movementStartFrame, 360);
    expect(confirmedMovementFrame, 361);
  });
}
