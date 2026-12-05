import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:putt_physics_v1/services/white_ball_buffer_analyzer.dart';
import 'package:putt_physics_v1/services/white_ball_saturation_selector.dart';

void main() {
  WhiteBallSaturationEvaluation candidate(
    double saturation, {
    bool reliable = true,
    int? onset = 360,
    double? variation = 20.0,
  }) {
    return WhiteBallSaturationEvaluation(
      analysis: WhiteBallBufferAnalysis(
        saturation: saturation,
        samples: const [],
      ),
      reliable: reliable,
      onset: onset,
      speedVariation: variation,
    );
  }

  void checkSelection(
    WhiteBallSaturationEvaluation a,
    WhiteBallSaturationEvaluation b,
    double? ca,
    double? cb,
    double? expected,
    String expectedReason,
  ) {
    final result = WhiteBallSaturationSelector.select(
      a,
      b,
      WhiteBallCommonVariation(normalVariation: ca, lowVariation: cb),
    );

    debugPrint(
      'Expected=$expected '
      'Actual=${result.selectedSaturation} '
      'Reason=${result.reason}',
    );

    expect(result.selectedSaturation, expected);
    expect(result.reason, expectedReason);
    expect(result.isConfirmed, expected != null);

    if (expected == null) {
      expect(result.selected, isNull);
      expect(result.movementStartFrame, isNull);
      expect(result.lastStationaryFrame, isNull);
      expect(result.putterPreviousFrame, isNull);
      expect(result.putterCurrentFrame, isNull);
    } else {
      final selected = expected == 0.40 ? a : b;
      final onset = selected.onset!;

      expect(result.selected, same(selected));
      expect(result.movementStartFrame, onset);
      expect(result.lastStationaryFrame, onset - 1);
      expect(result.putterPreviousFrame, onset - 2);
      expect(result.putterCurrentFrame, onset - 1);
    }
  }

  test('01 Both normal', () {
    checkSelection(
      candidate(0.40),
      candidate(0.25),
      20.0,
      20.0,
      0.40,
      'Prefer normal saturation 0.40',
    );
  });

  test('02 Lower saturation improves', () {
    checkSelection(
      candidate(0.40, onset: 725, variation: 159.202),
      candidate(0.25, onset: 726, variation: 21.988),
      62.407,
      21.988,
      0.25,
      '0.25 clearly improves speed stability',
    );
  });

  test('03 Only 0.25 reliable', () {
    checkSelection(
      candidate(0.40, reliable: false),
      candidate(0.25),
      null,
      null,
      0.25,
      'Only 0.25 passed with stable speed',
    );
  });

  test('04 Only 0.40 reliable', () {
    checkSelection(
      candidate(0.40),
      candidate(0.25, reliable: false),
      null,
      null,
      0.40,
      'Only 0.40 passed basic checks',
    );
  });

  test('05 Both failed', () {
    checkSelection(
      candidate(0.40, reliable: false),
      candidate(0.25, reliable: false),
      null,
      null,
      null,
      'Both candidates unreliable',
    );
  });

  test('06 Stationary', () {
    checkSelection(
      candidate(0.40, reliable: false, onset: null, variation: null),
      candidate(0.25, reliable: false, onset: null, variation: null),
      null,
      null,
      null,
      'Both candidates unreliable',
    );
  });

  test('07 Onset disagreement', () {
    checkSelection(
      candidate(0.40, onset: 725),
      candidate(0.25, onset: 726),
      20.0,
      20.0,
      null,
      'Movement onset disagreement',
    );
  });

  test('08 Both unstable', () {
    checkSelection(
      candidate(0.40, variation: 80.0),
      candidate(0.25, variation: 70.0),
      80.0,
      70.0,
      null,
      'Speed instability unresolved',
    );
  });

  test('09 Insufficient speed samples', () {
    checkSelection(
      candidate(0.40, variation: null),
      candidate(0.25, variation: null),
      null,
      null,
      0.40,
      'Prefer normal saturation 0.40',
    );
  });

  test('10 Common interval not improved', () {
    checkSelection(
      candidate(0.40, variation: 80.0),
      candidate(0.25, variation: 20.0),
      25.0,
      20.0,
      null,
      'Speed instability unresolved',
    );
  });
}
