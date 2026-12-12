import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/camera/frame_processor.dart';
import 'package:image/image.dart' as img;

/// Left half red, right half blue: horizontally asymmetric.
Uint8List _asymmetricPng(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (x < width ~/ 2) {
        img.drawPixel(image, x, y, img.ColorRgb8(255, 0, 0));
      } else {
        img.drawPixel(image, x, y, img.ColorRgb8(0, 0, 255));
      }
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

img.Image _decode(Uint8List bytes) => img.decodeImage(bytes)!;

bool _isRed(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return p.r > 200 && p.b < 80;
}

bool _isBlue(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return p.b > 200 && p.r < 80;
}

void main() {
  test('output is JPEG (magic bytes) and width is capped at 960', () {
    final input = _asymmetricPng(1200, 100);
    final out = processFrame(input, flip: false);
    expect(out[0], 0xFF);
    expect(out[1], 0xD8);
    expect(out[2], 0xFF);
    final decoded = _decode(out);
    expect(decoded.width, 960);
    expect(decoded.height, 80);
    final info = probeProcessedFrame(out);
    expect(info.isJpeg, isTrue);
    expect(info.width, 960);
    expect(info.byteSize, out.length);
  });

  test('no flip keeps red on the left and blue on the right', () {
    final out = processFrame(_asymmetricPng(200, 50), flip: false);
    final decoded = _decode(out);
    expect(decoded.width, 200);
    expect(_isRed(decoded, 10, 25), isTrue);
    expect(_isBlue(decoded, 190, 25), isTrue);
  });

  test('optional flip swaps the halves', () {
    final out = processFrame(_asymmetricPng(200, 50), flip: true);
    final decoded = _decode(out);
    expect(_isBlue(decoded, 10, 25), isTrue);
    expect(_isRed(decoded, 190, 25), isTrue);
  });

  test('undecodable input throws FormatException', () {
    expect(
      () => processFrame(Uint8List.fromList([1, 2, 3]), flip: false),
      throwsFormatException,
    );
  });
}
