import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_models.dart';
import '../../core/failures.dart';
import '../camera/camera_service.dart';
import '../camera/capture_plan.dart';
import '../camera/frame_processor.dart';
import '../settings/settings_model.dart';
import 'models.dart';
import 'repository.dart';

typedef DelayFn = Future<void> Function(Duration);
typedef TimerFactory = Timer Function(Duration, void Function(Timer));

/// Pure-Dart operator flow state machine. All side effects go through
/// injected fakes in tests: [AuthRepository], [CameraService],
/// settings loader, frame processor, delay and polling timer.
class AuthFlowController extends StateNotifier<AuthFlowState> {
  AuthFlowController({
    required this.repository,
    required this.camera,
    required this.loadSettings,
    this.processor = processFramesDefault,
    DelayFn? delay,
    TimerFactory? timerFactory,
    this.pollInterval = const Duration(seconds: 1),
  })  : _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _timerFactory = timerFactory ?? Timer.periodic,
        super(const AuthFlowState());

  final AuthRepository repository;
  final CameraService camera;
  final Future<AppSettings> Function() loadSettings;
  final FrameProcessor processor;
  final DelayFn _delay;
  final TimerFactory _timerFactory;
  final Duration pollInterval;

  Timer? _pollTimer;
  int _generation = 0;
  bool _disposed = false;

  bool _stale(int gen) => gen != _generation || _disposed;

  Future<void> start(String employeeId, String deviceId) async {
    final gen = ++_generation;
    _stopPolling();
    state = const AuthFlowState(status: AuthFlowStatus.starting);
    try {
      final started = await repository.start(employeeId, deviceId);
      if (_stale(gen)) return;
      state = AuthFlowState(
        status: AuthFlowStatus.preparingChallenge,
        sessionId: started.sessionId,
      );
    } on HttpFailure catch (e) {
      if (_stale(gen)) return;
      state = AuthFlowState(
        status: AuthFlowStatus.error,
        message: e.statusCode == 429
            ? 'Too many requests. Please wait a moment and try again.'
            : 'Could not start a session. Check your employee ID and '
                'that the device is online, then try again.',
        reason: e.code,
      );
      return;
    } on Failure catch (e) {
      if (_stale(gen)) return;
      state = AuthFlowState(status: AuthFlowStatus.error, message: e.message);
      return;
    }
    await _runFaceAttempt(gen);
  }

  /// Retries face verification with a NEW challenge (after a failed
  /// attempt or a recoverable error while the session is still live).
  Future<void> retryFace() async {
    if (state.sessionId == null) return;
    final gen = ++_generation;
    await _runFaceAttempt(gen);
  }

  Future<void> _runFaceAttempt(int gen) async {
    final sessionId = state.sessionId;
    if (sessionId == null) return;
    state = state.copyWith(status: AuthFlowStatus.preparingChallenge);

    final AppSettings settings;
    try {
      settings = await loadSettings();
    } on Failure catch (e) {
      _fail(gen, AuthFlowStatus.error, e.message);
      return;
    }
    if (_stale(gen)) return;

    final String? direction;
    try {
      final challenge = await repository.faceChallenge(sessionId);
      direction = challenge.direction;
    } on HttpFailure catch (e) {
      if (e.statusCode == 429) {
        _fail(gen, AuthFlowStatus.denied, faceReasonMessage(e.code), e.code);
      } else if (e.code == 'SESSION_EXPIRED') {
        _fail(gen, AuthFlowStatus.expired, faceReasonMessage(e.code), e.code);
      } else if (e.statusCode == 503) {
        _fail(gen, AuthFlowStatus.error, faceReasonMessage(e.code), e.code);
      } else {
        _fail(gen, AuthFlowStatus.error, e.message, e.code);
      }
      return;
    } on Failure catch (e) {
      _fail(gen, AuthFlowStatus.error, e.message);
      return;
    }
    if (_stale(gen)) return;

    var frames = <Uint8List>[];
    try {
      state = state.copyWith(
        status: AuthFlowStatus.capturing,
        direction: direction,
        prompt: CapturePlanConstants.frontPrompt,
      );
      try {
        await camera.initialize(settings.cameraName, owner: 'operator-flow');
      } on CameraFailure catch (e) {
        _fail(gen, AuthFlowStatus.error, e.message);
        return;
      }
      frames = await runCapturePlan(
        buildCapturePlan(direction),
        camera,
        delay: _delay,
        onPrompt: (prompt) {
          if (!_stale(gen)) {
            state = state.copyWith(
                status: AuthFlowStatus.capturing, prompt: prompt);
          }
        },
      );
      if (_stale(gen)) return;
      state = state.copyWith(status: AuthFlowStatus.uploading);
      final processed =
          await processor(List<Uint8List>.of(frames), settings.flipUploadedFrames);
      frames.clear();
      if (_stale(gen)) return;
      try {
        final result = await repository.faceVerify(sessionId, processed);
        processed.clear();
        if (_stale(gen)) return;
        _handleVerifyResult(result);
      } on HttpFailure catch (e) {
        processed.clear();
        _handleHttpFailure(gen, e);
      } on Failure catch (e) {
        processed.clear();
        _fail(gen, AuthFlowStatus.error, e.message);
      }
    } finally {
      frames.clear();
      await camera.dispose();
    }
  }

  void _handleVerifyResult(FaceVerifyResult result) {
    if (result.passed) {
      state = state.copyWith(
        status: AuthFlowStatus.faceVerified,
        direction: null,
        prompt: null,
      );
      state = state.copyWith(status: AuthFlowStatus.awaitingCard);
      _startPolling();
      return;
    }
    final message = faceReasonMessage(result.reason);
    if (result.reason == 'FACE_NOT_ENROLLED' ||
        result.attemptsLeft <= 0 ||
        result.status == 'DENIED') {
      state = state.copyWith(
        status: AuthFlowStatus.denied,
        message: message,
        reason: result.reason,
        attemptsLeft: result.attemptsLeft,
      );
    } else {
      state = state.copyWith(
        status: AuthFlowStatus.faceFailed,
        message: message,
        reason: result.reason,
        attemptsLeft: result.attemptsLeft,
      );
    }
  }

  void _handleHttpFailure(int gen, HttpFailure e) {
    if (e.statusCode == 429) {
      _fail(gen, AuthFlowStatus.denied, faceReasonMessage(e.code), e.code);
    } else if (e.code == 'SESSION_EXPIRED' || e.statusCode == 404) {
      _fail(gen, AuthFlowStatus.expired, faceReasonMessage('SESSION_EXPIRED'),
          e.code);
    } else if (e.statusCode == 503) {
      _fail(gen, AuthFlowStatus.error, faceReasonMessage(e.code), e.code);
    } else if (e.code == 'SESSION_NOT_PENDING') {
      _fail(gen, AuthFlowStatus.error,
          'This session is no longer waiting for face verification.', e.code);
    } else {
      _fail(gen, AuthFlowStatus.error,
          faceReasonMessage(e.code) == e.code ? e.message : faceReasonMessage(e.code),
          e.code);
    }
  }

  void _fail(int gen, AuthFlowStatus status, String message, [String? reason]) {
    if (_stale(gen)) return;
    state = state.copyWith(status: status, message: message, reason: reason);
  }

  void _startPolling() {
    _stopPolling();
    _pollTimer = _timerFactory(pollInterval, (_) => pollOnce());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void pausePolling() => _stopPolling();

  void resumePolling() {
    if (state.status == AuthFlowStatus.awaitingCard) _startPolling();
  }

  Future<void> pollOnce() async {
    if (_disposed) return;
    final sessionId = state.sessionId;
    if (sessionId == null) return;
    final gen = _generation;
    final AuthStatus status;
    try {
      status = await repository.status(sessionId);
    } on HttpFailure catch (e) {
      if (_stale(gen) || _disposed) return;
      if (e.statusCode == 404) {
        _stopPolling();
        state = state.copyWith(
          status: AuthFlowStatus.expired,
          message: faceReasonMessage('SESSION_EXPIRED'),
        );
      }
      return;
    } on Failure {
      return; // keep waiting; a later poll re-syncs
    }
    if (_stale(gen) || _disposed) return;
    switch (status.status) {
      case 'GRANTED':
        _stopPolling();
        state = state.copyWith(status: AuthFlowStatus.granted, message: null);
      case 'DENIED':
        _stopPolling();
        state = state.copyWith(
          status: AuthFlowStatus.denied,
          message: statusReasonMessage(status.reason),
          reason: status.reason,
        );
      case 'EXPIRED':
        _stopPolling();
        state = state.copyWith(status: AuthFlowStatus.expired);
      case 'CANCELLED':
        _stopPolling();
        state = state.copyWith(status: AuthFlowStatus.cancelled);
      default:
        state = state.copyWith(
          status: AuthFlowStatus.awaitingCard,
          secondsLeft: status.secondsLeft,
        );
    }
  }

  Future<void> cancel() async {
    _generation++;
    _stopPolling();
    final sessionId = state.sessionId;
    state = AuthFlowState(
      status: AuthFlowStatus.cancelled,
      sessionId: sessionId,
      message: 'Cancelled',
    );
    if (sessionId != null) {
      try {
        await repository.cancel(sessionId);
      } catch (_) {
        // Best effort: leaving the flow cancels if the server is reachable.
      }
    }
    await camera.dispose();
  }

  void reset() {
    if (_disposed) return;
    _generation++;
    _stopPolling();
    state = const AuthFlowState();
    unawaited(camera.dispose());
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _stopPolling();
    unawaited(camera.dispose());
    super.dispose();
  }
}
