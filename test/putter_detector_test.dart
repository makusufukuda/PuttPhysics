import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:putt_physics_v1/services/putter_detector.dart';

void main() {
  group('PutterDetector diagnostics', () {
    late img.Image image;

    setUp(() {
      image = img.Image(width: 300, height: 200);
    });

    void addMarker(int x, int y, int width, int height) {
      for (var py = y; py < y + height; py++) {
        for (var px = x; px < x + width; px++) {
          image.setPixelRgb(px, py, 255, 0, 150);
        }
      }
    }

    void verify({
      required int pixels,
      required int extracted,
      required int eligible,
      required int pairs,
      required PutterDetectionFailure? failure,
    }) {
      final result = PutterDetector.detectDecodedDetailed(image);

      expect(result.pinkPixelCount, pixels);
      expect(result.extractedBlobCount, extracted);
      expect(result.eligibleBlobCount, eligible);
      expect(result.pairCount, pairs);
      expect(result.candidates.length, pairs);
      expect(result.failure, failure);
      expect(result.isValid, pairs > 0);
    }

    test('Reports no pink pixels', () {
      verify(
        pixels: 0,
        extracted: 0,
        eligible: 0,
        pairs: 0,
        failure: PutterDetectionFailure.noPinkPixels,
      );
    });

    test('Reports no extracted blobs', () {
      addMarker(80, 120, 5, 5);

      verify(
        pixels: 25,
        extracted: 0,
        eligible: 0,
        pairs: 0,
        failure: PutterDetectionFailure.noExtractedBlobs,
      );
    });

    test('Reports rejected blob shape', () {
      addMarker(80, 120, 10, 12);

      verify(
        pixels: 120,
        extracted: 1,
        eligible: 0,
        pairs: 0,
        failure: PutterDetectionFailure.insufficientEligibleBlobs,
      );
    });

    test('Reports only one eligible blob', () {
      addMarker(80, 120, 20, 12);

      verify(
        pixels: 240,
        extracted: 1,
        eligible: 1,
        pairs: 0,
        failure: PutterDetectionFailure.insufficientEligibleBlobs,
      );
    });

    test('Reports no valid marker pairs', () {
      addMarker(80, 60, 20, 12);
      addMarker(140, 120, 20, 12);

      verify(
        pixels: 480,
        extracted: 2,
        eligible: 2,
        pairs: 0,
        failure: PutterDetectionFailure.noValidPairs,
      );
    });

    test('Reports successful marker pair diagnostics', () {
      addMarker(80, 120, 20, 12);
      addMarker(140, 120, 20, 12);

      verify(pixels: 480, extracted: 2, eligible: 2, pairs: 1, failure: null);

      final detailed = PutterDetector.detectDecodedDetailed(image);
      final legacy = PutterDetector.detectDecoded(image);

      expect(legacy, hasLength(1));
      expect(detailed.candidates.single.centerX, legacy.single.centerX);
      expect(detailed.candidates.single.centerY, legacy.single.centerY);
      expect(detailed.candidates.single.confidence, legacy.single.confidence);
    });
  });

  group('PutterDetector ROI', () {
    late img.Image image;

    setUp(() {
      image = img.Image(width: 300, height: 200);

      // Two pink markers, each 20 x 12 pixels.
      for (var y = 120; y < 132; y++) {
        for (var x = 80; x < 100; x++) {
          image.setPixelRgb(x, y, 255, 0, 150);
        }
        for (var x = 140; x < 160; x++) {
          image.setPixelRgb(x, y, 255, 0, 150);
        }
      }
    });

    test('detects markers without ROI', () {
      final candidates = PutterDetector.detectDecoded(image);

      expect(candidates, hasLength(1));
      expect(candidates.single.centerX, closeTo(119.5, 0.001));
      expect(candidates.single.centerY, closeTo(125.5, 0.001));
    });

    test('detects markers inside ROI with original coordinates', () {
      final candidates = PutterDetector.detectDecoded(
        image,
        minX: 60,
        minY: 100,
        maxX: 180,
        maxY: 150,
      );

      expect(candidates, hasLength(1));
      expect(candidates.single.centerX, closeTo(119.5, 0.001));
      expect(candidates.single.centerY, closeTo(125.5, 0.001));
    });

    test('excludes markers outside ROI', () {
      final candidates = PutterDetector.detectDecoded(
        image,
        minY: 0,
        maxY: 100,
      );

      expect(candidates, isEmpty);
    });
  });
}
