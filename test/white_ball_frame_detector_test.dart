import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../lib/services/frame_extractor.dart';
import '../lib/services/white_ball_detector.dart';
import '../lib/services/white_ball_frame_detector.dart';

ExtractedVideoFrame toBgraFrame(img.Image image, int index) {
  final bytesPerRow = image.width * 4 + 16;
  final bytes = Uint8List(bytesPerRow * image.height);

  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final pixel = image.getPixel(x, y);
      final offset = y * bytesPerRow + x * 4;

      bytes[offset] = pixel.b.toInt();
      bytes[offset + 1] = pixel.g.toInt();
      bytes[offset + 2] = pixel.r.toInt();
      bytes[offset + 3] = 255;
    }
  }

  return ExtractedVideoFrame(
    position: Duration(microseconds: (index * 1000000 / 120).round()),
    imageBytes: bytes,
    frameIndex: index,
    pixelFormat: 'BGRA8888',
    width: image.width,
    height: image.height,
    bytesPerRow: bytesPerRow,
  );
}

void main() {
  test('BGRA ROI preserves white ball detection', () {
    const directory = 'test/fixtures/white_ball';
    const radius = 43.705;

    var previousX = 509.738;
    var previousY = 1399.289;
    var vx = 0.0;
    var vy = 0.0;

    var matched = 0;
    var totalRoiUs = 0;

    for (var index = 360; index <= 369; index++) {
      final filename = 'frame_${index.toString().padLeft(4, '0')}.png';

      final image = img.decodeImage(
        File('$directory/$filename').readAsBytesSync(),
      )!;

      final frame = toBgraFrame(image, index);

      final predictedX = previousX + vx;
      final predictedY = previousY + vy;

      final original = WhiteBallDetector.detect(
        image: image,
        predictedX: predictedX,
        predictedY: predictedY,
        radius: radius,
      );

      final watch = Stopwatch()..start();

      final roi = WhiteBallFrameDetector.detect(
        frame: frame,
        predictedX: predictedX,
        predictedY: predictedY,
        radius: radius,
      );

      watch.stop();
      totalRoiUs += watch.elapsedMicroseconds;

      expect(original.candidate, isNotNull);
      expect(roi.candidate, isNotNull);
      expect(original.failure, isNull);
      expect(roi.failure, isNull);

      final a = original.candidate!;
      final b = roi.candidate!;

      expect(b.centerX, closeTo(a.centerX, 0.000001));
      expect(b.centerY, closeTo(a.centerY, 0.000001));
      expect(b.radius, a.radius);
      expect(b.confidence, a.confidence);
      expect(roi.acceptedPoints, original.acceptedPoints);
      expect(roi.interiorWhiteRatio, original.interiorWhiteRatio);
      expect(original.medianError, isNotNull);
      expect(roi.medianError, isNotNull);
      expect(roi.medianError!, closeTo(original.medianError!, 0.000001));

      matched++;

      print(
        'WHITE BALL ROI COMPARE '
        'frame=$index '
        'x=${b.centerX.toStringAsFixed(3)} '
        'y=${b.centerY.toStringAsFixed(3)} '
        'dx=${(b.centerX - a.centerX).toStringAsFixed(6)} '
        'dy=${(b.centerY - a.centerY).toStringAsFixed(6)} '
        'points=${roi.acceptedPoints} '
        'whiteRatio=${roi.interiorWhiteRatio.toStringAsFixed(3)} '
        'roiMs=${(watch.elapsedMicroseconds / 1000).toStringAsFixed(3)}',
      );

      vx = b.centerX - previousX;
      vy = b.centerY - previousY;

      previousX = b.centerX;
      previousY = b.centerY;
    }

    print(
      'WHITE BALL ROI SUMMARY '
      'matched=$matched/10 '
      'averageMs=${(totalRoiUs / 1000 / 10).toStringAsFixed(3)}',
    );

    expect(matched, 10);
  });

  test('BGRA ROI preserves detection near image edges', () {
    final image = img.Image(width: 240, height: 240);

    for (final center in [(45, 45), (195, 45), (45, 195), (195, 195)]) {
      img.fill(image, color: img.ColorRgb8(30, 80, 30));

      img.fillCircle(
        image,
        x: center.$1,
        y: center.$2,
        radius: 40,
        color: img.ColorRgb8(255, 255, 255),
      );

      final frame = toBgraFrame(image, 0);

      final original = WhiteBallDetector.detect(
        image: image,
        predictedX: center.$1.toDouble(),
        predictedY: center.$2.toDouble(),
        radius: 40.0,
      );

      final roi = WhiteBallFrameDetector.detect(
        frame: frame,
        predictedX: center.$1.toDouble(),
        predictedY: center.$2.toDouble(),
        radius: 40.0,
      );

      expect(original.candidate, isNotNull);
      expect(roi.candidate, isNotNull);
      expect(original.failure, isNull);
      expect(roi.failure, isNull);
      expect(
        roi.candidate!.centerX,
        closeTo(original.candidate!.centerX, 0.000001),
      );
      expect(
        roi.candidate!.centerY,
        closeTo(original.candidate!.centerY, 0.000001),
      );
      expect(roi.acceptedPoints, original.acceptedPoints);
      expect(roi.interiorWhiteRatio, original.interiorWhiteRatio);
      expect(original.medianError, isNotNull);
      expect(roi.medianError, isNotNull);
      expect(roi.medianError!, closeTo(original.medianError!, 0.000001));

      print('WHITE BALL ROI EDGE PASS center=$center');
    }
  });

  test('BGRA ROI outside image returns no candidate', () {
    final image = img.Image(width: 240, height: 240);
    final frame = toBgraFrame(image, 0);

    final result = WhiteBallFrameDetector.detect(
      frame: frame,
      predictedX: -500.0,
      predictedY: -500.0,
      radius: 40.0,
    );

    expect(result.candidate, isNull);
    expect(result.medianError, isNull);
    expect(result.failure, WhiteBallDetectionFailure.roiDecodeFailed);
  });

  test('BGRA ROI preserves white ball failure reasons', () {
    for (final white in [false, true]) {
      final image = img.Image(width: 240, height: 240);

      if (white) {
        img.fill(image, color: img.ColorRgb8(255, 255, 255));
      }

      final frame = toBgraFrame(image, 0);

      final original = WhiteBallDetector.detect(
        image: image,
        predictedX: 120.0,
        predictedY: 120.0,
        radius: 40.0,
      );

      final roi = WhiteBallFrameDetector.detect(
        frame: frame,
        predictedX: 120.0,
        predictedY: 120.0,
        radius: 40.0,
      );

      final expected = white
          ? WhiteBallDetectionFailure.insufficientAcceptedPoints
          : WhiteBallDetectionFailure.insufficientWhiteRatio;

      expect(original.candidate, isNull);
      expect(roi.candidate, isNull);
      expect(original.failure, expected);
      expect(roi.failure, expected);
      expect(roi.acceptedPoints, original.acceptedPoints);
      expect(roi.interiorWhiteRatio, original.interiorWhiteRatio);
    }
  });
}
