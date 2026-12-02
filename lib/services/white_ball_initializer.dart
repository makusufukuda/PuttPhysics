import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class WhiteBallInitialResult {
  const WhiteBallInitialResult({
    required this.centerX,
    required this.centerY,
    required this.radius,
    required this.boundaryPoints,
    required this.acceptedPoints,
    required this.medianError,
  });

  final double centerX;
  final double centerY;
  final double radius;
  final int boundaryPoints;
  final int acceptedPoints;
  final double medianError;
}

class WhiteBallInitializer {
  const WhiteBallInitializer._();

  static const int roiSize = 200;

  static WhiteBallInitialResult? detect({
    required img.Image image,
    required double approximateX,
    required double approximateY,
  }) {
    if (!approximateX.isFinite || !approximateY.isFinite) {
      return null;
    }

    const n = roiSize;
    final ox = approximateX.round() - n ~/ 2;
    final oy = approximateY.round() - n ~/ 2;

    final raw = Uint8List(n * n);
    final mask = Uint8List(n * n);

    // 1. 白色領域抽出
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final gx = ox + x;
        final gy = oy + y;

        if (gx < 0 || gx >= image.width || gy < 0 || gy >= image.height) {
          continue;
        }

        final pixel = image.getPixel(gx, gy);

        final r = pixel.r.toDouble() / 255;
        final g = pixel.g.toDouble() / 255;
        final b = pixel.b.toDouble() / 255;

        final maximum = math.max(r, math.max(g, b));
        final minimum = math.min(r, math.min(g, b));

        final saturation = maximum == 0 ? 0.0 : (maximum - minimum) / maximum;

        if (saturation <= 0.40 && maximum >= 0.65) {
          raw[y * n + x] = 1;
        }
      }
    }

    // 2. 3x3メディアンフィルター
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        var count = 0;

        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final xx = (x + dx).clamp(0, n - 1);
            final yy = (y + dy).clamp(0, n - 1);
            count += raw[yy * n + xx];
          }
        }

        mask[y * n + x] = count >= 5 ? 1 : 0;
      }
    }

    // 3. 最大の連結白色領域を抽出
    final visited = Uint8List(n * n);
    List<int> largest = [];

    for (var i = 0; i < mask.length; i++) {
      if (mask[i] == 0 || visited[i] != 0) continue;

      final queue = <int>[i];
      visited[i] = 1;

      for (var head = 0; head < queue.length; head++) {
        final index = queue[head];
        final x = index % n;
        final y = index ~/ n;

        void add(int xx, int yy) {
          if (xx < 0 || xx >= n || yy < 0 || yy >= n) return;

          final next = yy * n + xx;

          if (mask[next] == 0 || visited[next] != 0) return;

          visited[next] = 1;
          queue.add(next);
        }

        add(x - 1, y);
        add(x + 1, y);
        add(x, y - 1);
        add(x, y + 1);
      }

      if (queue.length > largest.length) {
        largest = queue;
      }
    }

    if (largest.length < 100) return null;

    // 4. 円周候補点の抽出
    final points = <math.Point<double>>[];

    for (final index in largest) {
      final x = index % n;
      final y = index ~/ n;

      if (x == 0 || x == n - 1 || y == 0 || y == n - 1) {
        continue;
      }

      if (mask[index - 1] == 0 ||
          mask[index + 1] == 0 ||
          mask[index - n] == 0 ||
          mask[index + n] == 0) {
        points.add(math.Point(x.toDouble(), y.toDouble()));
      }
    }

    if (points.length < 40) return null;

    // 5. 最小二乗円フィッティング
    var accepted = points;
    var cx = 0.0;
    var cy = 0.0;
    var radius = 0.0;

    for (var iteration = 0; iteration < 4; iteration++) {
      if (accepted.length < 40) return null;

      final count = accepted.length;

      final mx = accepted.fold<double>(0, (s, p) => s + p.x) / count;
      final my = accepted.fold<double>(0, (s, p) => s + p.y) / count;

      var suu = 0.0;
      var svv = 0.0;
      var suv = 0.0;
      var suz = 0.0;
      var svz = 0.0;

      for (final p in accepted) {
        final u = p.x - mx;
        final v = p.y - my;
        final z = u * u + v * v;

        suu += u * u;
        svv += v * v;
        suv += u * v;
        suz += u * z;
        svz += v * z;
      }

      final determinant = suu * svv - suv * suv;

      if (determinant.abs() < 1e-9) return null;

      final uc = (suz * svv - svz * suv) / (2 * determinant);
      final vc = (svz * suu - suz * suv) / (2 * determinant);

      cx = mx + uc;
      cy = my + vc;

      radius = math.sqrt(uc * uc + vc * vc + (suu + svv) / count);

      if (!radius.isFinite || radius <= 0) return null;

      if (iteration < 3) {
        final tolerance = [5.0, 3.0, 2.0][iteration];

        accepted = points.where((p) {
          final dx = p.x - cx;
          final dy = p.y - cy;
          final distance = math.sqrt(dx * dx + dy * dy);

          return (distance - radius).abs() <= tolerance;
        }).toList();
      }
    }

    if (radius < 10 || radius > 90) return null;

    if ((cx - (approximateX - ox)).abs() > 40 ||
        (cy - (approximateY - oy)).abs() > 40) {
      return null;
    }

    final errors = accepted.map((p) {
      final dx = p.x - cx;
      final dy = p.y - cy;

      return (math.sqrt(dx * dx + dy * dy) - radius).abs();
    }).toList()..sort();

    final middle = errors.length ~/ 2;

    final medianError = errors.length.isOdd
        ? errors[middle]
        : (errors[middle - 1] + errors[middle]) / 2;

    return WhiteBallInitialResult(
      centerX: cx + ox,
      centerY: cy + oy,
      radius: radius,
      boundaryPoints: points.length,
      acceptedPoints: accepted.length,
      medianError: medianError,
    );
  }
}
