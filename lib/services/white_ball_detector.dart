import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/ball_candidate.dart';

enum WhiteBallDetectionFailure {
  insufficientWhiteRatio,
  insufficientAcceptedPoints,
  roiDecodeFailed,
}

class WhiteBallDetectionResult {
  const WhiteBallDetectionResult({
    required this.candidate,
    required this.acceptedPoints,
    required this.interiorWhiteRatio,
    required this.maskMicroseconds,
    required this.fitMicroseconds,
    this.medianError,
    this.failure,
    this.diagnosticOriginal,
    this.diagnosticMask,
    this.diagnosticFit,
  });

  final BallCandidate? candidate;
  final int acceptedPoints;
  final double interiorWhiteRatio;
  final int maskMicroseconds;
  final int fitMicroseconds;
  final double? medianError;
  final WhiteBallDetectionFailure? failure;
  final img.Image? diagnosticOriginal;
  final img.Image? diagnosticMask;
  final img.Image? diagnosticFit;

  bool get isValid => candidate != null;
}

class WhiteBallDetector {
  const WhiteBallDetector._();

  static const int roiSize = 200;
  static const double maximumSaturation = 0.40;
  static const double minimumValue = 0.65;
  static const double minimumWhiteRatio = 0.60;
  static const int minimumAcceptedPoints = 40;
  static const double radialTolerance = 2.0;

  // Python-compatible rounding (ties to even).
  static int _round(double value) {
    final lower = value.floor();
    final fraction = value - lower;

    if (fraction == 0.5) {
      return lower.isEven ? lower : lower + 1;
    }

    return value.round();
  }

  static WhiteBallDetectionResult detect({
    required img.Image image,
    required double predictedX,
    required double predictedY,
    required double radius,
    double maxSaturation = maximumSaturation,
    bool diagnostic = false,
  }) {
    if (!predictedX.isFinite ||
        !predictedY.isFinite ||
        !radius.isFinite ||
        radius <= 0 ||
        !maxSaturation.isFinite ||
        maxSaturation < 0.0 ||
        maxSaturation > 1.0) {
      throw ArgumentError('Invalid white ball search parameters.');
    }

    final maskWatch = Stopwatch()..start();

    final ox = _round(predictedX) - 100;
    final oy = _round(predictedY) - 100;

    final rawMask = Uint8List(roiSize * roiSize);

    for (var y = 0; y < roiSize; y++) {
      for (var x = 0; x < roiSize; x++) {
        final gx = ox + x;
        final gy = oy + y;

        if (gx < 0 || gy < 0 || gx >= image.width || gy >= image.height) {
          continue;
        }

        final pixel = image.getPixel(gx, gy);

        final red = pixel.r.toDouble();
        final green = pixel.g.toDouble();
        final blue = pixel.b.toDouble();

        final high = math.max(red, math.max(green, blue));
        final low = math.min(red, math.min(green, blue));

        final saturation = high == 0 ? 0.0 : (high - low) / high;

        final value = high / 255.0;

        if (saturation <= maxSaturation && value >= minimumValue) {
          rawMask[y * roiSize + x] = 1;
        }
      }
    }

    // Binary 3x3 median filter.
    final mask = Uint8List(roiSize * roiSize);

    for (var y = 0; y < roiSize; y++) {
      for (var x = 0; x < roiSize; x++) {
        var count = 0;

        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final sx = (x + dx).clamp(0, roiSize - 1);
            final sy = (y + dy).clamp(0, roiSize - 1);

            count += rawMask[sy * roiSize + sx];
          }
        }

        if (count >= 5) {
          mask[y * roiSize + x] = 1;
        }
      }
    }

    final rx = predictedX - ox;
    final ry = predictedY - oy;

    final points = <({int x, int y})>[];

    for (var y = 1; y < roiSize - 1; y++) {
      for (var x = 1; x < roiSize - 1; x++) {
        if (x < rx || y > ry) continue;

        final dx = x - rx;
        final dy = y - ry;
        final distance = math.sqrt(dx * dx + dy * dy);

        if ((distance - radius).abs() > 55.0) continue;

        final i = y * roiSize + x;

        if (mask[i] == 0) continue;

        if (mask[i - 1] == 0 ||
            mask[i + 1] == 0 ||
            mask[i - roiSize] == 0 ||
            mask[i + roiSize] == 0) {
          points.add((x: x, y: y));
        }
      }
    }

    maskWatch.stop();

    final fitWatch = Stopwatch()..start();

    final offsets = <({int x, int y})>[
      for (final fx in [0.25, 0.50, 0.75])
        for (final fy in [-0.50, -0.25, 0.0, 0.25, 0.50])
          (x: _round(radius * fx), y: _round(radius * fy)),
    ];

    double whiteRatio(double x, double y) {
      var count = 0;

      for (final offset in offsets) {
        final px = _round(x) + offset.x;
        final py = _round(y) + offset.y;

        if (px >= 0 &&
            py >= 0 &&
            px < roiSize &&
            py < roiSize &&
            mask[py * roiSize + px] != 0) {
          count++;
        }
      }

      return count / offsets.length;
    }

    ({int count, double error}) evaluate(double x, double y) {
      if (whiteRatio(x, y) < minimumWhiteRatio) {
        return (count: 0, error: double.infinity);
      }

      final errors = <double>[];

      for (final point in points) {
        if (point.x < x || point.y > y) continue;

        final dx = point.x - x;
        final dy = point.y - y;

        final error = (math.sqrt(dx * dx + dy * dy) - radius).abs();

        if (error <= radialTolerance) {
          errors.add(error);
        }
      }

      if (errors.isEmpty) {
        return (count: 0, error: double.infinity);
      }

      errors.sort();

      final middle = errors.length ~/ 2;

      final median = errors.length.isOdd
          ? errors[middle]
          : (errors[middle - 1] + errors[middle]) / 2.0;

      return (count: errors.length, error: median);
    }

    var cx = rx;
    var cy = ry;

    for (final stage in [
      (step: 5.0, span: 8),
      (step: 1.0, span: 5),
      (step: 0.2, span: 5),
    ]) {
      var bestX = cx;
      var bestY = cy;
      var bestCount = -1;
      var bestError = double.infinity;

      for (var i = -stage.span; i <= stage.span; i++) {
        for (var j = -stage.span; j <= stage.span; j++) {
          final x = cx + i * stage.step;
          final y = cy + j * stage.step;

          if ((x - rx).abs() > 50.0 || (y - ry).abs() > 50.0) {
            continue;
          }

          final score = evaluate(x, y);

          if (score.count > bestCount ||
              (score.count == bestCount && score.error < bestError)) {
            bestX = x;
            bestY = y;
            bestCount = score.count;
            bestError = score.error;
          }
        }
      }

      cx = bestX;
      cy = bestY;
    }

    final score = evaluate(cx, cy);
    final ratio = whiteRatio(cx, cy);

    final valid =
        score.count >= minimumAcceptedPoints && ratio >= minimumWhiteRatio;

    fitWatch.stop();

    img.Image? diagnosticOriginal;
    img.Image? diagnosticMask;
    img.Image? diagnosticFit;

    if (diagnostic) {
      final original = img.Image(width: roiSize, height: roiSize);
      final maskImage = img.Image(width: roiSize, height: roiSize);

      for (var y = 0; y < roiSize; y++) {
        for (var x = 0; x < roiSize; x++) {
          final gx = ox + x;
          final gy = oy + y;

          if (gx >= 0 && gy >= 0 && gx < image.width && gy < image.height) {
            original.setPixel(x, y, image.getPixel(gx, gy));
          }

          final v = mask[y * roiSize + x] != 0 ? 255 : 0;
          maskImage.setPixelRgb(x, y, v, v, v);
        }
      }

      final fit = img.Image.from(original);

      void dot(int x, int y, int r, int g, int b) {
        if (x >= 0 && y >= 0 && x < roiSize && y < roiSize) {
          fit.setPixelRgb(x, y, r, g, b);
        }
      }

      // Yellow: all extracted boundary points.
      for (final point in points) {
        dot(point.x, point.y, 255, 220, 0);
      }

      // Green: points accepted by the final evaluation.
      if (ratio >= minimumWhiteRatio) {
        for (final point in points) {
          if (point.x < cx || point.y > cy) continue;

          final dx = point.x - cx;
          final dy = point.y - cy;
          final error = (math.sqrt(dx * dx + dy * dy) - radius).abs();

          if (error <= radialTolerance) {
            dot(point.x, point.y, 0, 255, 0);
          }
        }
      }

      // Red: fitted circle.
      for (var degree = 0; degree < 360; degree++) {
        final angle = degree * math.pi / 180.0;
        dot(
          _round(cx + radius * math.cos(angle)),
          _round(cy + radius * math.sin(angle)),
          255,
          0,
          0,
        );
      }

      // Cyan: predicted center.
      for (var d = -5; d <= 5; d++) {
        dot(_round(rx) + d, _round(ry), 0, 220, 255);
        dot(_round(rx), _round(ry) + d, 0, 220, 255);
      }

      // Red: fitted center.
      for (var d = -5; d <= 5; d++) {
        dot(_round(cx) + d, _round(cy), 255, 0, 0);
        dot(_round(cx), _round(cy) + d, 255, 0, 0);
      }

      diagnosticOriginal = original;
      diagnosticMask = maskImage;
      diagnosticFit = fit;
    }

    return WhiteBallDetectionResult(
      candidate: valid
          ? BallCandidate(
              centerX: cx + ox,
              centerY: cy + oy,
              radius: radius,
              confidence: ratio,
            )
          : null,
      failure: valid
          ? null
          : ratio < minimumWhiteRatio
          ? WhiteBallDetectionFailure.insufficientWhiteRatio
          : WhiteBallDetectionFailure.insufficientAcceptedPoints,
      acceptedPoints: score.count,
      medianError: score.error.isFinite ? score.error : null,
      interiorWhiteRatio: ratio,
      maskMicroseconds: maskWatch.elapsedMicroseconds,
      fitMicroseconds: fitWatch.elapsedMicroseconds,
      diagnosticOriginal: diagnosticOriginal,
      diagnosticMask: diagnosticMask,
      diagnosticFit: diagnosticFit,
    );
  }
}
