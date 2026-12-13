import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/enrollment_controller.dart';
import 'package:flutter_application_1/features/camera/camera_service.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fakes.dart';

void main() {
  group('camera lifecycle constants', () {
    test('warm-up 500ms, retry 200ms, 3 attempts', () {
      expect(cameraWarmUpDelay, const Duration(milliseconds: 500));
      expect(cameraCaptureRetryDelay, const Duration(milliseconds: 200));
      expect(cameraCaptureMaxAttempts, 3);
      expect(CameraServiceImpl().warmUpDelay,
          const Duration(milliseconds: 500));
    });

    test('initialization timeout is 5 seconds', () {
      expect(cameraInitializeTimeout, const Duration(seconds: 5));
      expect(cameraInitializeTimeoutMessage, contains('too long'));
    });
  });

  group('camera selection (virtual camera deprioritization)', () {
    const virtualCam = CameraDescription(
      name: r'\\?\root\vcamdevapi#{65e8773d-8acc-4f93-b3e}s',
      lensDirection: CameraLensDirection.external,
      sensorOrientation: 0,
    );
    const windowsVirtualCam = CameraDescription(
      name: 'Windows Virtual Camera',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 0,
    );
    const usbCam = CameraDescription(
      name: r'USB Camera (vid_046d&pid_0825&mi_00)',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 0,
    );
    const integratedCam = CameraDescription(
      name: 'Integrated Webcam',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 0,
    );

    test('detects virtual and physical-USB cameras', () {
      expect(isVirtualCameraDescription(virtualCam), isTrue);
      expect(isVirtualCameraDescription(windowsVirtualCam), isTrue);
      expect(isVirtualCameraDescription(usbCam), isFalse);
      expect(isPhysicalUsbCameraDescription(usbCam), isTrue);
      expect(isPhysicalUsbCameraDescription(integratedCam), isFalse);
    });

    test('prioritize puts physical USB first and virtual last, drops none',
        () {
      final ordered = prioritizeCameraDescriptions(
          [virtualCam, windowsVirtualCam, integratedCam, usbCam]);
      expect(ordered, [usbCam, integratedCam, virtualCam, windowsVirtualCam]);
    });

    test('select with no name prefers physical front over virtual front',
        () {
      expect(
        selectCameraDescription([windowsVirtualCam, usbCam], null),
        usbCam,
      );
      expect(
        selectCameraDescription([virtualCam, integratedCam], null),
        integratedCam,
      );
    });

    test('select falls back to virtual when it is the only camera', () {
      expect(selectCameraDescription([virtualCam], null), virtualCam);
    });

    test('explicit camera name always wins, even if virtual', () {
      expect(
        selectCameraDescription([usbCam, windowsVirtualCam],
            windowsVirtualCam.name),
        windowsVirtualCam,
      );
    });
  });

  group('probe-free initialize failure handling', () {
    test('failed initialize transitions to failed and releases mutex',
        () async {
      // No camera plugin is registered in the test environment, so
      // availableCameras() throws and initialize must fail cleanly:
      // state=failed (Retry UI instead of infinite spinner) and the
      // mutex released (a second call also completes, not hangs).
      final service = CameraServiceImpl(delay: (_) async {});
      await expectLater(service.initialize(null), throwsA(anything));
      expect(service.lifecycleState, CameraLifecycleState.failed);
      expect(service.isPreviewReady, isFalse);
      expect(service.initializationErrorMessage, isNotNull);
      await expectLater(service.initialize(null), throwsA(anything));
      expect(service.lifecycleState, CameraLifecycleState.failed);
    });
  });

  group('AsyncMutex serialization', () {
    test('operations never overlap and run in FIFO order', () async {
      final mutex = AsyncMutex();
      final events = <String>[];
      Future<String> op(String name, Duration hold) async {
        events.add('start-$name');
        await Future<void>.delayed(hold);
        events.add('end-$name');
        return name;
      }

      final first = mutex.run(() => op('a', const Duration(milliseconds: 30)));
      final second = mutex.run(() => op('b', Duration.zero));
      final third = mutex.run(() => op('c', Duration.zero));
      expect(await Future.wait([first, second, third]), ['a', 'b', 'c']);
      expect(events, [
        'start-a',
        'end-a',
        'start-b',
        'end-b',
        'start-c',
        'end-c',
      ]);
      expect(mutex.isLocked, isFalse);
    });

    test('a throwing operation still releases the lock', () async {
      final mutex = AsyncMutex();
      await expectLater(
        mutex.run(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(await mutex.run(() async => 42), 42);
      expect(mutex.isLocked, isFalse);
    });
  });

  group('preview states (no black box)', () {
    testWidgets('fresh service shows loading spinner, not a preview',
        (tester) async {
      final service = CameraServiceImpl();
      expect(service.lifecycleState, CameraLifecycleState.uninitialized);
      expect(service.isPreviewReady, isFalse);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: service.previewWidget())),
      );
      expect(find.byKey(const Key('camera-loading')), findsOneWidget);
      expect(find.byType(CameraPreview), findsNothing);
    });

    testWidgets('fake service transitions ready -> uninitialized on dispose',
        (tester) async {
      final fake = FakeCameraService();
      await fake.initialize(null, owner: 'test-owner');
      expect(fake.lifecycleState, CameraLifecycleState.ready);
      expect(fake.isPreviewReady, isTrue);
      expect(fake.activeOwner, 'test-owner');
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: fake.previewWidget())),
      );
      expect(find.byKey(const Key('fake-preview')), findsOneWidget);

      await fake.dispose();
      expect(fake.lifecycleState, CameraLifecycleState.uninitialized);
      expect(fake.isPreviewReady, isFalse);
      expect(fake.activeOwner, isNull);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: fake.previewWidget())),
      );
      expect(find.byKey(const Key('camera-loading')), findsOneWidget);
    });

    testWidgets('failed fake shows error state widget', (tester) async {
      final fake = FakeCameraService()
        ..initializeError = const CameraFailure('no camera');
      await expectLater(fake.initialize(null), throwsA(isA<CameraFailure>()));
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: fake.previewWidget())),
      );
      expect(find.byKey(const Key('camera-error-message')), findsOneWidget);
    });
  });

  group('guaranteed disposal in flows', () {
    test('enrollment controller disposes camera after success', () async {
      final fake = FakeCameraService();
      final controller = EnrollmentController(
        camera: fake,
        processFn: (frames, flip) async => frames,
        enrollFn: (frames) async =>
            const FaceEnrollResult(userId: 'USR_1', enrolled: true),
        loadCameraSettings: () async => (null, false),
        delay: (_) async {},
      );
      await controller.start();
      expect(controller.state.phase, EnrollmentPhase.done);
      expect(fake.disposeCount, greaterThanOrEqualTo(1));
      expect(fake.lifecycleState, CameraLifecycleState.uninitialized);
    });

    test('enrollment controller disposes camera after failure', () async {
      final fake = FakeCameraService()
        ..initializeError = const CameraFailure('no camera');
      final controller = EnrollmentController(
        camera: fake,
        processFn: (frames, flip) async => frames,
        enrollFn: (frames) async =>
            const FaceEnrollResult(userId: 'USR_1', enrolled: true),
        loadCameraSettings: () async => (null, false),
        delay: (_) async {},
      );
      await controller.start();
      expect(controller.state.phase, EnrollmentPhase.failed);
      expect(fake.disposeCount, greaterThanOrEqualTo(1));
    });

    test('dispose is idempotent on the fake', () async {
      final fake = FakeCameraService();
      await fake.initialize(null);
      await fake.dispose();
      await fake.dispose();
      expect(fake.disposeCount, 2);
      expect(fake.lifecycleState, CameraLifecycleState.uninitialized);
    });
  });
}
