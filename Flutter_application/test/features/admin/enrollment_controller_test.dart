import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/enrollment_controller.dart';
import 'package:flutter_application_1/features/admin/enrollment_plan.dart';
import 'package:flutter_application_1/features/camera/camera_service.dart';

import '../../helpers/fakes.dart';

void main() {
  group('EnrollmentController', () {
    test('countdown 3-2-1 then 5 frames 700ms apart, uploads processed',
        () async {
      final clock = FakeClock();
      final camera = FakeCameraService(clock: clock);
      final delays = <Duration>[];
      final countdownsSeen = <int?>[];
      List<Uint8List>? uploaded;
      bool? flipSeen;
      final controller = EnrollmentController(
        camera: camera,
        processFn: (frames, flip) async {
          flipSeen = flip;
          return frames;
        },
        enrollFn: (frames) async {
          uploaded = frames;
          return const FaceEnrollResult(userId: 'USR_1', enrolled: true);
        },
        loadCameraSettings: () async => ('cam-front', true),
        delay: (d) async {
          delays.add(d);
          await clock.delay(d);
        },
      );
      controller.addListener((_) {
        countdownsSeen.add(controller.state.countdown);
      });
      await controller.start();

      expect(controller.state.phase, EnrollmentPhase.done);
      expect(camera.initializeCount, 1);
      expect(camera.captureCount, 5);
      expect(uploaded, hasLength(5));
      expect(flipSeen, isTrue);
      // 3 countdown delays of 1s, then 4 inter-frame delays of 700ms.
      expect(delays.sublist(0, 3),
          everyElement(const Duration(seconds: 1)));
      expect(delays.sublist(3),
          everyElement(const Duration(milliseconds: 700)));
      expect(countdownsSeen, containsAll([3, 2, 1]));
    });

    test('backend reason code maps to friendly message', () async {
      final camera = FakeCameraService();
      final controller = EnrollmentController(
        camera: camera,
        processFn: (f, flip) async => f,
        enrollFn: (f) async =>
            throw const HttpFailure(422, 'FACE_NOT_FRONT'),
        loadCameraSettings: () async => (null, false),
        delay: (_) async {},
      );
      await controller.start();
      expect(controller.state.phase, EnrollmentPhase.failed);
      expect(controller.state.reason, 'FACE_NOT_FRONT');
      expect(controller.state.message, contains('Look straight'));
    });

    test('DUPLICATE_FACE message never names a user', () async {
      final camera = FakeCameraService();
      final controller = EnrollmentController(
        camera: camera,
        processFn: (f, flip) async => f,
        enrollFn: (f) async =>
            throw const HttpFailure(409, 'DUPLICATE_FACE'),
        loadCameraSettings: () async => (null, false),
        delay: (_) async {},
      );
      await controller.start();
      expect(controller.state.message,
          'This face is already enrolled for another user.');
    });

    test('camera failure surfaces message and fails', () async {
      final camera = FakeCameraService()
        ..initializeError = const CameraFailure('no camera');
      final controller = EnrollmentController(
        camera: camera,
        processFn: (f, flip) async => f,
        enrollFn: (f) async =>
            const FaceEnrollResult(userId: 'U', enrolled: true),
        loadCameraSettings: () async => (null, false),
        delay: (_) async {},
      );
      await controller.start();
      expect(controller.state.phase, EnrollmentPhase.failed);
      expect(controller.state.message, 'no camera');
    });
  });

  group('enrollReasonMessage', () {
    test('covers backend codes', () {
      expect(enrollReasonMessage('NO_FACE_DETECTED'),
          contains('No face was detected'));
      expect(enrollReasonMessage('FACE_TOO_SMALL'), contains('closer'));
      expect(enrollReasonMessage('FACE_ENGINE_UNAVAILABLE'),
          contains('temporarily unavailable'));
      expect(enrollReasonMessage('IMAGE_TOO_BLURRY'), contains('blurry'));
    });
  });

  group('takePictureWithRetry', () {
    test('succeeds after retries with 300ms delays', () async {
      var attempts = 0;
      final delays = <Duration>[];
      final bytes = await takePictureWithRetry(
        () async {
          attempts++;
          if (attempts < 3) throw const CameraFailure('no_frame');
          return Uint8List.fromList([9]);
        },
        (d) async => delays.add(d),
      );
      expect(bytes, [9]);
      expect(attempts, 3);
      expect(delays, everyElement(const Duration(milliseconds: 300)));
      expect(delays, hasLength(2));
    });

    test('exhaustion throws exact not-ready message after 5 attempts',
        () async {
      var attempts = 0;
      await expectLater(
        takePictureWithRetry(
          () async {
            attempts++;
            throw const CameraFailure('no_frame');
          },
          (_) async {},
        ),
        throwsA(isA<CameraFailure>().having(
          (e) => e.message,
          'message',
          'The camera is not ready. Close other apps that use the camera '
          '(for example the Windows Camera app) and try again.',
        )),
      );
      expect(attempts, 5);
    });
  });
}
