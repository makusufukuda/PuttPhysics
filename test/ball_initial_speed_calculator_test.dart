import 'package:flutter_test/flutter_test.dart';

import 'package:putt_physics_v1/models/calibration_scale.dart';
import 'package:putt_physics_v1/models/marker_calibration_result.dart';
import 'package:putt_physics_v1/services/ball_initial_speed_calculator.dart';

const calibration = MarkerCalibrationResult(
  topScale: CalibrationScale(
    referenceDistanceMillimeters: 225,
    referenceDistancePixels: 225,
  ),
  bottomScale: CalibrationScale(
    referenceDistanceMillimeters: 225,
    referenceDistancePixels: 225,
  ),
  topDistancePixels: 225,
  bottomDistancePixels: 225,
  leftDistancePixels: 760,
  rightDistancePixels: 760,
  topLeftX: 0,
  topLeftY: 0,
  topRightX: 225,
  topRightY: 0,
  bottomLeftX: 0,
  bottomLeftY: 760,
  bottomRightX: 225,
  bottomRightY: 760,
  topReferenceY: 0,
  bottomReferenceY: 760,
);

BallInitialSpeedSample sample(
  int frame,
  int ptsUs,
  double x, {
  double y = 100,
}) {
  return BallInitialSpeedSample(
    frameIndex: frame,
    timestamp: Duration(microseconds: ptsUs),
    centerX: x,
    centerY: y,
  );
}

BallInitialSpeedResult? calculate(
  List<BallInitialSpeedSample> samples, {
  int onset = 10,
}) {
  return BallInitialSpeedCalculator.calculate(
    calibration: calibration,
    samples: samples,
    movementStartFrame: onset,
  );
}

void main() {
  final normal = [
    sample(10, 100000, 50),
    sample(11, 105000, 65),
    sample(12, 110000, 80),
  ];

  group('BallInitialSpeedCalculator', () {
    test('calculates initial speed from two intervals', () {
      final result = calculate(normal)!;

      expect(result.startFrame, 10);
      expect(result.endFrame, 12);
      expect(result.distanceMillimeters, closeTo(30, 0.0001));
      expect(result.deltaTimeSeconds, closeTo(0.01, 0.000001));
      expect(result.speedMetersPerSecond, closeTo(3, 0.0001));
      expect(result.intervalSpeeds.length, 2);
      expect(result.intervalSpeeds[0], closeTo(3, 0.0001));
      expect(result.intervalSpeeds[1], closeTo(3, 0.0001));
    });

    test('uses actual unequal frame timestamps', () {
      final result = calculate([
        sample(10, 100000, 50),
        sample(11, 104000, 58),
        sample(12, 112000, 90),
      ])!;

      expect(result.intervalSpeeds[0], closeTo(2, 0.0001));
      expect(result.intervalSpeeds[1], closeTo(4, 0.0001));
      expect(result.speedMetersPerSecond, closeTo(10 / 3, 0.0001));
    });

    test('excludes impact and later intervals', () {
      final result = calculate([
        sample(9, 95000, 45),
        ...normal,
        sample(13, 115000, 200),
      ])!;

      expect(result.speedMetersPerSecond, closeTo(3, 0.0001));
    });

    test('rejects missing frame', () {
      expect(calculate([normal[0], normal[2]]), isNull);
    });

    test('rejects duplicate frame', () {
      expect(calculate([...normal, normal[1]]), isNull);
    });

    test('rejects duplicate timestamp', () {
      expect(calculate([normal[0], sample(11, 100000, 65), normal[2]]), isNull);
    });

    test('rejects reversed timestamp', () {
      expect(calculate([normal[0], sample(11, 99000, 65), normal[2]]), isNull);
    });

    test('rejects excessive time interval', () {
      expect(
        calculate([
          normal[0],
          sample(11, 1200000, 65),
          sample(12, 1205000, 80),
        ]),
        isNull,
      );
    });

    test('rejects non-finite coordinates', () {
      for (final value in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          calculate([normal[0], sample(11, 105000, value), normal[2]]),
          isNull,
        );
      }
    });

    test('rejects stationary interval', () {
      expect(calculate([normal[0], sample(11, 105000, 50), normal[2]]), isNull);
    });

    test('rejects empty samples', () {
      expect(calculate([]), isNull);
    });

    test('rejects negative movement onset', () {
      expect(calculate(normal, onset: -1), isNull);
    });

    test('rejects negative timestamp', () {
      expect(calculate([sample(10, -1000, 50), normal[1], normal[2]]), isNull);
    });

    test('calculates smash factor', () {
      final result = calculate(normal)!;
      expect(result.smashFactor(2.0), closeTo(1.5, 0.0001));
    });

    test('rejects invalid putter speed', () {
      final result = calculate(normal)!;

      for (final speed in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(result.smashFactor(speed), isNull);
      }
    });
  });
}
