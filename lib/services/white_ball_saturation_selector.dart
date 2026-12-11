import 'dart:math' as math;

import 'white_ball_buffer_analyzer.dart';

class WhiteBallSaturationEvaluation {
  const WhiteBallSaturationEvaluation({
    required this.analysis,
    this.onset,
    this.staticMax,
    this.speedVariation,
    this.directionMax,
    this.reliable = false,
  });

  final WhiteBallBufferAnalysis analysis;

  final int? onset;
  final double? staticMax;
  final double? speedVariation;
  final double? directionMax;
  final bool reliable;

  double get saturation => analysis.saturation;
}

class WhiteBallCommonVariation {
  const WhiteBallCommonVariation({
    this.normalVariation,
    this.lowVariation,
    this.frames = const [],
  });

  final double? normalVariation;
  final double? lowVariation;
  final List<int> frames;
}

class WhiteBallSaturationSelection {
  const WhiteBallSaturationSelection({
    required this.normal,
    required this.low,
    required this.common,
    required this.reason,
    this.selected,
  });

  final WhiteBallSaturationEvaluation normal;
  final WhiteBallSaturationEvaluation low;
  final WhiteBallCommonVariation common;

  final WhiteBallSaturationEvaluation? selected;
  final String reason;

  bool get isConfirmed => selected != null;

  /// Whether the selected analysis contains all three
  /// consecutive samples required for initial ball speed.
  bool get hasRequiredInitialSpeedFrames {
    final evaluation = selected;
    final onset = movementStartFrame;

    if (evaluation == null || onset == null) {
      return false;
    }

    for (var index = onset; index <= onset + 2; index++) {
      final matches = evaluation.analysis.samples
          .where((sample) => sample.frameIndex == index)
          .toList();

      if (matches.length != 1 || !matches.single.isValid) {
        return false;
      }
    }

    return true;
  }

  /// Request additional local frames when the selection
  /// or required initial-speed samples are incomplete.
  bool get needsAdditionalFrames =>
      !isConfirmed || !hasRequiredInitialSpeedFrames;

  double? get selectedSaturation => selected?.saturation;

  int? get movementStartFrame => selected?.onset;

  int? get lastStationaryFrame =>
      movementStartFrame == null ? null : movementStartFrame! - 1;

  int? get putterPreviousFrame =>
      movementStartFrame == null ? null : movementStartFrame! - 2;

  int? get putterCurrentFrame => lastStationaryFrame;
}

class WhiteBallSaturationSelector {
  const WhiteBallSaturationSelector._();

  static const double movementThreshold = 5.0;
  static const double staticLimit = 2.0;
  static const double directionLimit = 15.0;
  static const double speedBad = 50.0;
  static const double speedGood = 30.0;

  static double? variation(List<double> speeds) {
    if (speeds.length < 2) {
      return null;
    }

    final sorted = [...speeds]..sort();

    final middle = sorted.length ~/ 2;

    final median = sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2.0;

    if (median <= 0) {
      return null;
    }

    return (sorted.last - sorted.first) / median * 100.0;
  }

  static double? _dot(WhiteBallBufferedSample a, WhiteBallBufferedSample b) {
    if (a.dx == null || a.dy == null || b.dx == null || b.dy == null) {
      return null;
    }

    return a.dx! * b.dx! + a.dy! * b.dy!;
  }

  static double? _directionChange(
    WhiteBallBufferedSample a,
    WhiteBallBufferedSample b,
  ) {
    final dot = _dot(a, b);

    if (dot == null) {
      return null;
    }

    final lengthA = math.sqrt(a.dx! * a.dx! + a.dy! * a.dy!);

    final lengthB = math.sqrt(b.dx! * b.dx! + b.dy! * b.dy!);

    final denominator = lengthA * lengthB;

    if (denominator <= 0) {
      return null;
    }

    final cosine = (dot / denominator).clamp(-1.0, 1.0);

    return math.acos(cosine) * 180.0 / math.pi;
  }

  static WhiteBallSaturationEvaluation evaluate(
    WhiteBallBufferAnalysis analysis,
  ) {
    final rows = analysis.samples;

    final empty = WhiteBallSaturationEvaluation(analysis: analysis);

    if (analysis.failureReason != null) {
      return empty;
    }

    int? onsetIndex;

    for (var i = 1; i < rows.length - 1; i++) {
      final previous = rows[i - 1];
      final a = rows[i];
      final b = rows[i + 1];

      if (!previous.isValid || !a.isValid || !b.isValid) {
        continue;
      }

      if (a.distancePixels != null &&
          b.distancePixels != null &&
          a.distancePixels! >= movementThreshold &&
          b.distancePixels! >= movementThreshold &&
          (_dot(a, b) ?? 0.0) > 0) {
        onsetIndex = i;
        break;
      }
    }

    if (onsetIndex == null || onsetIndex < 2) {
      return empty;
    }

    // Exclude the first buffered sample's seed displacement.
    // Python V8/V10 did not evaluate this displacement.
    final stationary = rows.sublist(1, onsetIndex);
    final moving = rows.sublist(onsetIndex);

    final staticDistances = stationary
        .map((row) => row.distancePixels)
        .whereType<double>()
        .toList();

    final speeds = moving
        .skip(1)
        .map((row) => row.speedPixelsPerSecond)
        .whereType<double>()
        .toList();

    final angles = <double>[];

    for (var i = 1; i < moving.length; i++) {
      final angle = _directionChange(moving[i - 1], moving[i]);

      if (angle != null) {
        angles.add(angle);
      }
    }

    final staticMax = staticDistances.isEmpty
        ? null
        : staticDistances.reduce(math.max);

    final directionMax = angles.isEmpty ? null : angles.reduce(math.max);

    final speedVariation = variation(speeds);

    final reliable =
        analysis.isComplete &&
        staticMax != null &&
        staticMax <= staticLimit &&
        directionMax != null &&
        directionMax <= directionLimit &&
        moving.every(
          (row) =>
              row.distancePixels != null &&
              row.distancePixels! >= movementThreshold,
        );

    return WhiteBallSaturationEvaluation(
      analysis: analysis,
      onset: rows[onsetIndex].frameIndex,
      staticMax: staticMax,
      speedVariation: speedVariation,
      directionMax: directionMax,
      reliable: reliable,
    );
  }

  static WhiteBallCommonVariation commonVariation(
    WhiteBallSaturationEvaluation a,
    WhiteBallSaturationEvaluation b,
  ) {
    if (a.onset == null || b.onset == null) {
      return const WhiteBallCommonVariation();
    }

    final start = math.max(a.onset!, b.onset!) + 1;

    Map<int, double> speeds(WhiteBallSaturationEvaluation result) {
      return {
        for (final row in result.analysis.samples)
          if (row.frameIndex >= start &&
              row.isValid &&
              row.speedPixelsPerSecond != null)
            row.frameIndex: row.speedPixelsPerSecond!,
      };
    }

    final sa = speeds(a);
    final sb = speeds(b);

    final frames = sa.keys.where(sb.containsKey).toList()..sort();

    return WhiteBallCommonVariation(
      normalVariation: variation(frames.map((f) => sa[f]!).toList()),
      lowVariation: variation(frames.map((f) => sb[f]!).toList()),
      frames: List.unmodifiable(frames),
    );
  }

  static WhiteBallSaturationSelection select(
    WhiteBallSaturationEvaluation a,
    WhiteBallSaturationEvaluation b,
    WhiteBallCommonVariation common,
  ) {
    final va = a.speedVariation;
    final vb = b.speedVariation;

    final ca = common.normalVariation;
    final cb = common.lowVariation;

    WhiteBallSaturationSelection result(
      WhiteBallSaturationEvaluation? selected,
      String reason,
    ) {
      return WhiteBallSaturationSelection(
        normal: a,
        low: b,
        common: common,
        selected: selected,
        reason: reason,
      );
    }

    if (!a.reliable && !b.reliable) {
      return result(null, 'Both candidates unreliable');
    }

    if (a.reliable && !b.reliable) {
      if (va == null || va <= speedBad) {
        return result(a, 'Only 0.40 passed basic checks');
      }

      return result(null, '0.40 speed variation too high');
    }

    if (b.reliable && !a.reliable) {
      if (vb != null && vb <= speedGood) {
        return result(b, 'Only 0.25 passed with stable speed');
      }

      return result(null, 'Insufficient evidence for 0.25');
    }

    if (va != null && va > speedBad) {
      if (vb != null &&
          vb <= speedGood &&
          ca != null &&
          cb != null &&
          ca > speedBad &&
          cb <= speedGood) {
        return result(b, '0.25 clearly improves speed stability');
      }

      return result(null, 'Speed instability unresolved');
    }

    if (a.onset != b.onset) {
      return result(null, 'Movement onset disagreement');
    }

    return result(a, 'Prefer normal saturation 0.40');
  }

  static WhiteBallSaturationSelection analyze({
    required WhiteBallBufferAnalysis normal,
    required WhiteBallBufferAnalysis low,
  }) {
    if (normal.saturation != 0.40 || low.saturation != 0.25) {
      throw ArgumentError('Expected normal=0.40 and low=0.25.');
    }

    final a = evaluate(normal);
    final b = evaluate(low);

    final common = commonVariation(a, b);

    return select(a, b, common);
  }
}
