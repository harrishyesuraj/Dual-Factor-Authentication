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

  @override
  Future<List<CameraInfo>> listCameras() async => const [
        CameraInfo(name: 'cam-front', lensFacing: LensFacing.front),
        CameraInfo(name: 'cam-back', lensFacing: LensFacing.back),
      ];

  @override
  Future<void> initialize(String? cameraName) async {
    initializeCount++;
    if (initializeError != null) throw initializeError!;
  }

  @override
  bool get previewIsMirrored => mirrored;

  @override
  Widget previewWidget() => const SizedBox(key: Key('fake-preview'));

  @override
  Future<Uint8List> takePicture() async {
    if (takePictureHook != null) await takePictureHook!();
    if (clock != null) captureTimes.add(clock!.now);
    return Uint8List.fromList([captureCount++]);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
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
