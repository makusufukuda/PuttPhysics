import 'package:flutter_test/flutter_test.dart';
import 'package:putt_physics_v1/models/putter_candidate.dart';
import 'package:putt_physics_v1/services/putter_tracker.dart';

void main() {
  group('PutterTracker diagnostics', () {
    late PutterTracker tracker;

    setUp(() {
      tracker = PutterTracker();
    });

    PutterCandidate candidate(double x, {double confidence = 0.95}) {
      return PutterCandidate(
        centerX: x,
        centerY: 200,
        width: 80,
        height: 20,
        blobCount: 2,
        confidence: confidence,
      );
    }

    PutterTrackingResult track(int frame, List<PutterCandidate> candidates) {
      return tracker.trackDetailed(
        frameIndex: frame,
        timestamp: Duration(microseconds: (frame - 1) * 8333),
        candidates: candidates,
      );
    }

    test('Reports successful initial tracking', () {
      final result = track(1, [
        candidate(100),
        candidate(200, confidence: 0.80),
      ]);

      expect(result.isValid, isTrue);
      expect(result.failure, isNull);
      expect(result.candidateCount, 2);
      expect(result.maximumMovementPixels, 240.0);
      expect(result.previousFrameIndex, isNull);
      expect(result.nearestCandidateDistancePixels, isNull);
      expect(result.tracked?.centerX, 100);
    });

    test('Reports missing candidates', () {
      final initial = track(1, []);
      expect(initial.isValid, isFalse);
      expect(initial.failure, PutterTrackingFailure.noCandidates);
      expect(initial.previousFrameIndex, isNull);

      track(2, [candidate(100)]);

      final result = track(3, []);

      expect(result.isValid, isFalse);
      expect(result.tracked, isNull);
      expect(result.candidateCount, 0);
      expect(result.previousFrameIndex, 2);
      expect(result.nearestCandidateDistancePixels, isNull);
      expect(result.failure, PutterTrackingFailure.noCandidates);
    });

    test('Reports candidates outside movement limit', () {
      track(1, [candidate(100)]);

      final result = track(2, [candidate(400), candidate(350)]);

      expect(result.isValid, isFalse);
      expect(result.tracked, isNull);
      expect(result.candidateCount, 2);
      expect(result.previousFrameIndex, 1);
      expect(result.maximumMovementPixels, 240.0);
      expect(result.nearestCandidateDistancePixels, 250.0);
      expect(
        result.failure,
        PutterTrackingFailure.noCandidateWithinMovementLimit,
      );
    });

    test('Accepts exact movement limit', () {
      track(1, [candidate(100)]);

      final result = track(2, [candidate(340)]);

      expect(result.isValid, isTrue);
      expect(result.failure, isNull);
      expect(result.previousFrameIndex, 1);
      expect(result.nearestCandidateDistancePixels, 240.0);
      expect(result.tracked?.centerX, 340);
    });

    test('Preserves last successful position after failures', () {
      track(1, [candidate(100)]);

      final missing = track(2, []);
      expect(missing.isValid, isFalse);

      final outside = track(3, [candidate(400)]);
      expect(outside.isValid, isFalse);
      expect(outside.previousFrameIndex, 1);

      final recovered = track(4, [
        candidate(120, confidence: 0.80),
        candidate(180, confidence: 0.99),
      ]);

      expect(recovered.isValid, isTrue);
      expect(recovered.failure, isNull);
      expect(recovered.previousFrameIndex, 1);
      expect(recovered.nearestCandidateDistancePixels, 20.0);
      expect(recovered.tracked?.centerX, 120);
      expect(recovered.tracked?.frameIndex, 4);
      expect(recovered.tracked?.timestamp.inMicroseconds, 24999);
    });

    test('Reset clears previous tracking diagnostics', () {
      track(1, [candidate(100)]);
      tracker.reset();

      final result = track(2, [candidate(500)]);

      expect(result.isValid, isTrue);
      expect(result.failure, isNull);
      expect(result.previousFrameIndex, isNull);
      expect(result.nearestCandidateDistancePixels, isNull);
      expect(result.tracked?.centerX, 500);
    });
  });

  test('tracks putter movement across frames', () {
    final tracker = PutterTracker();
    const candidate = PutterCandidate(
      centerX: 100,
      centerY: 200,
      width: 80,
      height: 20,
      blobCount: 2,
      confidence: 0.95,
    );
    final first = tracker.track(
      frameIndex: 1,
      timestamp: Duration.zero,
      candidates: [candidate],
    );
    expect(first?.centerX, 100);
    final second = tracker.track(
      frameIndex: 2,
      timestamp: const Duration(milliseconds: 17),
      candidates: const [
        PutterCandidate(
          centerX: 110,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.95,
        ),
      ],
    );
    expect(second?.centerX, 110);
    expect(second?.timestamp.inMilliseconds, 17);
  });

  test("preserves position after a missed frame", () {
    final tracker = PutterTracker();

    tracker.track(
      frameIndex: 1,
      timestamp: Duration.zero,
      candidates: const [
        PutterCandidate(
          centerX: 100,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.95,
        ),
      ],
    );

    final missed = tracker.track(
      frameIndex: 2,
      timestamp: const Duration(milliseconds: 17),
      candidates: const [],
    );

    expect(missed, isNull);

    final recovered = tracker.track(
      frameIndex: 3,
      timestamp: const Duration(milliseconds: 33),
      candidates: const [
        PutterCandidate(
          centerX: 115,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.95,
        ),
      ],
    );

    expect(recovered?.centerX, 115);
    expect(recovered?.frameIndex, 3);
  });

  test("selects nearest putter candidate", () {
    final tracker = PutterTracker();

    tracker.track(
      frameIndex: 1,
      timestamp: Duration.zero,
      candidates: const [
        PutterCandidate(
          centerX: 100,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.95,
        ),
      ],
    );

    final result = tracker.track(
      frameIndex: 2,
      timestamp: const Duration(milliseconds: 17),
      candidates: const [
        PutterCandidate(
          centerX: 110,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.80,
        ),
        PutterCandidate(
          centerX: 190,
          centerY: 200,
          width: 80,
          height: 20,
          blobCount: 2,
          confidence: 0.99,
        ),
      ],
    );

    expect(result?.centerX, 110);
  });
}
