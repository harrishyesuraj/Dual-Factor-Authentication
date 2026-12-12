import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_application_1/features/camera/camera_service.dart';

class FakeClock {
  Duration now = Duration.zero;
  final List<Duration> delays = [];

  Future<void> delay(Duration d) async {
    delays.add(d);
    now += d;
  }
}

class FakeCameraService implements CameraService {
  FakeCameraService({this.clock, this.mirrored = true});

  final FakeClock? clock;
  bool mirrored;
  int captureCount = 0;
  final List<Duration> captureTimes = [];
  int initializeCount = 0;
  int disposeCount = 0;
  CameraFailure? initializeError;
  Future<void> Function()? takePictureHook;
  CameraLifecycleState _state = CameraLifecycleState.uninitialized;
  String? _owner;

  @override
  CameraLifecycleState get lifecycleState => _state;

  @override
  bool get isPreviewReady => _state == CameraLifecycleState.ready;

  @override
  String? get initializationErrorMessage =>
      _state == CameraLifecycleState.failed ? 'fake init failed' : null;

  @override
  String? get activeOwner => _owner;

  @override
  Future<List<CameraInfo>> listCameras() async => const [
        CameraInfo(name: 'cam-front', lensFacing: LensFacing.front),
        CameraInfo(name: 'cam-back', lensFacing: LensFacing.back),
      ];

  @override
  Future<void> initialize(String? cameraName, {String owner = 'app'}) async {
    initializeCount++;
    _owner = owner;
    if (initializeError != null) {
      _state = CameraLifecycleState.failed;
      throw initializeError!;
    }
    _state = CameraLifecycleState.ready;
  }

  @override
  bool get previewIsMirrored => mirrored;

  @override
  Widget previewWidget({VoidCallback? onRetry}) {
    if (_state == CameraLifecycleState.failed) {
      return const SizedBox(key: Key('camera-error-message'));
    }
    if (!isPreviewReady) {
      return const SizedBox(key: Key('camera-loading'));
    }
    return const SizedBox(key: Key('fake-preview'));
  }

  @override
  Future<Uint8List> takePicture() async {
    if (takePictureHook != null) await takePictureHook!();
    if (clock != null) captureTimes.add(clock!.now);
    return Uint8List.fromList([captureCount++]);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    _state = CameraLifecycleState.uninitialized;
    _owner = null;
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.duration, this.callback);
  final Duration duration;
  final void Function(Timer) callback;
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;

  void fire() {
    if (!cancelled) callback(this);
  }
}

class FakeTimerFactory {
  final List<FakeTimer> timers = [];

  Timer call(Duration duration, void Function(Timer) callback) {
    final timer = FakeTimer(duration, callback);
    timers.add(timer);
    return timer;
  }
}
