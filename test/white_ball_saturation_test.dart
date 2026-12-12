import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:putt_physics_v1/services/white_ball_detector.dart';

void main() {
  late img.Image image;

  setUpAll(() {
    image = img.decodeImage(
      File('test/fixtures/white_ball/frame_0360.png').readAsBytesSync(),
    )!;
  });

  WhiteBallDetectionResult detect({double? saturation}) {
    if (saturation == null) {
      return WhiteBallDetector.detect(
        image: image,
        predictedX: 509.738,
        predictedY: 1399.289,
        radius: 43.705,
      );
    }

    return WhiteBallDetector.detect(
      image: image,
      predictedX: 509.738,
      predictedY: 1399.289,
      radius: 43.705,
      maxSaturation: saturation,
    );
  }

  void expectSame(WhiteBallDetectionResult a, WhiteBallDetectionResult b) {
    expect(a.candidate, isNotNull);
    expect(b.candidate, isNotNull);
    expect(a.candidate!.centerX, b.candidate!.centerX);
    expect(a.candidate!.centerY, b.candidate!.centerY);
    expect(a.acceptedPoints, b.acceptedPoints);
    expect(a.interiorWhiteRatio, b.interiorWhiteRatio);
    expect(a.medianError, b.medianError);
  }

  test('Default saturation detects white ball', () {
    expect(WhiteBallDetector.maximumSaturation, 0.40);

    final result = detect();

    expect(result.candidate, isNotNull);
    expect(result.failure, isNull);
  });

  test('Explicit 0.40 matches default saturation', () {
    expectSame(detect(), detect(saturation: 0.40));
  });

  test('Explicit 0.25 changes detection result', () {
    final normal = detect(saturation: 0.40);
    final strict = detect(saturation: 0.25);

    expect(normal.candidate, isNotNull);
    expect(strict.candidate, isNotNull);

    debugPrint(
      'SATURATION 0.40 '
      'x=${normal.candidate!.centerX} '
      'y=${normal.candidate!.centerY} '
      'points=${normal.acceptedPoints} '
      'whiteRatio=${normal.interiorWhiteRatio}',
    );

    debugPrint(
      'SATURATION 0.25 '
      'x=${strict.candidate!.centerX} '
      'y=${strict.candidate!.centerY} '
      'points=${strict.acceptedPoints} '
      'whiteRatio=${strict.interiorWhiteRatio}',
    );

    expect(
      normal.candidate!.centerX != strict.candidate!.centerX ||
          normal.candidate!.centerY != strict.candidate!.centerY ||
          normal.acceptedPoints != strict.acceptedPoints ||
          normal.interiorWhiteRatio != strict.interiorWhiteRatio,
      isTrue,
    );
  });

  test('Saturation changes do not affect subsequent calls', () {
    final before = detect();

    final strictFirst = detect(saturation: 0.25);
    final after = detect();
    final strictSecond = detect(saturation: 0.25);

    expectSame(before, after);
    expectSame(strictFirst, strictSecond);
  });

  for (final saturation in [0.40, 0.25]) {
    test('Returns median error at saturation $saturation', () {
      final result = detect(saturation: saturation);

      expect(result.candidate, isNotNull);
      expect(result.medianError, isNotNull);
      expect(result.medianError!.isFinite, isTrue);
      expect(
        result.medianError!,
        inInclusiveRange(0.0, WhiteBallDetector.radialTolerance),
      );

      debugPrint(
        'MEDIAN ERROR '
        'saturation=$saturation '
        'error=${result.medianError!.toStringAsFixed(6)}px '
        'points=${result.acceptedPoints}',
      );
    });
  }

  test('Returns null median error when no fit is available', () {
    final blackImage = img.Image(width: 200, height: 200);

    final result = WhiteBallDetector.detect(
      image: blackImage,
      predictedX: 100.0,
      predictedY: 100.0,
      radius: 43.705,
    );

    expect(result.candidate, isNull);
    expect(result.acceptedPoints, 0);
    expect(result.medianError, isNull);
    expect(result.failure, WhiteBallDetectionFailure.insufficientWhiteRatio);
  });

  test('Reports insufficient accepted points', () {
    final whiteImage = img.Image(width: 200, height: 200);

    img.fill(whiteImage, color: img.ColorRgb8(255, 255, 255));

    final result = WhiteBallDetector.detect(
      image: whiteImage,
      predictedX: 100.0,
      predictedY: 100.0,
      radius: 40.0,
    );

    expect(result.candidate, isNull);
    expect(result.interiorWhiteRatio, 1.0);
    expect(result.acceptedPoints, 0);
    expect(result.medianError, isNull);
    expect(
      result.failure,
      WhiteBallDetectionFailure.insufficientAcceptedPoints,
    );
  });

  final invalidValues = <String, double>{
    'negative': -0.01,
    'greater than one': 1.01,
    'NaN': double.nan,
    'infinity': double.infinity,
  };

  for (final entry in invalidValues.entries) {
    test('Rejects invalid saturation: ${entry.key}', () {
      expect(() => detect(saturation: entry.value), throwsArgumentError);
    });
  }
}
