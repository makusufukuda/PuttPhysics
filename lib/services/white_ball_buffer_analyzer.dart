import 'dart:math' as math;

import '../models/tracked_ball.dart';
import 'putter_frame_buffer.dart';
import 'white_ball_detector.dart';

class WhiteBallBufferedSample {
  const WhiteBallBufferedSample({
    required this.frameIndex,
    required this.timestamp,
    required this.predictedX,
    required this.predictedY,
    this.centerX,
    this.centerY,
    this.dx,
    this.dy,
    this.distancePixels,
    this.speedPixelsPerSecond,
    this.acceptedPoints = 0,
    this.interiorWhiteRatio = 0.0,
    this.medianError,
    this.failureReason,
    this.detectionFailure,
  });

  final int frameIndex;
  final Duration timestamp;

  final double predictedX;
  final double predictedY;

  final double? centerX;
  final double? centerY;

  final double? dx;
  final double? dy;
  final double? distancePixels;
  final double? speedPixelsPerSecond;

  final int acceptedPoints;
  final double interiorWhiteRatio;
  final double? medianError;

  final String? failureReason;
  final WhiteBallDetectionFailure? detectionFailure;

  bool get isValid => centerX != null && centerY != null;
}

class WhiteBallBufferAnalysis {
  const WhiteBallBufferAnalysis({
    required this.saturation,
    required this.samples,
    this.failureReason,
  });

  final double saturation;
  final List<WhiteBallBufferedSample> samples;
  final String? failureReason;

  bool get isComplete =>
      failureReason == null &&
      samples.isNotEmpty &&
      samples.every((sample) => sample.isValid);
}

class WhiteBallBufferAnalyzer {
  const WhiteBallBufferAnalyzer._();

  static int _round(double value) {
    final lower = value.floor();

    if (value - lower == 0.5) {
      return lower.isEven ? lower : lower + 1;
    }

    return value.round();
  }

  static WhiteBallBufferAnalysis analyze({
    required PutterFrameBuffer buffer,
    required List<TrackedBall> history,
    required double radius,
    required double maxSaturation,
  }) {
    if (!radius.isFinite ||
        radius <= 0 ||
        !maxSaturation.isFinite ||
        maxSaturation < 0 ||
        maxSaturation > 1) {
      throw ArgumentError('Invalid white ball buffer parameters.');
    }

    final frames = buffer.frames;

    WhiteBallBufferAnalysis failure(String reason) {
      return WhiteBallBufferAnalysis(
        saturation: maxSaturation,
        samples: const [],
        failureReason: reason,
      );
    }

    if (frames.isEmpty) {
      return failure('Empty buffer');
    }

    final seedIndex = frames.first.frameIndex - 1;

    TrackedBall? seed;

    for (final ball in history.reversed) {
      if (ball.frameIndex == seedIndex) {
        seed = ball;
        break;
      }
    }

    if (seed == null) {
      return failure('Missing preceding ball position');
    }

    if (!seed.centerX.isFinite || !seed.centerY.isFinite) {
      return failure('Invalid seed coordinates');
    }

    var previousIndex = seed.frameIndex;
    var previousTimestamp = seed.timestamp;

    for (final frame in frames) {
      if (frame.frameIndex != previousIndex + 1) {
        return failure('Non-consecutive frame indices');
      }

      final dt = (frame.timestamp - previousTimestamp).inMicroseconds;

      if (dt <= 0 || dt > Duration.microsecondsPerSecond) {
        return failure('Invalid frame timestamps');
      }

      previousIndex = frame.frameIndex;
      previousTimestamp = frame.timestamp;
    }

    final samples = <WhiteBallBufferedSample>[];

    var lastX = seed.centerX;
    var lastY = seed.centerY;
    var lastIndex = seed.frameIndex;
    var lastTimestamp = seed.timestamp;

    double? velocityX;
    double? velocityY;

    for (final frame in frames) {
      final dt =
          (frame.timestamp - lastTimestamp).inMicroseconds /
          Duration.microsecondsPerSecond;

      final predictedX = lastX + (velocityX ?? 0.0) * dt;
      final predictedY = lastY + (velocityY ?? 0.0) * dt;

      final localX = predictedX - frame.originX;
      final localY = predictedY - frame.originY;

      const roiSize = WhiteBallDetector.roiSize;
      const halfSize = roiSize ~/ 2;

      final roiX = _round(localX) - halfSize;
      final roiY = _round(localY) - halfSize;

      if (roiX < 0 ||
          roiY < 0 ||
          roiX + roiSize > frame.image.width ||
          roiY + roiSize > frame.image.height) {
        samples.add(
          WhiteBallBufferedSample(
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            predictedX: predictedX,
            predictedY: predictedY,
            failureReason: 'ROI outside buffered image',
          ),
        );

        velocityX = null;
        velocityY = null;
        continue;
      }

      final result = WhiteBallDetector.detect(
        image: frame.image,
        predictedX: localX,
        predictedY: localY,
        radius: radius,
        maxSaturation: maxSaturation,
      );

      final candidate = result.candidate;

      if (candidate == null) {
        samples.add(
          WhiteBallBufferedSample(
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            predictedX: predictedX,
            predictedY: predictedY,
            acceptedPoints: result.acceptedPoints,
            interiorWhiteRatio: result.interiorWhiteRatio,
            medianError: result.medianError,
            failureReason: 'White ball detection failed',
            detectionFailure: result.failure,
          ),
        );

        velocityX = null;
        velocityY = null;
        continue;
      }

      final centerX = candidate.centerX + frame.originX;
      final centerY = candidate.centerY + frame.originY;

      final consecutive = frame.frameIndex == lastIndex + 1;

      final dx = consecutive ? centerX - lastX : null;
      final dy = consecutive ? centerY - lastY : null;

      final distance = dx != null && dy != null
          ? math.sqrt(dx * dx + dy * dy)
          : null;

      final speed = distance != null && dt > 0 ? distance / dt : null;

      samples.add(
        WhiteBallBufferedSample(
          frameIndex: frame.frameIndex,
          timestamp: frame.timestamp,
          predictedX: predictedX,
          predictedY: predictedY,
          centerX: centerX,
          centerY: centerY,
          dx: dx,
          dy: dy,
          distancePixels: distance,
          speedPixelsPerSecond: speed,
          acceptedPoints: result.acceptedPoints,
          interiorWhiteRatio: result.interiorWhiteRatio,
          medianError: result.medianError,
        ),
      );

      velocityX = dx != null && dt > 0 ? dx / dt : null;
      velocityY = dy != null && dt > 0 ? dy / dt : null;

      lastX = centerX;
      lastY = centerY;
      lastIndex = frame.frameIndex;
      lastTimestamp = frame.timestamp;
    }

    return WhiteBallBufferAnalysis(
      saturation: maxSaturation,
      samples: List.unmodifiable(samples),
    );
  }
}
