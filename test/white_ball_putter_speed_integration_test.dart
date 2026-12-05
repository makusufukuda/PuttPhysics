import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:putt_physics_v1/models/tracked_ball.dart';
import 'package:putt_physics_v1/services/putter_frame_buffer.dart';
import 'package:putt_physics_v1/services/putter_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_saturation_selector.dart';

void main() {
  WhiteBallSaturationSelection runSelection({
    required String name,
    required String folder,
    required TrackedBall seed,
    required double radius,
    required int minY,
    required Map<int, int> pts,
  }) {
    final buffer = PutterFrameBuffer();

    for (
      var index = seed.frameIndex + 1;
      index <= seed.frameIndex + 8;
      index++
    ) {
      final filename = 'frame_${index.toString().padLeft(4, '0')}.png';

      final image = img.decodeImage(
        File('$folder/$filename').readAsBytesSync(),
      )!;

      expect(image.width, 1080);
      expect(image.height, 1920);

      buffer.add(
        image: image,
        frameIndex: index,
        timestamp: Duration(microseconds: pts[index]!),
        minX: 0,
        minY: minY,
        maxX: image.width,
        maxY: image.height,
      );
    }

    WhiteBallBufferAnalysis analyze(double saturation) {
      return WhiteBallBufferAnalyzer.analyze(
        buffer: buffer,
        history: [seed],
        radius: radius,
        maxSaturation: saturation,
      );
    }

    final normal = analyze(0.40);
    final low = analyze(0.25);

    expect(normal.isComplete, isTrue);
    expect(low.isComplete, isTrue);
    expect(normal.samples.length, 8);
    expect(low.samples.length, 8);

    final result = WhiteBallSaturationSelector.analyze(
      normal: normal,
      low: low,
    );

    String fmt(double? value) {
      return value?.toStringAsFixed(3) ?? 'N/A';
    }

    debugPrint('===== $name =====');

    for (final evaluation in [result.normal, result.low]) {
      debugPrint(
        'SAT=${evaluation.saturation.toStringAsFixed(2)} '
        'onset=${evaluation.onset} '
        'static=${fmt(evaluation.staticMax)}px '
        'variation=${fmt(evaluation.speedVariation)}% '
        'direction=${fmt(evaluation.directionMax)}deg '
        'reliable=${evaluation.reliable}',
      );
    }

    debugPrint('Common speed frames: ${result.common.frames}');

    debugPrint(
      'Common variation 0.40: '
      '${fmt(result.common.normalVariation)}%',
    );

    debugPrint(
      'Common variation 0.25: '
      '${fmt(result.common.lowVariation)}%',
    );

    debugPrint('Reason: ${result.reason}');

    debugPrint(
      'SELECTED SATURATION: '
      '${result.selectedSaturation}',
    );

    debugPrint('MOVEMENT ONSET: ${result.movementStartFrame}');

    debugPrint(
      'LAST STATIONARY FRAME: '
      '${result.lastStationaryFrame}',
    );

    debugPrint(
      'PUTTER SPEED FRAMES: '
      '${result.putterPreviousFrame} '
      '-> ${result.putterCurrentFrame}',
    );

    final detections = PutterBufferAnalyzer.analyze(buffer);

    expect(detections.length, 8);

    final session = PutterBufferAnalyzer.trackDetections(detections);

    debugPrint('===== PUTTER TRACKING: $name =====');

    for (final detection in detections) {
      debugPrint(
        'DETECTION frame=${detection.frameIndex} '
        'ptsUs=${detection.timestamp.inMicroseconds} '
        'candidates=${detection.candidates.length}',
      );
    }

    for (final putter in session.putters) {
      debugPrint(
        'TRACK frame=${putter.frameIndex} '
        'ptsUs=${putter.timestamp.inMicroseconds} '
        'x=${putter.centerX.toStringAsFixed(3)} '
        'y=${putter.centerY.toStringAsFixed(3)} '
        'confidence=${putter.confidence.toStringAsFixed(3)}',
      );
    }

    for (final speed in session.allFrameSpeeds()) {
      debugPrint(
        'SPEED ${speed.previousFrame} '
        '-> ${speed.currentFrame} '
        '${speed.speedPixelsPerSecond.toStringAsFixed(3)}px/s',
      );
    }

    expect(result.isConfirmed, isTrue);

    final previousFrame = result.putterPreviousFrame!;
    final currentFrame = result.putterCurrentFrame!;

    final exact = PutterBufferAnalyzer.exactFrameSpeed(
      session: session,
      previousFrame: previousFrame,
      currentFrame: currentFrame,
    );

    final legacy = PutterBufferAnalyzer.lastPreMovementSpeed(
      session: session,
      movementStartFrame: buffer.frames.last.frameIndex - 1,
    );

    debugPrint('TRACKED PUTTER FRAMES: ${session.length}/8');

    debugPrint('REQUESTED SPEED: $previousFrame -> $currentFrame');

    debugPrint(
      'EXACT SPEED: '
      '${exact?.speedPixelsPerSecond.toStringAsFixed(3)}px/s',
    );

    debugPrint(
      'LEGACY SPEED: '
      '${legacy?.previousFrame} -> ${legacy?.currentFrame} '
      '${legacy?.speedPixelsPerSecond.toStringAsFixed(3)}px/s',
    );

    expect(
      exact,
      isNotNull,
      reason: 'Requested putter speed interval unavailable',
    );

    expect(exact!.previousFrame, previousFrame);
    expect(exact.currentFrame, currentFrame);

    final previous = session.putters.singleWhere(
      (p) => p.frameIndex == previousFrame,
    );

    final current = session.putters.singleWhere(
      (p) => p.frameIndex == currentFrame,
    );

    final selectedSamples = result.selected!.analysis.samples;

    final previousBall = selectedSamples.singleWhere(
      (b) => b.frameIndex == previousFrame,
    );

    final currentBall = selectedSamples.singleWhere(
      (b) => b.frameIndex == currentFrame,
    );

    expect(previousBall.isValid, isTrue);
    expect(currentBall.isValid, isTrue);

    expect(previous.timestamp, previousBall.timestamp);
    expect(current.timestamp, currentBall.timestamp);

    expect(previous.timestamp.inMicroseconds, pts[previousFrame]);
    expect(current.timestamp.inMicroseconds, pts[currentFrame]);

    final dtUs = (current.timestamp - previous.timestamp).inMicroseconds;

    final dx = current.centerX - previous.centerX;
    final dy = current.centerY - previous.centerY;

    final distance = math.sqrt(dx * dx + dy * dy);

    final expectedSpeed = distance * 1000000 / dtUs;

    expect(dtUs, greaterThan(0));
    expect(exact.speedPixelsPerSecond.isFinite, isTrue);
    expect(exact.speedPixelsPerSecond, greaterThan(0));

    expect(exact.speedPixelsPerSecond, closeTo(expectedSpeed, 0.000001));

    debugPrint('===== FINAL PUTTER SPEED: $name =====');
    debugPrint('PREVIOUS FRAME: $previousFrame');
    debugPrint('CURRENT FRAME: $currentFrame');
    debugPrint('DELTA TIME: ${dtUs}us');
    debugPrint('DX: ${dx.toStringAsFixed(3)}px');
    debugPrint('DY: ${dy.toStringAsFixed(3)}px');
    debugPrint('DISTANCE: ${distance.toStringAsFixed(3)}px');
    debugPrint('SPEED: ${expectedSpeed.toStringAsFixed(3)}px/s');
    debugPrint('BALL / PUTTER PTS MATCH: OK');

    return result;
  }

  test('shaft02 selects normal saturation 0.40', () {
    const radius = 43.396;

    final result = runSelection(
      name: 'shaft02',
      folder: 'test/fixtures/white_ball',
      radius: radius,
      minY: 1198,
      seed: const TrackedBall(
        frameIndex: 353,
        timestamp: Duration(microseconds: 2942917),
        centerX: 509.114,
        centerY: 1398.964,
        radius: radius,
        confidence: 1.0,
      ),
      pts: const {
        353: 2942917,
        354: 2951250,
        355: 2959583,
        356: 2967917,
        357: 2976250,
        358: 2984583,
        359: 2992917,
        360: 3001250,
        361: 3009583,
      },
    );

    expect(result.normal.reliable, isTrue);
    expect(result.low.reliable, isTrue);

    expect(result.normal.onset, 360);
    expect(result.low.onset, 360);

    expect(result.normal.staticMax!, closeTo(0.000, 0.01));

    expect(result.low.staticMax!, closeTo(0.800, 0.01));

    expect(result.normal.directionMax!, closeTo(0.354, 0.01));

    expect(result.low.directionMax!, closeTo(3.257, 0.01));

    expect(result.normal.speedVariation, isNull);
    expect(result.low.speedVariation, isNull);

    expect(result.common.frames, [361]);
    expect(result.common.normalVariation, isNull);
    expect(result.common.lowVariation, isNull);

    expect(result.isConfirmed, isTrue);
    expect(result.selectedSaturation, 0.40);
    expect(result.movementStartFrame, 360);
    expect(result.lastStationaryFrame, 359);
    expect(result.putterPreviousFrame, 358);
    expect(result.putterCurrentFrame, 359);

    expect(result.reason, 'Prefer normal saturation 0.40');
  });

  test('IMG_2948 selects lower saturation 0.25', () {
    const radius = 38.999;

    final result = runSelection(
      name: 'IMG_2948',
      folder: 'test/fixtures/white_ball_img2948',
      radius: radius,
      minY: 1122,
      seed: const TrackedBall(
        frameIndex: 720,
        timestamp: Duration(microseconds: 3069167),
        centerX: 518.143,
        centerY: 1316.061,
        radius: radius,
        confidence: 1.0,
      ),
      pts: const {
        720: 3069167,
        721: 3073333,
        722: 3077500,
        723: 3081667,
        724: 3085833,
        725: 3090000,
        726: 3094167,
        727: 3098333,
        728: 3102500,
      },
    );

    expect(result.normal.reliable, isTrue);
    expect(result.low.reliable, isTrue);

    expect(result.normal.onset, 725);
    expect(result.low.onset, 726);

    expect(result.normal.staticMax!, closeTo(0.632, 0.01));

    expect(result.low.staticMax!, closeTo(0.632, 0.01));

    expect(result.normal.directionMax!, closeTo(6.177, 0.01));

    expect(result.low.directionMax!, closeTo(6.108, 0.01));

    expect(result.normal.speedVariation!, closeTo(159.202, 0.01));

    expect(result.low.speedVariation!, closeTo(21.988, 0.01));

    expect(result.common.frames, [727, 728]);

    expect(result.common.normalVariation!, closeTo(62.407, 0.01));

    expect(result.common.lowVariation!, closeTo(21.988, 0.01));

    expect(result.isConfirmed, isTrue);
    expect(result.selectedSaturation, 0.25);
    expect(result.movementStartFrame, 726);
    expect(result.lastStationaryFrame, 725);
    expect(result.putterPreviousFrame, 724);
    expect(result.putterCurrentFrame, 725);

    expect(result.reason, '0.25 clearly improves speed stability');
  });
}
