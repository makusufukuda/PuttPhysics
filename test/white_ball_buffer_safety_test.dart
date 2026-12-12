import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:putt_physics_v1/models/tracked_ball.dart';
import 'package:putt_physics_v1/services/putter_frame_buffer.dart';
import 'package:putt_physics_v1/services/white_ball_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_detector.dart';

void main() {
  const seed = TrackedBall(
    frameIndex: 100,
    timestamp: Duration(microseconds: 1000000),
    centerX: 250.0,
    centerY: 350.0,
    radius: 40.0,
    confidence: 1.0,
  );

  img.Image makeImage({
    int centerX = 150,
    int centerY = 150,
    bool visible = true,
  }) {
    final image = img.Image(width: 300, height: 300);

    if (visible) {
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          final dx = x - centerX;
          final dy = y - centerY;

          if (dx * dx + dy * dy <= 1600) {
            image.setPixelRgb(x, y, 255, 255, 255);
          }
        }
      }
    }

    return image;
  }

  void addFrame(
    PutterFrameBuffer buffer,
    int index,
    int pts, {
    int centerX = 150,
    int centerY = 150,
    int originX = 100,
    int originY = 200,
    bool visible = true,
  }) {
    buffer.addCropped(
      image: makeImage(centerX: centerX, centerY: centerY, visible: visible),
      frameIndex: index,
      timestamp: Duration(microseconds: pts),
      originX: originX,
      originY: originY,
    );
  }

  WhiteBallBufferAnalysis analyze(
    PutterFrameBuffer buffer, {
    List<TrackedBall> history = const [seed],
    double saturation = 0.40,
  }) {
    return WhiteBallBufferAnalyzer.analyze(
      buffer: buffer,
      history: history,
      radius: 40.0,
      maxSaturation: saturation,
    );
  }

  test('Empty buffer is rejected', () {
    final result = analyze(PutterFrameBuffer());

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Empty buffer');
    expect(result.samples, isEmpty);
  });

  test('Missing preceding position is rejected', () {
    final buffer = PutterFrameBuffer();
    addFrame(buffer, 101, 1008333);

    final result = analyze(buffer, history: const []);

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Missing preceding ball position');
  });

  test('Missing frame is rejected', () {
    final buffer = PutterFrameBuffer();
    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 103, 1025000);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Non-consecutive frame indices');
  });

  test('Duplicate PTS is rejected', () {
    final buffer = PutterFrameBuffer();
    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 102, 1008333);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Invalid frame timestamps');
  });

  test('Reversed PTS is rejected', () {
    final buffer = PutterFrameBuffer();
    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 102, 1004000);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Invalid frame timestamps');
  });

  test('Excessive PTS interval is rejected', () {
    final buffer = PutterFrameBuffer();
    addFrame(buffer, 101, 2000001);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.failureReason, 'Invalid frame timestamps');
  });

  test('ROI outside buffered image is rejected', () {
    final buffer = PutterFrameBuffer();

    addFrame(buffer, 101, 1008333, originY: 300);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.samples.single.isValid, isFalse);
    expect(result.samples.single.failureReason, 'ROI outside buffered image');
    expect(result.samples.single.detectionFailure, isNull);
    expect(result.samples.single.speedPixelsPerSecond, isNull);
  });

  test('Global coordinates and actual PTS are preserved', () {
    final buffer = PutterFrameBuffer();

    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 102, 1018333, centerY: 140);

    final result = analyze(buffer);

    expect(result.isComplete, isTrue);

    final first = result.samples.first;
    final second = result.samples.last;

    expect(first.centerX!, closeTo(250.0, 2.0));
    expect(first.centerY!, closeTo(350.0, 2.0));
    expect(second.centerY!, closeTo(340.0, 2.0));

    expect(second.timestamp.inMicroseconds, 1018333);

    expect(
      second.speedPixelsPerSecond!,
      closeTo(second.distancePixels! / 0.01, 0.000001),
    );
  });

  test('No speed calculation across detection failure', () {
    final buffer = PutterFrameBuffer();

    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 102, 1016667, visible: false);
    addFrame(buffer, 103, 1025000, centerY: 140);
    addFrame(buffer, 104, 1033333, centerY: 130);

    final result = analyze(buffer);

    expect(result.isComplete, isFalse);
    expect(result.samples.length, 4);

    expect(result.samples[0].isValid, isTrue);
    expect(result.samples[0].detectionFailure, isNull);
    expect(result.samples[1].isValid, isFalse);
    expect(result.samples[1].failureReason, 'White ball detection failed');
    expect(
      result.samples[1].detectionFailure,
      WhiteBallDetectionFailure.insufficientWhiteRatio,
    );
    expect(result.samples[1].speedPixelsPerSecond, isNull);

    expect(result.samples[2].isValid, isTrue);
    expect(result.samples[2].detectionFailure, isNull);
    expect(result.samples[2].distancePixels, isNull);
    expect(result.samples[2].speedPixelsPerSecond, isNull);

    expect(result.samples[3].isValid, isTrue);
    expect(result.samples[3].speedPixelsPerSecond, isNotNull);
  });

  test('Preserves insufficient accepted points failure', () {
    final buffer = PutterFrameBuffer();
    final image = img.Image(width: 300, height: 300);

    img.fill(image, color: img.ColorRgb8(255, 255, 255));

    buffer.addCropped(
      image: image,
      frameIndex: 101,
      timestamp: const Duration(microseconds: 1008333),
      originX: 100,
      originY: 200,
    );

    final result = analyze(buffer);
    final sample = result.samples.single;

    expect(result.isComplete, isFalse);
    expect(sample.isValid, isFalse);
    expect(sample.frameIndex, 101);
    expect(sample.timestamp.inMicroseconds, 1008333);
    expect(sample.interiorWhiteRatio, 1.0);
    expect(sample.acceptedPoints, 0);
    expect(sample.speedPixelsPerSecond, isNull);
    expect(sample.failureReason, 'White ball detection failed');
    expect(
      sample.detectionFailure,
      WhiteBallDetectionFailure.insufficientAcceptedPoints,
    );
  });

  test('Independent analyses preserve buffer and history', () {
    final buffer = PutterFrameBuffer();

    addFrame(buffer, 101, 1008333);
    addFrame(buffer, 102, 1016667, centerY: 140);

    final history = <TrackedBall>[seed];
    final before = buffer.frames;

    final first = analyze(buffer, history: history);

    final low = analyze(buffer, history: history, saturation: 0.25);

    final repeated = analyze(buffer, history: history);

    expect(first.isComplete, isTrue);
    expect(low.isComplete, isTrue);
    expect(repeated.isComplete, isTrue);

    expect(buffer.length, before.length);
    expect(history.length, 1);
    expect(history.single, same(seed));

    for (var i = 0; i < before.length; i++) {
      expect(buffer.frames[i], same(before[i]));

      expect(repeated.samples[i].centerX, first.samples[i].centerX);

      expect(repeated.samples[i].centerY, first.samples[i].centerY);

      expect(repeated.samples[i].medianError, first.samples[i].medianError);
    }
  });
}
