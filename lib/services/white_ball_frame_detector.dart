import '../models/ball_candidate.dart';
import 'frame_extractor.dart';
import 'white_ball_detector.dart';

/// Connects native BGRA frame ROI decoding to white ball detection.
class WhiteBallFrameDetector {
  const WhiteBallFrameDetector._();

  // Keep the same rounding rule as WhiteBallDetector.
  static int _round(double value) {
    final lower = value.floor();
    final fraction = value - lower;

    if (fraction == 0.5) {
      return lower.isEven ? lower : lower + 1;
    }

    return value.round();
  }

  static WhiteBallDetectionResult detect({
    required ExtractedVideoFrame frame,
    required double predictedX,
    required double predictedY,
    required double radius,
    bool diagnostic = false,
  }) {
    if (!predictedX.isFinite ||
        !predictedY.isFinite ||
        !radius.isFinite ||
        radius <= 0) {
      throw ArgumentError('Invalid white ball search parameters.');
    }

    final width = frame.width;
    final height = frame.height;

    if (frame.pixelFormat != 'BGRA8888' ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0) {
      throw StateError('White ball detection requires a valid BGRA frame.');
    }

    const roiSize = WhiteBallDetector.roiSize;
    const halfSize = roiSize ~/ 2;

    final requestedX = _round(predictedX) - halfSize;
    final requestedY = _round(predictedY) - halfSize;

    final originX = requestedX.clamp(0, width);
    final originY = requestedY.clamp(0, height);
    final endX = (requestedX + roiSize).clamp(0, width);
    final endY = (requestedY + roiSize).clamp(0, height);

    final roi = FrameExtractor.decodeFrameRoi(
      frame,
      minX: originX,
      minY: originY,
      maxX: endX,
      maxY: endY,
    );

    if (roi == null) {
      return const WhiteBallDetectionResult(
        candidate: null,
        failure: WhiteBallDetectionFailure.roiDecodeFailed,
        acceptedPoints: 0,
        interiorWhiteRatio: 0.0,
        maskMicroseconds: 0,
        fitMicroseconds: 0,
      );
    }

    final result = WhiteBallDetector.detect(
      image: roi,
      predictedX: predictedX - originX,
      predictedY: predictedY - originY,
      radius: radius,
      diagnostic: diagnostic,
    );

    final candidate = result.candidate;

    return WhiteBallDetectionResult(
      candidate: candidate == null
          ? null
          : BallCandidate(
              centerX: candidate.centerX + originX,
              centerY: candidate.centerY + originY,
              radius: candidate.radius,
              confidence: candidate.confidence,
              isCombinedRedYellow: candidate.isCombinedRedYellow,
              isMotionBlur: candidate.isMotionBlur,
            ),
      failure: result.failure,
      acceptedPoints: result.acceptedPoints,
      medianError: result.medianError,
      interiorWhiteRatio: result.interiorWhiteRatio,
      maskMicroseconds: result.maskMicroseconds,
      fitMicroseconds: result.fitMicroseconds,
      diagnosticOriginal: result.diagnosticOriginal,
      diagnosticMask: result.diagnosticMask,
      diagnosticFit: result.diagnosticFit,
    );
  }
}
