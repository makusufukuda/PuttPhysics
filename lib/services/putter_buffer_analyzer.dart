import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/putter_candidate.dart';
import '../models/putter_tracking_session.dart';
import '../models/tracked_ball.dart';
import '../models/tracked_putter.dart';
import 'putter_detector.dart';
import 'putter_frame_buffer.dart';
import 'putter_tracker.dart';

class PutterBufferedDetection {
  const PutterBufferedDetection({
    required this.frameIndex,
    required this.timestamp,
    required this.candidates,
    this.pinkPixelCount,
    this.extractedBlobCount,
    this.eligibleBlobCount,
    this.detectionFailure,
  });

  final int frameIndex;
  final Duration timestamp;
  final List<PutterCandidate> candidates;
  final int? pinkPixelCount;
  final int? extractedBlobCount;
  final int? eligibleBlobCount;
  final PutterDetectionFailure? detectionFailure;

  int get pairCount => candidates.length;
}

class PutterBufferedTrackingSample {
  const PutterBufferedTrackingSample({
    required this.detection,
    required this.tracking,
  });

  final PutterBufferedDetection detection;
  final PutterTrackingResult tracking;

  int get frameIndex => detection.frameIndex;
  Duration get timestamp => detection.timestamp;
  bool get isDetected => detection.candidates.isNotEmpty;
  bool get isTracked => tracking.isValid;
}

class PutterBufferedTrackingAnalysis {
  const PutterBufferedTrackingAnalysis({
    required this.session,
    required this.samples,
  });

  final PutterTrackingSession session;
  final List<PutterBufferedTrackingSample> samples;
}

class PutterBallDistance {
  const PutterBallDistance({
    required this.frameIndex,
    required this.timestamp,
    required this.centerDistancePixels,
  });

  final int frameIndex;
  final Duration timestamp;
  final double centerDistancePixels;
}

class PutterBufferAnalyzer {
  const PutterBufferAnalyzer._();

  static PutterFrameSpeed? exactFrameSpeed({
    required PutterTrackingSession session,
    required int previousFrame,
    required int currentFrame,
  }) {
    if (previousFrame < 0 || currentFrame != previousFrame + 1) {
      return null;
    }

    for (final speed in session.allFrameSpeeds()) {
      if (speed.previousFrame == previousFrame &&
          speed.currentFrame == currentFrame &&
          speed.speedPixelsPerSecond.isFinite) {
        return speed;
      }
    }

    return null;
  }

  static PutterFrameSpeed? lastPreMovementSpeed({
    required PutterTrackingSession session,
    required int movementStartFrame,
  }) {
    PutterFrameSpeed? latest;

    for (final speed in session.allFrameSpeeds()) {
      if (speed.currentFrame >= movementStartFrame) {
        continue;
      }

      if (latest == null || speed.currentFrame > latest.currentFrame) {
        latest = speed;
      }
    }

    return latest;
  }

  static List<PutterBallDistance> matchBallPositions({
    required List<TrackedPutter> putters,
    required List<TrackedBall> balls,
  }) {
    final ballsByFrame = {for (final ball in balls) ball.frameIndex: ball};

    final results = <PutterBallDistance>[];

    for (final putter in putters) {
      final ball = ballsByFrame[putter.frameIndex];
      if (ball == null) continue;

      if (ball.timestamp != putter.timestamp) {
        debugPrint(
          'PUTTER BALL PTS MISMATCH '
          'frame=${putter.frameIndex} '
          'putterPtsUs=${putter.timestamp.inMicroseconds} '
          'ballPtsUs=${ball.timestamp.inMicroseconds}',
        );
        continue;
      }

      final dx = putter.centerX - ball.centerX;
      final dy = putter.centerY - ball.centerY;

      results.add(
        PutterBallDistance(
          frameIndex: putter.frameIndex,
          timestamp: putter.timestamp,
          centerDistancePixels: math.sqrt(dx * dx + dy * dy),
        ),
      );
    }

    return results;
  }

  static PutterTrackingSession trackDetections(
    List<PutterBufferedDetection> detections,
  ) {
    return trackDetectionsDetailed(detections).session;
  }

  static PutterBufferedTrackingAnalysis trackDetectionsDetailed(
    List<PutterBufferedDetection> detections,
  ) {
    final tracker = PutterTracker();
    final session = PutterTrackingSession();
    final samples = <PutterBufferedTrackingSample>[];

    for (final detection in detections) {
      final tracking = tracker.trackDetailed(
        frameIndex: detection.frameIndex,
        timestamp: detection.timestamp,
        candidates: detection.candidates,
      );

      samples.add(
        PutterBufferedTrackingSample(detection: detection, tracking: tracking),
      );

      final tracked = tracking.tracked;

      if (tracked != null) {
        session.add(tracked);
      }
    }

    return PutterBufferedTrackingAnalysis(
      session: session,
      samples: List.unmodifiable(samples),
    );
  }

  static List<PutterBufferedDetection> analyze(PutterFrameBuffer buffer) {
    final results = <PutterBufferedDetection>[];

    for (final frame in buffer.frames) {
      final detection = PutterDetector.detectDecodedDetailed(
        frame.image,
        frameIndex: frame.frameIndex,
      );

      final localCandidates = detection.candidates;

      final globalCandidates = [
        for (final candidate in localCandidates)
          PutterCandidate(
            centerX: candidate.centerX + frame.originX,
            centerY: candidate.centerY + frame.originY,
            width: candidate.width,
            height: candidate.height,
            blobCount: candidate.blobCount,
            confidence: candidate.confidence,
          ),
      ];

      results.add(
        PutterBufferedDetection(
          frameIndex: frame.frameIndex,
          timestamp: frame.timestamp,
          candidates: globalCandidates,
          pinkPixelCount: detection.pinkPixelCount,
          extractedBlobCount: detection.extractedBlobCount,
          eligibleBlobCount: detection.eligibleBlobCount,
          detectionFailure: detection.failure,
        ),
      );
    }

    return results;
  }
}
