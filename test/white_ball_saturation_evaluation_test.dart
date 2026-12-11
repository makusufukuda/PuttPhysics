import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:putt_physics_v1/services/white_ball_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_saturation_selector.dart';

void main() {
  WhiteBallBufferAnalysis makeAnalysis({
    double saturation = 0.40,
    List<double> distances = const [0.0, 0.5, 0.5, 0.5, 5.0, 10.0, 10.0, 10.0],
    List<double>? angles,
    int? invalidIndex,
  }) {
    final samples = <WhiteBallBufferedSample>[];

    var x = 500.0;
    var y = 1400.0;

    for (var i = 0; i < distances.length; i++) {
      final distance = distances[i];
      final angle = (angles == null ? 0.0 : angles[i]) * math.pi / 180.0;

      final dx = distance * math.sin(angle);
      final dy = -distance * math.cos(angle);

      final predictedX = x;
      final predictedY = y;

      x += dx;
      y += dy;

      final valid = i != invalidIndex;

      samples.add(
        WhiteBallBufferedSample(
          frameIndex: 100 + i,
          timestamp: Duration(microseconds: 1000000 + i * 10000),
          predictedX: predictedX,
          predictedY: predictedY,
          centerX: valid ? x : null,
          centerY: valid ? y : null,
          dx: valid ? dx : null,
          dy: valid ? dy : null,
          distancePixels: valid ? distance : null,
          speedPixelsPerSecond: valid ? distance / 0.01 : null,
          failureReason: valid ? null : 'Synthetic detection failure',
        ),
      );
    }

    return WhiteBallBufferAnalysis(
      saturation: saturation,
      samples: List.unmodifiable(samples),
    );
  }

  test('01 Variation with odd sample count', () {
    expect(
      WhiteBallSaturationSelector.variation([80.0, 100.0, 120.0]),
      closeTo(40.0, 0.000001),
    );
  });

  test('02 Variation with even sample count', () {
    expect(
      WhiteBallSaturationSelector.variation([80.0, 120.0]),
      closeTo(40.0, 0.000001),
    );
  });

  test('03 Insufficient or zero speed samples', () {
    expect(WhiteBallSaturationSelector.variation([]), isNull);

    expect(WhiteBallSaturationSelector.variation([100.0]), isNull);

    expect(WhiteBallSaturationSelector.variation([0.0, 0.0]), isNull);
  });

  test('04 Movement threshold at exactly five pixels', () {
    final result = WhiteBallSaturationSelector.evaluate(makeAnalysis());

    expect(result.onset, 104);
    expect(result.reliable, isTrue);
    expect(result.staticMax, 0.5);
    expect(result.speedVariation, 0.0);
    expect(result.directionMax, closeTo(0.0, 0.000001));
  });

  test('05 Movement below five pixels', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: [0.0, 0.5, 0.5, 0.5, 4.999, 4.999, 4.999, 4.999]),
    );

    expect(result.onset, isNull);
    expect(result.reliable, isFalse);
  });

  test('06 Static limit at exactly two pixels', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: [0.0, 2.0, 0.5, 0.5, 5.0, 10.0, 10.0, 10.0]),
    );

    expect(result.staticMax, 2.0);
    expect(result.reliable, isTrue);
  });

  test('07 Static limit exceeded', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: [0.0, 2.001, 0.5, 0.5, 5.0, 10.0, 10.0, 10.0]),
    );

    expect(result.staticMax, 2.001);
    expect(result.reliable, isFalse);
  });

  test('08 Direction below fifteen degrees', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(angles: [0.0, 0.0, 0.0, 0.0, 0.0, 14.999, 14.999, 14.999]),
    );

    expect(result.directionMax!, closeTo(14.999, 0.000001));

    expect(result.reliable, isTrue);
  });

  test('09 Direction above fifteen degrees', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(angles: [0.0, 0.0, 0.0, 0.0, 0.0, 15.001, 15.001, 15.001]),
    );

    expect(result.directionMax!, closeTo(15.001, 0.000001));

    expect(result.reliable, isFalse);
  });

  test('10 First seed displacement is excluded', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: [20.0, 0.5, 0.5, 0.5, 5.0, 10.0, 10.0, 10.0]),
    );

    expect(result.staticMax, 0.5);
    expect(result.onset, 104);
    expect(result.reliable, isTrue);
  });

  test('11 Stationary samples are not movement', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: List.filled(8, 0.5)),
    );

    expect(result.onset, isNull);
    expect(result.reliable, isFalse);
  });

  test('12 Detection failure makes result unreliable', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(invalidIndex: 1),
    );

    expect(result.reliable, isFalse);
  });

  test('13 Opposite directions are not movement onset', () {
    final result = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(angles: [0.0, 0.0, 0.0, 0.0, 0.0, 180.0, 0.0, 180.0]),
    );

    expect(result.onset, isNull);
    expect(result.reliable, isFalse);
  });

  test('14 Common speed interval excludes onset', () {
    final a = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(distances: [0.0, 0.5, 0.5, 0.5, 10.0, 10.0, 10.0, 20.0]),
    );

    final b = WhiteBallSaturationSelector.evaluate(
      makeAnalysis(
        saturation: 0.25,
        distances: [0.0, 0.5, 0.5, 0.5, 0.5, 10.0, 10.0, 10.0],
      ),
    );

    final common = WhiteBallSaturationSelector.commonVariation(a, b);

    expect(a.onset, 104);
    expect(b.onset, 105);
    expect(common.frames, [106, 107]);

    expect(common.normalVariation!, closeTo(100.0 / 1.5, 0.000001));

    expect(common.lowVariation, 0.0);
  });

  WhiteBallSaturationEvaluation candidate(
    double saturation,
    double variation, {
    bool reliable = true,
  }) {
    return WhiteBallSaturationEvaluation(
      analysis: makeAnalysis(saturation: saturation),
      onset: 104,
      reliable: reliable,
      speedVariation: variation,
    );
  }

  test('15 Normal saturation at exactly fifty percent', () {
    final result = WhiteBallSaturationSelector.select(
      candidate(0.40, 50.0),
      candidate(0.25, 20.0),
      const WhiteBallCommonVariation(normalVariation: 50.0, lowVariation: 20.0),
    );

    expect(result.selectedSaturation, 0.40);
  });

  test('16 Low saturation at exactly thirty percent', () {
    final result = WhiteBallSaturationSelector.select(
      candidate(0.40, 50.001),
      candidate(0.25, 30.0),
      const WhiteBallCommonVariation(
        normalVariation: 50.001,
        lowVariation: 30.0,
      ),
    );

    expect(result.selectedSaturation, 0.25);
  });

  test('17 Low saturation above thirty percent', () {
    final result = WhiteBallSaturationSelector.select(
      candidate(0.40, 50.001),
      candidate(0.25, 30.001),
      const WhiteBallCommonVariation(
        normalVariation: 50.001,
        lowVariation: 30.001,
      ),
    );

    expect(result.isConfirmed, isFalse);
  });

  test('18 Invalid saturation order is rejected', () {
    expect(
      () => WhiteBallSaturationSelector.analyze(
        normal: makeAnalysis(saturation: 0.25),
        low: makeAnalysis(saturation: 0.40),
      ),
      throwsArgumentError,
    );
  });

  WhiteBallSaturationSelection selectAnalysis(
    WhiteBallBufferAnalysis analysis,
  ) {
    return WhiteBallSaturationSelector.select(
      WhiteBallSaturationEvaluation(
        analysis: analysis,
        onset: 104,
        reliable: true,
        speedVariation: 0.0,
      ),
      candidate(0.25, 20.0, reliable: false),
      const WhiteBallCommonVariation(normalVariation: null, lowVariation: null),
    );
  }

  test('19 Required initial speed frames are available', () {
    final result = WhiteBallSaturationSelector.analyze(
      normal: makeAnalysis(),
      low: makeAnalysis(saturation: 0.25),
    );

    expect(result.isConfirmed, isTrue);
    expect(result.movementStartFrame, 104);
    expect(result.hasRequiredInitialSpeedFrames, isTrue);
    expect(result.needsAdditionalFrames, isFalse);
  });

  test('20 Last required frame is missing', () {
    final distances = [0.0, 0.5, 0.5, 0.5, 5.0, 10.0];

    final result = WhiteBallSaturationSelector.analyze(
      normal: makeAnalysis(distances: distances),
      low: makeAnalysis(saturation: 0.25, distances: distances),
    );

    expect(result.isConfirmed, isTrue);
    expect(result.movementStartFrame, 104);
    expect(result.hasRequiredInitialSpeedFrames, isFalse);
    expect(result.needsAdditionalFrames, isTrue);
  });

  test('21 One additional frame completes initial speed', () {
    final distances = [0.0, 0.5, 0.5, 0.5, 5.0, 10.0, 10.0];

    final result = WhiteBallSaturationSelector.analyze(
      normal: makeAnalysis(distances: distances),
      low: makeAnalysis(saturation: 0.25, distances: distances),
    );

    expect(result.isConfirmed, isTrue);
    expect(result.movementStartFrame, 104);
    expect(result.hasRequiredInitialSpeedFrames, isTrue);
    expect(result.needsAdditionalFrames, isFalse);
  });

  test('22 Unconfirmed saturation requires additional frames', () {
    final result = WhiteBallSaturationSelector.analyze(
      normal: makeAnalysis(distances: [0.0, 2.060, 0.5, 0.5, 5.0, 10.0]),
      low: makeAnalysis(
        saturation: 0.25,
        distances: [0.0, 1.800, 0.5, 0.5, 5.0, 10.0],
      ),
    );

    expect(result.normal.reliable, isFalse);
    expect(result.low.reliable, isTrue);
    expect(result.low.speedVariation, isNull);
    expect(result.isConfirmed, isFalse);
    expect(result.reason, 'Insufficient evidence for 0.25');
    expect(result.hasRequiredInitialSpeedFrames, isFalse);
    expect(result.needsAdditionalFrames, isTrue);
  });

  test('23 Invalid required sample requests additional frames', () {
    final result = selectAnalysis(makeAnalysis(invalidIndex: 5));

    expect(result.isConfirmed, isTrue);
    expect(result.hasRequiredInitialSpeedFrames, isFalse);
    expect(result.needsAdditionalFrames, isTrue);
  });

  test('24 Duplicate required sample requests additional frames', () {
    final analysis = makeAnalysis();

    final result = selectAnalysis(
      WhiteBallBufferAnalysis(
        saturation: 0.40,
        samples: [...analysis.samples, analysis.samples[5]],
      ),
    );

    expect(result.isConfirmed, isTrue);
    expect(result.hasRequiredInitialSpeedFrames, isFalse);
    expect(result.needsAdditionalFrames, isTrue);
  });
}
