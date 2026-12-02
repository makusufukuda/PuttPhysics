import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../lib/services/white_ball_detector.dart';

void main() {
  test('White ball detector matches Python V4', () {
    const directory = 'test/fixtures/white_ball';
    const radius = 43.705;

    final rows = File(
      '$directory/python_v4_results.csv',
    ).readAsLinesSync().skip(1).map((line) => line.split(',')).toList();

    var previousX = 509.738;
    var previousY = 1399.289;

    var vx = 0.0;
    var vy = 0.0;

    var passed = 0;
    var matched = 0;
    var totalMs = 0.0;
    var maximumError = 0.0;

    for (final row in rows) {
      final frame = int.parse(row[0]);

      if (frame < 360 || frame > 369) {
        continue;
      }

      final pythonX = double.parse(row[2]);
      final pythonY = double.parse(row[3]);
      final pythonPoints = int.parse(row[6]);
      final pythonWhiteRatio = double.parse(row[11]);

      final filename = 'frame_${frame.toString().padLeft(4, '0')}.png';

      final image = img.decodeImage(
        File('$directory/$filename').readAsBytesSync(),
      );

      expect(image, isNotNull);

      final predictedX = previousX + vx;
      final predictedY = previousY + vy;

      final result = WhiteBallDetector.detect(
        image: image!,
        predictedX: predictedX,
        predictedY: predictedY,
        radius: radius,
      );

      final processingMs =
          (result.maskMicroseconds + result.fitMicroseconds) / 1000.0;

      totalMs += processingMs;

      final candidate = result.candidate;

      if (candidate == null) {
        print(
          'WHITE BALL REJECT '
          'frame=$frame '
          'points=${result.acceptedPoints} '
          'whiteRatio=${result.interiorWhiteRatio} '
          'ms=${processingMs.toStringAsFixed(3)}',
        );

        break;
      }

      passed++;

      final dx = candidate.centerX - pythonX;
      final dy = candidate.centerY - pythonY;

      final error = math.sqrt(dx * dx + dy * dy);

      maximumError = math.max(maximumError, error);

      if (error <= 1.0) {
        matched++;
      }

      print(
        'WHITE BALL COMPARE '
        'frame=$frame '
        'dartX=${candidate.centerX.toStringAsFixed(3)} '
        'dartY=${candidate.centerY.toStringAsFixed(3)} '
        'pythonX=${pythonX.toStringAsFixed(3)} '
        'pythonY=${pythonY.toStringAsFixed(3)} '
        'error=${error.toStringAsFixed(3)}px '
        'points=${result.acceptedPoints}/$pythonPoints '
        'whiteRatio='
        '${result.interiorWhiteRatio.toStringAsFixed(3)}/'
        '${pythonWhiteRatio.toStringAsFixed(3)} '
        'maskMs='
        '${(result.maskMicroseconds / 1000).toStringAsFixed(3)} '
        'fitMs='
        '${(result.fitMicroseconds / 1000).toStringAsFixed(3)} '
        'totalMs=${processingMs.toStringAsFixed(3)}',
      );

      vx = candidate.centerX - previousX;
      vy = candidate.centerY - previousY;

      previousX = candidate.centerX;
      previousY = candidate.centerY;
    }

    print(
      'WHITE BALL SUMMARY '
      'detected=$passed/10 '
      'matched=$matched/10 '
      'maximumError=${maximumError.toStringAsFixed(3)}px '
      'averageMs='
      '${passed == 10 ? (totalMs / 10).toStringAsFixed(3) : "N/A"}',
    );

    expect(passed, 10);
    expect(matched, 10);
    expect(maximumError, lessThanOrEqualTo(1.0));
  });
}
