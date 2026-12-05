import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:putt_physics_v1/models/tracked_ball.dart';
import 'package:putt_physics_v1/services/putter_frame_buffer.dart';
import 'package:putt_physics_v1/services/white_ball_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_detector.dart';

void main() {
  const radius = 38.999;

  const pts = <int, int>{
    720: 3069167,
    721: 3073333,
    722: 3077500,
    723: 3081667,
    724: 3085833,
    725: 3090000,
    726: 3094167,
    727: 3098333,
    728: 3102500,
  };

  const seed = TrackedBall(
    frameIndex: 720,
    timestamp: Duration(microseconds: 3069167),
    centerX: 518.143,
    centerY: 1316.061,
    radius: radius,
    confidence: 1.0,
  );

  late PutterFrameBuffer buffer;

  setUpAll(() {
    buffer = PutterFrameBuffer();

    for (var index = 721; index <= 728; index++) {
      final filename = 'frame_${index.toString().padLeft(4, '0')}.png';

      final image = img.decodeImage(
        File('test/fixtures/white_ball_img2948/$filename').readAsBytesSync(),
      )!;

      expect(image.width, 1080);
      expect(image.height, 1920);

      buffer.add(
        image: image,
        frameIndex: index,
        timestamp: Duration(microseconds: pts[index]!),
        minX: 0,
        minY: 1122,
        maxX: image.width,
        maxY: image.height,
      );
    }
  });

  WhiteBallBufferAnalysis analyze(double saturation) {
    return WhiteBallBufferAnalyzer.analyze(
      buffer: buffer,
      history: const [seed],
      radius: radius,
      maxSaturation: saturation,
    );
  }

  for (final saturation in [0.40, 0.25]) {
    test('IMG_2948 eight-frame analysis at $saturation', () {
      final result = analyze(saturation);

      expect(result.failureReason, isNull);
      expect(result.samples.length, 8);
      expect(result.isComplete, isTrue);
      expect(result.saturation, saturation);

      for (final sample in result.samples) {
        debugPrint(
          'WHITE BALL BUFFER '
          'sat=$saturation '
          'frame=${sample.frameIndex} '
          'ptsUs=${sample.timestamp.inMicroseconds} '
          'predX=${sample.predictedX.toStringAsFixed(3)} '
          'predY=${sample.predictedY.toStringAsFixed(3)} '
          'x=${sample.centerX?.toStringAsFixed(3)} '
          'y=${sample.centerY?.toStringAsFixed(3)} '
          'distance=${sample.distancePixels?.toStringAsFixed(3)} '
          'speed=${sample.speedPixelsPerSecond?.toStringAsFixed(3)} '
          'points=${sample.acceptedPoints} '
          'whiteRatio=${sample.interiorWhiteRatio.toStringAsFixed(3)} '
          'medianError=${sample.medianError?.toStringAsFixed(3)} '
          'valid=${sample.isValid} '
          'failure=${sample.failureReason}',
        );

        expect(sample.isValid, isTrue);
        expect(sample.timestamp.inMicroseconds, pts[sample.frameIndex]);
        expect(sample.medianError, isNotNull);
        expect(
          sample.medianError!,
          inInclusiveRange(0.0, WhiteBallDetector.radialTolerance),
        );
      }

      expect(result.samples.first.frameIndex, 721);
      expect(result.samples.last.frameIndex, 728);
      expect(result.samples.first.predictedX, seed.centerX);
      expect(result.samples.first.predictedY, seed.centerY);

      debugPrint(
        'WHITE BALL BUFFER SUMMARY '
        'sat=$saturation '
        'valid=${result.samples.where((s) => s.isValid).length}/8',
      );
    });
  }
}
