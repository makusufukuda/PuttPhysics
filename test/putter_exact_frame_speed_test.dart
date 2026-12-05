import 'package:flutter_test/flutter_test.dart';
import 'package:putt_physics_v1/models/tracked_putter.dart';
import 'package:putt_physics_v1/models/putter_tracking_session.dart';
import 'package:putt_physics_v1/services/putter_buffer_analyzer.dart';

PutterTrackingSession makeSession(List<(int, int, double)> rows) {
  final session = PutterTrackingSession();

  for (final row in rows) {
    session.add(
      TrackedPutter(
        frameIndex: row.$1,
        timestamp: Duration(microseconds: row.$2),
        centerX: row.$3,
        centerY: 200,
        width: 60,
        height: 20,
        confidence: 0.9,
      ),
    );
  }

  return session;
}

PutterFrameSpeed? getSpeed(
  PutterTrackingSession session,
  int previous,
  int current,
) {
  return PutterBufferAnalyzer.exactFrameSpeed(
    session: session,
    previousFrame: previous,
    currentFrame: current,
  );
}

void main() {
  test('01 Exact requested interval', () {
    final session = makeSession([
      (100, 1000000, 100),
      (101, 1010000, 110),
      (102, 1020000, 130),
      (103, 1030000, 160),
    ]);

    final result = getSpeed(session, 101, 102);

    expect(result, isNotNull);
    expect(result!.previousFrame, 101);
    expect(result.currentFrame, 102);
    expect(result.speedPixelsPerSecond, closeTo(2000, 0.001));
  });

  test('02 shaft02 actual PTS interval', () {
    final session = makeSession([(358, 2984583, 100), (359, 2992917, 110)]);

    final result = getSpeed(session, 358, 359);

    expect(result, isNotNull);
    expect(result!.previousFrame, 358);
    expect(result.currentFrame, 359);
    expect(result.speedPixelsPerSecond, closeTo(10 * 1000000 / 8334, 0.001));
  });

  test('03 IMG_2948 actual PTS interval', () {
    final session = makeSession([(724, 3085833, 100), (725, 3090000, 110)]);

    final result = getSpeed(session, 724, 725);

    expect(result, isNotNull);
    expect(result!.previousFrame, 724);
    expect(result.currentFrame, 725);
    expect(result.speedPixelsPerSecond, closeTo(10 * 1000000 / 4167, 0.001));
  });

  test('04 Missing previous frame', () {
    final session = makeSession([
      (100, 1000000, 100),
      (101, 1010000, 110),
      (103, 1030000, 130),
      (104, 1040000, 140),
    ]);

    expect(getSpeed(session, 102, 103), isNull);
  });

  test('05 Missing current frame: no fallback', () {
    final session = makeSession([
      (100, 1000000, 100),
      (101, 1010000, 110),
      (102, 1020000, 120),
      (104, 1040000, 140),
    ]);

    expect(getSpeed(session, 102, 103), isNull);

    final legacy = PutterBufferAnalyzer.lastPreMovementSpeed(
      session: session,
      movementStartFrame: 104,
    );

    expect(legacy, isNotNull);
    expect(legacy!.previousFrame, 101);
    expect(legacy.currentFrame, 102);
  });

  test('06 Non-consecutive requested frames', () {
    final session = makeSession([(100, 1000000, 100), (102, 1020000, 120)]);

    expect(getSpeed(session, 100, 102), isNull);
  });

  test('07 Reversed requested frames', () {
    final session = makeSession([(100, 1000000, 100), (101, 1010000, 110)]);

    expect(getSpeed(session, 101, 100), isNull);
  });

  test('08 Identical requested frames', () {
    final session = makeSession([(100, 1000000, 100), (101, 1010000, 110)]);

    expect(getSpeed(session, 100, 100), isNull);
  });

  test('09 Negative requested frame', () {
    final session = makeSession([(-1, 1000000, 100), (0, 1010000, 110)]);

    expect(getSpeed(session, -1, 0), isNull);
  });

  test('10 Invalid PTS interval over one second', () {
    final session = makeSession([(100, 1000000, 100), (101, 2000001, 110)]);

    expect(getSpeed(session, 100, 101), isNull);
  });

  test('11 Non-finite speed', () {
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      final session = makeSession([(100, 1000000, 100), (101, 1010000, value)]);

      expect(getSpeed(session, 100, 101), isNull);
    }
  });

  test('12 Empty tracking session', () {
    final session = PutterTrackingSession();

    expect(getSpeed(session, 100, 101), isNull);
  });
}
