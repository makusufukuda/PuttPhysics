import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:putt_physics_v1/services/color_scanner.dart';
import 'package:putt_physics_v1/services/blob_analyzer.dart';

void main() {
  test('ColorScanner detects yellow and red pixels', () {
    final image = img.Image(width: 3, height: 1);

    image.setPixelRgb(0, 0, 255, 255, 0);
    image.setPixelRgb(1, 0, 255, 0, 0);
    image.setPixelRgb(2, 0, 0, 0, 255);

    final result = ColorScanner.scan(image);

    expect(result.totalPixels, 3);
    expect(result.yellowPixels, 1);
    expect(result.redPixels, 1);
    expect(result.targetColorPixels, 2);

    expect(result.yellowMask.pixels, [true, false, false]);
    expect(result.redMask.pixels, [false, true, false]);
    expect(result.mask.pixels, [true, true, false]);
  });

  test('ColorScanner limits detection to ROI', () {
    final image = img.Image(width: 4, height: 2);

    image.setPixelRgb(0, 0, 255, 0, 0);
    image.setPixelRgb(1, 0, 255, 255, 0);
    image.setPixelRgb(2, 0, 255, 0, 0);
    image.setPixelRgb(3, 1, 255, 255, 0);

    final result = ColorScanner.scan(
      image,
      minX: 1,
      minY: 0,
      maxX: 3,
      maxY: 1,
    );

    expect(result.totalPixels, 8);
    expect(result.redPixels, 1);
    expect(result.yellowPixels, 1);
    expect(result.targetColorPixels, 2);

    expect(result.mask.getPixel(0, 0), false);
    expect(result.yellowMask.getPixel(1, 0), true);
    expect(result.redMask.getPixel(2, 0), true);
    expect(result.mask.getPixel(3, 1), false);
  });


  test('ROI crop preserves original blob coordinates', () {
    final fullImage = img.Image(width: 10, height: 10);
    fullImage.setPixelRgb(5, 6, 255, 0, 0);

    final fullScan = ColorScanner.scanRoi(
      fullImage,
      minX: 3,
      minY: 4,
      maxX: 8,
      maxY: 9,
    );

    final croppedImage = img.Image(width: 5, height: 5);
    croppedImage.setPixelRgb(2, 2, 255, 0, 0);

    final croppedScan = ColorScanner.scanRoi(
      croppedImage,
      minX: 0,
      minY: 0,
      maxX: 5,
      maxY: 5,
      originX: 3,
      originY: 4,
      originalTotalPixels: 100,
    );

    expect(croppedScan.redPixels, fullScan.redPixels);
    expect(croppedScan.totalPixels, fullScan.totalPixels);
    expect(croppedScan.redMask.originX, 3);
    expect(croppedScan.redMask.originY, 4);
    expect(croppedScan.redMask.getPixel(5, 6), true);
    expect(croppedScan.redMask.getPixel(2, 2), false);

    final fullBlobs = BlobAnalyzer.extractThreeRoiMasks(
      combinedMask: fullScan.mask,
      yellowMask: fullScan.yellowMask,
      redMask: fullScan.redMask,
    );

    final croppedBlobs = BlobAnalyzer.extractThreeRoiMasks(
      combinedMask: croppedScan.mask,
      yellowMask: croppedScan.yellowMask,
      redMask: croppedScan.redMask,
    );

    expect(fullBlobs.$3.length, 1);
    expect(croppedBlobs.$3.length, 1);

    expect(croppedBlobs.$3.single.centroidX,
        fullBlobs.$3.single.centroidX);
    expect(croppedBlobs.$3.single.centroidY,
        fullBlobs.$3.single.centroidY);
    expect(croppedBlobs.$3.single.centroidX, 5);
    expect(croppedBlobs.$3.single.centroidY, 6);
  });

}
