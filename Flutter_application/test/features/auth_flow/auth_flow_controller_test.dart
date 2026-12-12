import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/api_models.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/auth_flow/controller.dart';
import 'package:flutter_application_1/features/auth_flow/models.dart';
import 'package:flutter_application_1/features/auth_flow/repository.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/fakes.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

AuthStatus _status(String status, {String reason = '', int secondsLeft = 30}) =>
    AuthStatus(
      sessionId: 'AUTH_1',
      userId: 'USR_1',
      deviceId: 'ESP32_001',
      status: status,
      faceResult: 'NOT_ATTEMPTED',
      rfidResult: 'NOT_ATTEMPTED',
      secondsLeft: secondsLeft,
      reason: reason,
    );

FaceVerifyResult _verifyResult({
  required bool passed,
  String reason = '',
  int attemptsLeft = 3,
  String status = 'PENDING_FACE',
}) =>
    FaceVerifyResult(
      sessionId: 'AUTH_1',
      status: status,
      passed: passed,
      faceResult: passed ? 'PASSED' : 'FAILED',
      reason: reason,
      attemptsLeft: attemptsLeft,
    );

class Harness {
  final repo = MockAuthRepository();
  final clock = FakeClock();
  late final camera = FakeCameraService(clock: clock);
  final timers = FakeTimerFactory();
  int processCalls = 0;

  late final controller = AuthFlowController(
    repository: repo,
    camera: camera,
    loadSettings: () async => AppSettings.defaults(),
    processor: (frames, flip) async {
      processCalls++;
      return frames;
    },
    delay: clock.delay,
    timerFactory: timers.call,
  );

  void stubHappyStartAndChallenge({String direction = 'TURN_LEFT'}) {
    when(() => repo.start(any(), any())).thenAnswer(
      (_) async => const StartResponse(sessionId: 'AUTH_1', status: 'PENDING_FACE'),
    );
    when(() => repo.faceChallenge(any())).thenAnswer(
      (_) async => FaceChallenge(
        sessionId: 'AUTH_1',
        mode: 'challenge',
        direction: direction,
        ttlSeconds: 30,
      ),
    );
    when(() => repo.cancel(any()))
        .thenAnswer((_) async => const CancelResponse(sessionId: 'AUTH_1', status: 'CANCELLED'));
  }
}

void main() {
  setUpAll(() => registerFallbackValue(<int>[]));

  test('happy path to GRANTED with polling stop', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any()))
        .thenAnswer((_) async => _verifyResult(passed: true, status: 'FACE_VERIFIED'));
    when(() => h.repo.status(any()))
        .thenAnswer((_) async => _status('GRANTED'));

    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.awaitingCard);
    expect(h.timers.timers, hasLength(1));

    h.timers.timers.single.fire();
    await pumpEventQueue();
    expect(h.controller.state.status, AuthFlowStatus.granted);
    expect(h.timers.timers.single.cancelled, isTrue);
    h.controller.dispose();
  });

  test('face failed then retry then pass', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    final results = [
      _verifyResult(passed: false, reason: 'FACE_NOT_RECOGNISED', attemptsLeft: 2),
      _verifyResult(passed: true, status: 'FACE_VERIFIED'),
    ];
    when(() => h.repo.faceVerify(any(), any()))
        .thenAnswer((_) async => results.removeAt(0));

    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.faceFailed);
    expect(h.controller.state.attemptsLeft, 2);
    expect(h.controller.state.message, contains('did not match'));

    await h.controller.retryFace();
    expect(h.controller.state.status, AuthFlowStatus.awaitingCard);
    verify(() => h.repo.faceChallenge(any())).called(2);
    h.controller.dispose();
  });

  test('attempts exhausted denies the session', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any())).thenAnswer(
      (_) async => _verifyResult(
          passed: false, reason: 'LIVENESS_FAILED', attemptsLeft: 0, status: 'DENIED'),
    );
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.denied);
    expect(h.controller.state.reason, 'LIVENESS_FAILED');
    h.controller.dispose();
  });

  test('challenge expired maps to expired state', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceChallenge(any()))
        .thenThrow(const HttpFailure(409, 'SESSION_EXPIRED'));
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.expired);
    h.controller.dispose();
  });

  test('locked out maps to denied with lockout message', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceChallenge(any()))
        .thenThrow(const HttpFailure(429, 'FACE_LOCKED_OUT'));
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.denied);
    expect(h.controller.state.message, contains('Too many failed'));
    h.controller.dispose();
  });

  test('not enrolled maps to denied with administrator message', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any())).thenAnswer(
      (_) async => _verifyResult(
          passed: false, reason: 'FACE_NOT_ENROLLED', attemptsLeft: 2),
    );
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.denied);
    expect(h.controller.state.message, contains('administrator'));
    h.controller.dispose();
  });

  test('network error mid-flow maps to error state', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any()))
        .thenThrow(const NetworkFailure('Cannot reach the server'));
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.error);
    expect(h.controller.state.message, contains('Cannot reach'));
    h.controller.dispose();
  });

  test('session expiry during polling stops polling', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any()))
        .thenAnswer((_) async => _verifyResult(passed: true, status: 'FACE_VERIFIED'));
    when(() => h.repo.status(any())).thenAnswer((_) async => _status('EXPIRED'));
    await h.controller.start('E001', 'ESP32_001');
    h.timers.timers.single.fire();
    await pumpEventQueue();
    expect(h.controller.state.status, AuthFlowStatus.expired);
    expect(h.timers.timers.single.cancelled, isTrue);
    h.controller.dispose();
  });

  test('start failure uses one generic message', () async {
    final h = Harness();
    when(() => h.repo.start(any(), any()))
        .thenThrow(const HttpFailure(409, 'DEVICE_OFFLINE'));
    await h.controller.start('E001', 'ESP32_001');
    expect(h.controller.state.status, AuthFlowStatus.error);
    expect(h.controller.state.sessionId, isNull);
    expect(h.controller.state.message, contains('employee ID'));
    expect(h.controller.state.message, contains('device is online'));
    h.controller.dispose();
  });

  test('cancel after face failure cancels on server', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any())).thenAnswer(
      (_) async => _verifyResult(
          passed: false, reason: 'IMAGE_TOO_BLURRY', attemptsLeft: 2),
    );
    await h.controller.start('E001', 'ESP32_001');
    await h.controller.cancel();
    expect(h.controller.state.status, AuthFlowStatus.cancelled);
    verify(() => h.repo.cancel('AUTH_1')).called(1);
    h.controller.dispose();
  });

  test('cancel during capture aborts before upload', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    final gate = Completer<void>();
    h.camera.takePictureHook = () => gate.future;
    when(() => h.repo.faceVerify(any(), any()))
        .thenAnswer((_) async => _verifyResult(passed: true));
    final started = h.controller.start('E001', 'ESP32_001');
    await pumpEventQueue();
    await h.controller.cancel();
    gate.complete();
    await started;
    expect(h.controller.state.status, AuthFlowStatus.cancelled);
    verifyNever(() => h.repo.faceVerify(any(), any()));
    h.controller.dispose();
  });

  test('dispose stops polling', () async {
    final h = Harness()..stubHappyStartAndChallenge();
    when(() => h.repo.faceVerify(any(), any()))
        .thenAnswer((_) async => _verifyResult(passed: true, status: 'FACE_VERIFIED'));
    await h.controller.start('E001', 'ESP32_001');
    expect(h.timers.timers.single.cancelled, isFalse);
    h.controller.dispose();
    expect(h.timers.timers.single.cancelled, isTrue);
  });
}
