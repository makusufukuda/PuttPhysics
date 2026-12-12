import 'dart:math' as math;

import '../models/putter_candidate.dart';
import '../models/tracked_putter.dart';

enum PutterTrackingFailure { noCandidates, noCandidateWithinMovementLimit }

class PutterTrackingResult {
  const PutterTrackingResult({
    required this.tracked,
    required this.candidateCount,
    required this.maximumMovementPixels,
    this.previousFrameIndex,
    this.nearestCandidateDistancePixels,
    this.failure,
  });

  final TrackedPutter? tracked;
  final int candidateCount;
  final double maximumMovementPixels;
  final int? previousFrameIndex;
  final double? nearestCandidateDistancePixels;
  final PutterTrackingFailure? failure;

  bool get isValid => tracked != null;
}

class PutterTracker {
  PutterTracker({this.maximumMovementPixels = 240.0});

  final double maximumMovementPixels;
  TrackedPutter? _previous;

  void reset() {
    _previous = null;
  }

  TrackedPutter? track({
    required int frameIndex,
    required Duration timestamp,
    required List<PutterCandidate> candidates,
  }) {
    return trackDetailed(
      frameIndex: frameIndex,
      timestamp: timestamp,
      candidates: candidates,
    ).tracked;
  }

  PutterTrackingResult trackDetailed({
    required int frameIndex,
    required Duration timestamp,
    required List<PutterCandidate> candidates,
  }) {
    final previous = _previous;

    if (candidates.isEmpty) {
      return PutterTrackingResult(
        tracked: null,
        candidateCount: 0,
        maximumMovementPixels: maximumMovementPixels,
        previousFrameIndex: previous?.frameIndex,
        failure: PutterTrackingFailure.noCandidates,
      );
    }

    PutterCandidate? selected;
    double? nearestCandidateDistance;

    if (previous == null) {
      for (final candidate in candidates) {
        if (selected == null || candidate.confidence > selected.confidence) {
          selected = candidate;
        }
      }
    } else {
      var nearestDistance = double.infinity;
      for (final candidate in candidates) {
        final dx = candidate.centerX - previous.centerX;
        final dy = candidate.centerY - previous.centerY;
        final distance = math.sqrt(dx * dx + dy * dy);

        if (distance.isFinite &&
            (nearestCandidateDistance == null ||
                distance < nearestCandidateDistance)) {
          nearestCandidateDistance = distance;
        }

        if (distance <= maximumMovementPixels && distance < nearestDistance) {
          nearestDistance = distance;
          selected = candidate;
        }
      }
    }

    if (selected == null) {
      return PutterTrackingResult(
        tracked: null,
        candidateCount: candidates.length,
        maximumMovementPixels: maximumMovementPixels,
        previousFrameIndex: previous?.frameIndex,
        nearestCandidateDistancePixels: nearestCandidateDistance,
        failure: PutterTrackingFailure.noCandidateWithinMovementLimit,
      );
    }

    final result = TrackedPutter(
      frameIndex: frameIndex,
      timestamp: timestamp,
      centerX: selected.centerX,
      centerY: selected.centerY,
      width: selected.width,
      height: selected.height,
      confidence: selected.confidence,
    );
    _previous = result;

    return PutterTrackingResult(
      tracked: result,
      candidateCount: candidates.length,
      maximumMovementPixels: maximumMovementPixels,
      previousFrameIndex: previous?.frameIndex,
      nearestCandidateDistancePixels: nearestCandidateDistance,
    );
  }
}
