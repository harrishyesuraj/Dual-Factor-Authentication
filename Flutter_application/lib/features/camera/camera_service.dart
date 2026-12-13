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

/// Sensor warm-up wait right after `controller.initialize()` so
/// auto-exposure stabilizes before the preview is shown. NOTE: no
/// frame is captured during initialize (calling `takePicture()` on
/// Windows/camera_desktop during stream startup hangs or throws
/// `no_frame`); real captures happen later via [takePicture].
const cameraWarmUpDelay = Duration(milliseconds: 500);

/// Upper bound for `controller.initialize()`: a stalled Windows UVC
/// driver must transition to failed (with Retry) instead of leaving
/// an infinite loading spinner.
const cameraInitializeTimeout = Duration(seconds: 5);

/// Failure message when camera initialization times out.
const cameraInitializeTimeoutMessage =
    'The camera took too long to start. Close other apps using the '
    'camera, then tap Retry.';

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

  /// True once the preview controller is initialized and the
  /// post-init warm-up has elapsed (no probe frame is required).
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

/// True for software/virtual cameras (Windows Virtual Camera /
/// vcamdevapi) that can stall or return `no_frame` on Windows.
bool isVirtualCameraDescription(CameraDescription description) {
  final name = description.name.toLowerCase();
  return name.contains('vcamdevapi') ||
      name.contains('windows virtual camera') ||
      name.contains('virtual camera');
}

/// True for physical USB cameras, whose device paths/names contain
/// `vid_` (USB vendor id) or `usb camera`.
bool isPhysicalUsbCameraDescription(CameraDescription description) {
  final name = description.name.toLowerCase();
  return name.contains('vid_') || name.contains('usb camera');
}

/// Stable partition: physical USB cameras first, then other physical
/// cameras, virtual cameras last. Nothing is dropped, so a system
/// with only a virtual camera still works.
List<CameraDescription> prioritizeCameraDescriptions(
    List<CameraDescription> cameras) {
  final usb = <CameraDescription>[];
  final otherPhysical = <CameraDescription>[];
  final virtual = <CameraDescription>[];
  for (final camera in cameras) {
    if (isVirtualCameraDescription(camera)) {
      virtual.add(camera);
    } else if (isPhysicalUsbCameraDescription(camera)) {
      usb.add(camera);
    } else {
      otherPhysical.add(camera);
    }
  }
  return [...usb, ...otherPhysical, ...virtual];
}

/// Picks the camera to open: an explicit [cameraName] always wins;
/// otherwise the first front camera in physical-first order, else
/// the first physical camera, else the first enumerated camera.
CameraDescription selectCameraDescription(
  List<CameraDescription> cameras,
  String? cameraName,
) {
  if (cameraName != null) {
    for (final camera in cameras) {
      if (camera.name == cameraName) return camera;
    }
  }
  final ordered = prioritizeCameraDescriptions(cameras);
  for (final camera in ordered) {
    if (camera.lensDirection == CameraLensDirection.front) return camera;
  }
  return ordered.first;
}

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

  /// Warm-up wait after initialize() while the sensor auto-exposure
  /// stabilizes. No frame is captured here: on Windows
  /// (camera_desktop) `takePicture()` during stream startup hangs
  /// or throws `no_frame`, and the preview works without it.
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
      // Physical USB cameras first; virtual cameras deprioritized
      // (kept last, never dropped) so auto-selection avoids them.
      _descriptions =
          prioritizeCameraDescriptions(await availableCameras());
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
      var selected = selectCameraDescription(_descriptions, cameraName);
      CameraController controller;
      try {
        controller = await _openController(selected);
      } catch (e) {
        // Windows fallback: if opening the selected camera fails and
        // it is not already index 0 of the enumerated list, retry
        // once with cameras.first (index 0).
        final first = _descriptions.first;
        final isWindows =
            defaultTargetPlatform == TargetPlatform.windows;
        if (!isWindows || selected.name == first.name) rethrow;
        selected = first;
        controller = await _openController(selected);
      }
      _controller = controller;
      _activeCameraName = selected.name;
      // Sensor warm-up only: wait for auto-exposure, then mark ready
      // and return. Deliberately NO takePicture() probe here — on
      // Windows/camera_desktop that hangs or throws `no_frame`
      // during stream startup; the preview works without it and
      // real captures retry later via takePictureWithRetry.
      await _delay(warmUpDelay);
      _previewReady = true;
      _state = CameraLifecycleState.ready;
    } catch (e) {
      _state = CameraLifecycleState.failed;
      _initErrorMessage = e is CameraFailure ? e.message : e.toString();
      _controller = null;
      _activeCameraName = null;
      _previewReady = false;
      rethrow;
    }
  }

  /// Opens one camera with the initialization timeout. On timeout
  /// or [CameraException] the half-open controller is disposed
  /// (best-effort) and a [CameraFailure] is thrown; the outer catch
  /// transitions to failed state and the mutex is released, so the
  /// UI shows the error/Retry state instead of spinning forever.
  Future<CameraController> _openController(CameraDescription description) async {
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
    );
    try {
      await controller.initialize().timeout(cameraInitializeTimeout);
      return controller;
    } on TimeoutException {
      await _safeDispose(controller);
      throw const CameraFailure(cameraInitializeTimeoutMessage);
    } on CameraException catch (e) {
      await _safeDispose(controller);
      throw CameraFailure(_messageFor(e));
    }
  }

  Future<void> _safeDispose(CameraController controller) async {
    try {
      await controller.dispose();
    } catch (_) {
      // Best effort: a timed-out/stalled driver may refuse disposal;
      // never mask the original initialization failure.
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
    // Never render a black preview box: spinner while initializing
    // (incl. the post-init warm-up wait) or when not initialized.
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
