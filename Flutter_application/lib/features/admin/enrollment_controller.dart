import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/failures.dart';
import '../camera/camera_service.dart';
import '../camera/frame_processor.dart';
import 'admin_api_client.dart';
import 'admin_models.dart';
import 'enrollment_plan.dart';

enum EnrollmentPhase {
  idle,
  counting,
  capturing,
  processing,
  uploading,
  done,
  failed,
}

class EnrollmentState {
  const EnrollmentState({
    this.phase = EnrollmentPhase.idle,
    this.countdown,
    this.capturedCount = 0,
    this.message,
    this.reason,
  });

  final EnrollmentPhase phase;
  final int? countdown;
  final int capturedCount;
  final String? message;
  final String? reason;

  bool get isBusy =>
      phase == EnrollmentPhase.counting ||
      phase == EnrollmentPhase.capturing ||
      phase == EnrollmentPhase.processing ||
      phase == EnrollmentPhase.uploading;

  EnrollmentState copyWith({
    EnrollmentPhase? phase,
    int? countdown,
    bool clearCountdown = false,
    int? capturedCount,
    String? message,
    String? reason,
  }) =>
      EnrollmentState(
        phase: phase ?? this.phase,
        countdown: clearCountdown ? null : (countdown ?? this.countdown),
        capturedCount: capturedCount ?? this.capturedCount,
        message: message ?? this.message,
        reason: reason ?? this.reason,
      );
}

typedef EnrollUpload = Future<FaceEnrollResult> Function(List<Uint8List> frames);
typedef EnrollmentDelay = Future<void> Function(Duration duration);

/// Drives camera countdown + front-only capture for enrollment.
/// Frames live only in a local list, cleared in `finally`; they are
/// never written to disk by this controller and never logged.
class EnrollmentController extends StateNotifier<EnrollmentState> {
  EnrollmentController({
    required this.camera,
    required this.processFn,
    required this.enrollFn,
    required this.loadCameraSettings,
    EnrollmentDelay? delay,
  })  : _delay = delay ?? Future<void>.delayed,
        super(const EnrollmentState());

  final CameraService camera;
  final FrameProcessor processFn;
  final EnrollUpload enrollFn;
  final Future<(String?, bool)> Function() loadCameraSettings;
  final EnrollmentDelay _delay;

  int _generation = 0;

  bool _isCurrent(int generation) => mounted && generation == _generation;

  Future<void> start() async {
    final generation = ++_generation;
    final frames = <Uint8List>[];
    try {
      final (cameraName, flip) = await loadCameraSettings();
      await camera.initialize(cameraName, owner: 'admin-enrollment');
      if (!_isCurrent(generation)) return;

      state = const EnrollmentState(phase: EnrollmentPhase.counting);
      for (var n = EnrollmentPlanConstants.countdownSteps; n >= 1; n--) {
        if (!_isCurrent(generation)) return;
        state = state.copyWith(countdown: n);
        await _delay(EnrollmentPlanConstants.countdownInterval);
      }
      if (!_isCurrent(generation)) return;

      state = state.copyWith(
        phase: EnrollmentPhase.capturing,
        clearCountdown: true,
        capturedCount: 0,
      );
      for (var i = 0; i < EnrollmentPlanConstants.frameCount; i++) {
        frames.add(await camera.takePicture());
        if (!_isCurrent(generation)) return;
        state = state.copyWith(capturedCount: frames.length);
        if (i < EnrollmentPlanConstants.frameCount - 1) {
          await _delay(EnrollmentPlanConstants.frameInterval);
        }
      }
      if (!_isCurrent(generation)) return;

      state = state.copyWith(phase: EnrollmentPhase.processing);
      final processed = await processFn(List<Uint8List>.of(frames), flip);
      frames.clear();
      if (!_isCurrent(generation)) return;

      state = EnrollmentState(
        phase: EnrollmentPhase.uploading,
        capturedCount: processed.length,
      );
      await enrollFn(processed);
      if (!_isCurrent(generation)) return;
      state = const EnrollmentState(
        phase: EnrollmentPhase.done,
        message: 'Face enrolled successfully.',
      );
    } on CameraFailure catch (e) {
      if (_isCurrent(generation)) {
        state = state.copyWith(
          phase: EnrollmentPhase.failed,
          clearCountdown: true,
          message: e.message,
        );
      }
    } on HttpFailure catch (e) {
      if (_isCurrent(generation)) {
        final isReasonCode = _isAllCapsCode(e.code);
        state = state.copyWith(
          phase: EnrollmentPhase.failed,
          clearCountdown: true,
          reason: isReasonCode ? e.code : null,
          message: isReasonCode
              ? enrollReasonMessage(e.code)
              : adminErrorMessage(e),
        );
      }
    } on FormatException {
      if (_isCurrent(generation)) {
        state = state.copyWith(
          phase: EnrollmentPhase.failed,
          clearCountdown: true,
          reason: 'INVALID_IMAGE',
          message: enrollReasonMessage('INVALID_IMAGE'),
        );
      }
    } catch (e) {
      if (_isCurrent(generation)) {
        state = state.copyWith(
          phase: EnrollmentPhase.failed,
          clearCountdown: true,
          message: adminErrorMessage(e),
        );
      }
    } finally {
      frames.clear();
      // Guaranteed disposal on success, failure, cancel-via-generation
      // and exception alike: the shared camera LED must never stick.
      await camera.dispose();
    }
  }

  bool _isAllCapsCode(String code) =>
      RegExp(r'^[A-Z0-9_]+$').hasMatch(code);

  void reset() {
    _generation++;
    state = const EnrollmentState();
    unawaited(camera.dispose());
  }

  @override
  void dispose() {
    _generation++;
    unawaited(camera.dispose());
    super.dispose();
  }
}
