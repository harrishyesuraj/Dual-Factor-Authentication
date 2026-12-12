import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Frame processing constants.
class FrameProcessing {
  static const maxWidth = 960;
  static const jpegQuality = 85;
}

/// Decodes one captured frame, bakes EXIF orientation, optionally
/// flips horizontally, caps width at 960px and re-encodes as JPEG
/// quality 85. Throws [FormatException] on undecodable input.
Uint8List processFrame(Uint8List bytes, {required bool flip}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    // The image package's decoder probing can throw RangeError etc. on
    // garbage input; normalize to FormatException for callers.
    throw const FormatException('Captured frame is not a valid image');
  }
  if (decoded == null) {
    throw const FormatException('Captured frame is not a valid image');
  }
  var image = img.bakeOrientation(decoded);
  if (flip) {
    image = img.flipHorizontal(image);
  }
  if (image.width > FrameProcessing.maxWidth) {
    image =
        img.copyResize(image, width: FrameProcessing.maxWidth);
  }
  return Uint8List.fromList(
    img.encodeJpg(image, quality: FrameProcessing.jpegQuality),
  );
}

class FrameBatchRequest {
  const FrameBatchRequest(this.frames, this.flip);
  final List<Uint8List> frames;
  final bool flip;
}

/// Top-level entry point for `compute` isolates.
List<Uint8List> processFramesBatch(FrameBatchRequest request) => [
      for (final frame in request.frames)
        processFrame(frame, flip: request.flip),
    ];

typedef FrameProcessor = Future<List<Uint8List>> Function(
    List<Uint8List> frames, bool flip);

Future<List<Uint8List>> processFramesDefault(
  List<Uint8List> frames,
  bool flip,
) =>
    compute(processFramesBatch, FrameBatchRequest(frames, flip));

class ProcessedFrameInfo {
  const ProcessedFrameInfo({
    required this.width,
    required this.height,
    required this.byteSize,
    required this.isJpeg,
  });
  final int width;
  final int height;
  final int byteSize;
  final bool isJpeg;
}

/// Validates a processed JPEG and reports its dimensions. Used by the
/// developer-tools screen; bytes stay in memory only.
ProcessedFrameInfo probeProcessedFrame(Uint8List bytes) {
  final hasMagic = bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    decoded = null;
  }
  return ProcessedFrameInfo(
    width: decoded?.width ?? 0,
    height: decoded?.height ?? 0,
    byteSize: bytes.length,
    isJpeg: hasMagic && decoded != null,
  );
}
