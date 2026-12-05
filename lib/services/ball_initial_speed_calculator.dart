import 'dart:math' as math;

import '../models/marker_calibration_result.dart';
import 'perspective_calibration.dart';

class BallInitialSpeedSample {
  const BallInitialSpeedSample({
    required this.frameIndex,
    required this.timestamp,
    required this.centerX,
    required this.centerY,
  });

  final int frameIndex;
  final Duration timestamp;
  final double centerX;
  final double centerY;
}

class BallInitialSpeedResult {
  const BallInitialSpeedResult({
    required this.startFrame,
    required this.endFrame,
    required this.distanceMillimeters,
    required this.deltaTimeSeconds,
    required this.speedMetersPerSecond,
    required this.intervalSpeeds,
  });

  final int startFrame;
  final int endFrame;
  final double distanceMillimeters;
  final double deltaTimeSeconds;
  final double speedMetersPerSecond;
  final List<double> intervalSpeeds;

  double? smashFactor(double putterSpeedMps) {
    if (!putterSpeedMps.isFinite || putterSpeedMps <= 0) {
      return null;
    }

    final result = speedMetersPerSecond / putterSpeedMps;

    return result.isFinite && result > 0 ? result : null;
  }
}

class BallInitialSpeedCalculator {
  const BallInitialSpeedCalculator._();

  static BallInitialSpeedResult? calculate({
    required MarkerCalibrationResult calibration,
    required List<BallInitialSpeedSample> samples,
    required int movementStartFrame,
  }) {
    if (movementStartFrame < 0) {
      return null;
    }

    final selected = <BallInitialSpeedSample>[];

    for (var i = 0; i < 3; i++) {
      final matches = samples
          .where((sample) => sample.frameIndex == movementStartFrame + i)
          .toList();

      if (matches.length != 1) {
        return null;
      }

      final sample = matches.single;

      if (!sample.centerX.isFinite ||
          !sample.centerY.isFinite ||
          sample.timestamp.isNegative) {
        return null;
      }

      selected.add(sample);
    }

    var totalDistance = 0.0;
    var totalTime = 0.0;

    final intervalSpeeds = <double>[];

    for (var i = 1; i < selected.length; i++) {
      final previous = selected[i - 1];
      final current = selected[i];

      final dt =
          (current.timestamp - previous.timestamp).inMicroseconds /
          Duration.microsecondsPerSecond;

      if (!dt.isFinite || dt <= 0 || dt > 1.0) {
        return null;
      }

      final previousWorld = PerspectiveCalibration.imageToMillimeters(
        calibration: calibration,
        x: previous.centerX,
        y: previous.centerY,
      );

      final currentWorld = PerspectiveCalibration.imageToMillimeters(
        calibration: calibration,
        x: current.centerX,
        y: current.centerY,
      );

      if (previousWorld == null || currentWorld == null) {
        return null;
      }

      final dx = currentWorld.xMillimeters - previousWorld.xMillimeters;

      final dy = currentWorld.yMillimeters - previousWorld.yMillimeters;

      final distance = math.sqrt(dx * dx + dy * dy);

      final speed = distance / dt / 1000.0;

      if (!distance.isFinite ||
          !speed.isFinite ||
          distance <= 0 ||
          speed <= 0) {
        return null;
      }

      totalDistance += distance;
      totalTime += dt;

      intervalSpeeds.add(speed);
    }

    final speedMps = totalDistance / totalTime / 1000.0;

    if (!totalDistance.isFinite ||
        !totalTime.isFinite ||
        !speedMps.isFinite ||
        speedMps <= 0) {
      return null;
    }

    return BallInitialSpeedResult(
      startFrame: movementStartFrame,
      endFrame: movementStartFrame + 2,
      distanceMillimeters: totalDistance,
      deltaTimeSeconds: totalTime,
      speedMetersPerSecond: speedMps,
      intervalSpeeds: List.unmodifiable(intervalSpeeds),
    );
  }
}
