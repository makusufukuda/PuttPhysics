import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../lib/services/white_ball_initializer.dart';

void main() {
  test('White ball initial circle fitting', () {
    final file = File('test/fixtures/white_ball/frame_0000.png');

    expect(file.existsSync(), isTrue);

    final image = img.decodeImage(file.readAsBytesSync());

    expect(image, isNotNull);

    const expectedX = 509.738;
    const expectedY = 1399.289;
    const expectedRadius = 43.705;

    final stopwatch = Stopwatch()..start();

    final result = WhiteBallInitializer.detect(
      image: image!,
      approximateX: 510,
      approximateY: 1400,
    );

    stopwatch.stop();

    expect(result, isNotNull, reason: 'Initial circle detection failed');

    final circle = result!;

    final dx = circle.centerX - expectedX;
    final dy = circle.centerY - expectedY;

    final centerError = math.sqrt(dx * dx + dy * dy);

    final radiusError = (circle.radius - expectedRadius).abs();

    print('===== WHITE BALL INITIAL FIT =====');

    print('Center X: ${circle.centerX.toStringAsFixed(3)}');
    print('Center Y: ${circle.centerY.toStringAsFixed(3)}');
    print('Radius: ${circle.radius.toStringAsFixed(3)}');
    print('Diameter: ${(circle.radius * 2).toStringAsFixed(3)}');
    print('Center error: ${centerError.toStringAsFixed(3)}px');
    print('Radius error: ${radiusError.toStringAsFixed(3)}px');
    print('Boundary points: ${circle.boundaryPoints}');
    print('Accepted points: ${circle.acceptedPoints}');
    print('Median error: ${circle.medianError.toStringAsFixed(3)}px');
    print(
      'Processing time: '
      '${(stopwatch.elapsedMicroseconds / 1000).toStringAsFixed(3)}ms',
    );

    expect(centerError, lessThanOrEqualTo(1.0));
    expect(radiusError, lessThanOrEqualTo(1.0));
  });
}
