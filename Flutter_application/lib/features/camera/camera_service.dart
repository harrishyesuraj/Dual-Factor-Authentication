import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

enum LensFacing { front, back, external, unknown }

class CameraInfo {
  const CameraInfo({required this.name, required this.lensFacing});
  final String name;
  final LensFacing lensFacing;
  @override
  String toString() => '$name (${lensFacing.name})';
}

class CameraFailure implements Exception {
  const CameraFailure(this.message);
  final String message;
  @override
  String toString() => 'CameraFailure: $message';
}

/// Camera access behind an interface so the flow controller and tests
/// never touch the camera plugin directly. Desktop platforms are
/// served by camera_desktop implementing the same camera_* interfaces.
abstract interface class CameraService {
  Future<List<CameraInfo>> listCameras();

  /// [cameraName] null => front camera if present, else first camera.
  Future<void> initialize(String? cameraName);

  /// True when the preview is shown mirrored (selfie view). The face
  /// screen derives its direction arrow from this.
  bool get previewIsMirrored;

  Widget previewWidget();

  /// Captures one frame and returns its bytes. The plugin's temp file
  /// is deleted immediately after reading; nothing is saved elsewhere.
  Future<Uint8List> takePicture();

  Future<void> dispose();
}

/// Exact failure message after capture retries are exhausted (e.g. the
/// camera is held by another app on desktop).
const cameraNotReadyMessage =
    'The camera is not ready. Close other apps that use the camera '
    '(for example the Windows Camera app) and try again.';

/// Retries [attempt] up to 5 times, waiting [delay] between attempts.
/// Throws [CameraFailure] with [cameraNotReadyMessage] when exhausted.
/// Testable without a real camera via injected attempt/delay.
Future<Uint8List> takePictureWithRetry(
  Future<Uint8List> Function() attempt,
  Future<void> Function(Duration) delay, {
  int maxAttempts = 5,
  Duration retryDelay = const Duration(milliseconds: 300),
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    try {
      return await attempt();
    } catch (_) {
      if (i < maxAttempts - 1) {
        await delay(retryDelay);
      }
    }
  }
  throw CameraFailure(cameraNotReadyMessage);
}

LensFacing _mapLens(CameraLensDirection d) => switch (d) {
      CameraLensDirection.front => LensFacing.front,
      CameraLensDirection.back => LensFacing.back,
      CameraLensDirection.external => LensFacing.external,
    };

class CameraServiceImpl implements CameraService {
  CameraServiceImpl({
    Future<void> Function(Duration)? delay,
    this.warmUpDelay = const Duration(milliseconds: 300),
  }) : _delay = delay ?? Future<void>.delayed;

  /// Warm-up wait after initialize(); the first frame in that window
  /// is discarded because desktop cameras often return a `no_frame`
  /// error / blank frame immediately after startup.
  final Duration warmUpDelay;
  final Future<void> Function(Duration) _delay;

  CameraController? _controller;
  List<CameraDescription> _descriptions = const [];

  @override
  Future<List<CameraInfo>> listCameras() async {
    try {
      _descriptions = await availableCameras();
    } on CameraException catch (e) {
      throw CameraFailure(_messageFor(e));
    }
    return [
      for (final d in _descriptions)
        CameraInfo(name: d.name, lensFacing: _mapLens(d.lensDirection)),
    ];
  }

  @override
  Future<void> initialize(String? cameraName) async {
    await dispose();
    if (_descriptions.isEmpty) {
      await listCameras();
    }
    if (_descriptions.isEmpty) {
      throw const CameraFailure(
          'No camera found on this device. Connect a camera or check Settings.');
    }
    CameraDescription? selected;
    if (cameraName != null) {
      for (final d in _descriptions) {
        if (d.name == cameraName) selected = d;
      }
    }
    selected ??= _descriptions.firstWhere(
      (d) => d.lensDirection == CameraLensDirection.front,
      orElse: () => _descriptions.first,
    );
    final controller = CameraController(
      selected,
      ResolutionPreset.high,
      enableAudio: false,
    );
    try {
      await controller.initialize();
    } on CameraException catch (e) {
      await controller.dispose();
      throw CameraFailure(_messageFor(e));
    }
    _controller = controller;
    // Desktop warm-up: wait, then discard one frame so the first real
    // capture is not a startup `no_frame`. Best-effort: if the probe
    // capture fails, takePicture()'s retry handles readiness.
    try {
      await _delay(warmUpDelay);
      await _takePictureOnce();
    } catch (_) {
      // Ignore: real captures retry (see takePictureWithRetry).
    }
  }

  @override
  bool get previewIsMirrored {
    final c = _controller;
    if (c == null) return false;
    // Preview is always mirrored for front cameras: on Android/iOS by
    // the Transform below, on desktop by camera_desktop itself
    // (native mirror on Linux/macOS, built-in Transform on Windows).
    return c.description.lensDirection == CameraLensDirection.front;
  }

  @override
  Widget previewWidget() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final preview = CameraPreview(c);
    final isDesktop = defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
    if (previewIsMirrored && !isDesktop) {
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(-1, 1, 1),
        child: preview,
      );
    }
    return preview;
  }

  @override
  Future<Uint8List> takePicture() => takePictureWithRetry(
        _takePictureOnce,
        _delay,
      );

  Future<Uint8List> _takePictureOnce() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      throw const CameraFailure('Camera is not ready. Please retry.');
    }
    try {
      final shot = await c.takePicture();
      try {
        return await shot.readAsBytes();
      } finally {
        try {
          await File(shot.path).delete();
        } catch (_) {
          // Best effort: temp file cleanup must not fail the capture.
        }
      }
    } on CameraException catch (e) {
      throw CameraFailure(_messageFor(e));
    }
  }

  @override
  Future<void> dispose() async {
    final c = _controller;
    _controller = null;
    await c?.dispose();
  }

  String _messageFor(CameraException e) {
    switch (e.code) {
      case 'CameraAccessDenied':
        return 'Camera permission denied. Allow camera access to continue.';
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return 'Camera permission is permanently denied. '
            'Enable it in your device Settings, then retry.';
      default:
        return 'Camera error (${e.code}). Close other apps using the '
            'camera, then retry.';
    }
  }
}
