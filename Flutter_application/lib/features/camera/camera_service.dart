import 'dart:async';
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

/// Lifecycle of the single shared camera (see [CameraServiceImpl]).
enum CameraLifecycleState {
  uninitialized,
  initializing,
  ready,
  failed,
  disposing,
}

/// Sensor warm-up wait right after `controller.initialize()` before
/// the first capture/probe frame (cold-start UVC webcams).
const cameraWarmUpDelay = Duration(milliseconds: 500);

/// Delay between capture retries when a frame fails (e.g. `no_frame`).
const cameraCaptureRetryDelay = Duration(milliseconds: 200);

/// Total capture attempts (initial try + retries) per [takePicture].
const cameraCaptureMaxAttempts = 3;

/// Camera access behind an interface so the flow controller and tests
/// never touch the camera plugin directly. Desktop platforms are
/// served by camera_desktop implementing the same camera_* interfaces.
///
/// The production implementation ([CameraServiceImpl]) is a
/// centralized, serialized owner: the app wires ONE instance via
/// `cameraServiceProvider`, so at most one `CameraController` can be
/// initialized/active at any moment across the operator flow, admin
/// face enrollment and developer tools. All initialize/dispose/capture
/// operations are serialized through an async mutex.
abstract interface class CameraService {
  Future<List<CameraInfo>> listCameras();

  /// Starts the single shared camera (reusing the already-active
  /// controller when it is ready for the same camera).
  /// [cameraName] null => front camera if present, else first camera.
  /// [owner] is a diagnostic label for the acquiring feature.
  Future<void> initialize(String? cameraName, {String owner = 'app'});

  /// Current lifecycle state of the shared camera.
  CameraLifecycleState get lifecycleState;

  /// True only once the preview controller is initialized AND the
  /// first (warm-up/probe) frame has been captured successfully.
  bool get isPreviewReady;

  /// Initialization failure message when [lifecycleState] is failed.
  String? get initializationErrorMessage;

  /// Feature label that currently owns the camera, if any.
  String? get activeOwner;

  /// True when the preview is shown mirrored (selfie view). The face
  /// screen derives its direction arrow from this.
  bool get previewIsMirrored;

  /// Preview widget that never renders a black [CameraPreview] box:
  /// a spinner while starting/not-ready, an error + optional retry
  /// state on failure, and the preview only when ready.
  Widget previewWidget({VoidCallback? onRetry});

  /// Captures one frame from the already-initialized preview
  /// controller and returns its bytes (with retry). The plugin's
  /// temp file is deleted immediately after reading; nothing is
  /// saved elsewhere.
  Future<Uint8List> takePicture();

  /// Fully disposes the shared controller (idempotent).
  Future<void> dispose();
}

/// FIFO async mutex serializing camera operations so initialize,
/// capture and dispose can never interleave on Windows/desktop.
class AsyncMutex {
  Future<void> _tail = Future<void>.value();
  int _running = 0;

  bool get isLocked => _running > 0;

  Future<T> run<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    _running++;
    try {
      return await operation();
    } finally {
      _running--;
      release.complete();
    }
  }
}

/// Exact failure message after capture retries are exhausted (e.g. the
/// camera is held by another app on desktop).
const cameraNotReadyMessage =
    'The camera is not ready. Close other apps that use the camera '
    '(for example the Windows Camera app) and try again.';

/// Retries [attempt] up to [maxAttempts] total times (default 3),
/// waiting [retryDelay] (default 200 ms) between attempts — e.g. when
/// a cold-start UVC webcam returns `no_frame`. Throws [CameraFailure]
/// with [cameraNotReadyMessage] when exhausted. Testable without a
/// real camera via injected attempt/delay.
Future<Uint8List> takePictureWithRetry(
  Future<Uint8List> Function() attempt,
  Future<void> Function(Duration) delay, {
  int maxAttempts = cameraCaptureMaxAttempts,
  Duration retryDelay = cameraCaptureRetryDelay,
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

/// Centralized camera manager/owner for the whole app.
///
/// Serializes every lifecycle operation through [_mutex] and keeps at
/// most one live [CameraController] ([_controller]): [initialize]
/// always fully disposes any previous controller first (unless the
/// active controller is already ready for the same camera, in which
/// case it is reused for capture from the preview), and [dispose] is
/// idempotent so route pops/cancels/exceptions can call it freely.
class CameraServiceImpl implements CameraService {
  CameraServiceImpl({
    Future<void> Function(Duration)? delay,
    this.warmUpDelay = cameraWarmUpDelay,
  }) : _delay = delay ?? Future<void>.delayed;

  /// Warm-up wait after initialize(); then one probe frame is
  /// captured (with retry) and discarded so the first real capture
  /// is not a startup `no_frame` and the preview is not black.
  final Duration warmUpDelay;
  final Future<void> Function(Duration) _delay;

  final AsyncMutex _mutex = AsyncMutex();
  CameraController? _controller;
  List<CameraDescription> _descriptions = const [];
  CameraLifecycleState _state = CameraLifecycleState.uninitialized;
  String? _initErrorMessage;
  bool _previewReady = false;
  String? _activeCameraName;
  String? _owner;

  @override
  CameraLifecycleState get lifecycleState => _state;

  @override
  bool get isPreviewReady => _previewReady;

  @override
  String? get initializationErrorMessage => _initErrorMessage;

  @override
  String? get activeOwner => _owner;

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
  Future<void> initialize(String? cameraName, {String owner = 'app'}) =>
      _mutex.run(() => _initializeLocked(cameraName, owner));

  Future<void> _initializeLocked(String? cameraName, String owner) async {
    // Reuse the already-active preview controller: never open a
    // second controller while one is ready for the same camera.
    final existing = _controller;
    if (existing != null &&
        existing.value.isInitialized &&
        _previewReady &&
        (cameraName == null || cameraName == _activeCameraName)) {
      _owner = owner;
      _state = CameraLifecycleState.ready;
      return;
    }
    // Guaranteed disposal of any previous controller before creating
    // a new one (serialized, so the webcam is never self-locked).
    await _disposeLocked();
    _state = CameraLifecycleState.initializing;
    _initErrorMessage = null;
    _previewReady = false;
    _owner = owner;
    try {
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
      _activeCameraName = selected.name;
      _state = CameraLifecycleState.ready;
      // Sensor warm-up: wait, then capture (and discard) a probe
      // frame with retry so cold-start `no_frame`/black preview
      // cannot fail the first real capture. Best-effort: if the
      // probe still fails, real captures retry the same way.
      try {
        await _delay(warmUpDelay);
        await takePictureWithRetry(_takePictureOnce, _delay);
        _previewReady = true;
      } catch (_) {
        _previewReady = false;
      }
    } catch (e) {
      _state = CameraLifecycleState.failed;
      _initErrorMessage = e is CameraFailure ? e.message : e.toString();
      _controller = null;
      _activeCameraName = null;
      _previewReady = false;
      rethrow;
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
  Widget previewWidget({VoidCallback? onRetry}) {
    if (_state == CameraLifecycleState.failed) {
      return ColoredBox(
        color: Colors.black12,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.videocam_off, size: 40),
                const SizedBox(height: 8),
                Text(
                  _initErrorMessage ?? 'Camera failed to start.',
                  key: const Key('camera-error-message'),
                  textAlign: TextAlign.center,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Retry camera'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final c = _controller;
    // Never render a black preview box: spinner until the controller
    // is initialized AND the first warm-up frame has arrived.
    if (c == null || !c.value.isInitialized || !_previewReady) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: CircularProgressIndicator(key: Key('camera-loading')),
        ),
      );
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
  Future<Uint8List> takePicture() => _mutex.run(
        () => takePictureWithRetry(_takePictureOnce, _delay),
      );

  Future<Uint8List> _takePictureOnce() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      throw const CameraFailure('Camera is not ready. Please retry.');
    }
    try {
      final shot = await c.takePicture();
      try {
        final bytes = await shot.readAsBytes();
        _previewReady = true;
        return bytes;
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
  Future<void> dispose() => _mutex.run(_disposeLocked);

  /// Idempotent disposal; only called under [_mutex] (directly or via
  /// [dispose]/[initialize]) so it can never race a capture/init.
  Future<void> _disposeLocked() async {
    final c = _controller;
    if (c != null) {
      _state = CameraLifecycleState.disposing;
    }
    _controller = null;
    _activeCameraName = null;
    _previewReady = false;
    _owner = null;
    try {
      await c?.dispose();
    } finally {
      if (_state == CameraLifecycleState.disposing) {
        _state = CameraLifecycleState.uninitialized;
      }
    }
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
