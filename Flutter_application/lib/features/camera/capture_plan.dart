import 'dart:typed_data';

import 'camera_service.dart';

/// All capture-plan numbers live in this one file.
class CapturePlanConstants {
  static const frontPrompt = 'Look straight at the camera';
  static const frontPromptDuration = Duration(milliseconds: 1500);
  static const frontFrameCount = 2;
  static const frontFrameInterval = Duration(milliseconds: 500);

  static const turnReactionDelay = Duration(milliseconds: 800);
  static const turnFrameCount = 3;
  static const turnFrameInterval = Duration(milliseconds: 600);

  /// Front-only plan (liveness off) frame count.
  static const frontOnlyFrameCount = 3;

  /// Backend accepts 3..6 frames (FACE_MAX_FRAMES default 6).
  static const minBackendFrames = 3;
  static const maxBackendFrames = 6;
}

String turnPromptText(String direction) =>
    direction == 'TURN_LEFT'
        ? 'Turn your head to YOUR LEFT'
        : 'Turn your head to YOUR RIGHT';

enum ScreenDirection { screenLeft, screenRight }

/// Direction arrow for the camera preview (Phase 4A addendum).
///
/// In a mirrored (selfie) preview the user's own LEFT is on the
/// screen's left, so TURN_LEFT points screen-left. In an unmirrored
/// preview both arrows reverse.
ScreenDirection arrowFor(String direction, bool previewIsMirrored) {
  final turnLeft = direction == 'TURN_LEFT';
  if (previewIsMirrored) {
    return turnLeft ? ScreenDirection.screenLeft : ScreenDirection.screenRight;
  }
  return turnLeft ? ScreenDirection.screenRight : ScreenDirection.screenLeft;
}

class CaptureStep {
  const CaptureStep({
    required this.prompt,
    required this.promptDuration,
    required this.frameCount,
    required this.frameInterval,
  });
  final String prompt;
  final Duration promptDuration;
  final int frameCount;
  final Duration frameInterval;
}

/// [direction] is "TURN_LEFT"/"TURN_RIGHT", or null when the backend
/// liveness mode is off (front-only frames).
List<CaptureStep> buildCapturePlan(String? direction) {
  if (direction == null) {
    return const [
      CaptureStep(
        prompt: CapturePlanConstants.frontPrompt,
        promptDuration: CapturePlanConstants.frontPromptDuration,
        frameCount: CapturePlanConstants.frontOnlyFrameCount,
        frameInterval: CapturePlanConstants.frontFrameInterval,
      ),
    ];
  }
  return [
    const CaptureStep(
      prompt: CapturePlanConstants.frontPrompt,
      promptDuration: CapturePlanConstants.frontPromptDuration,
      frameCount: CapturePlanConstants.frontFrameCount,
      frameInterval: CapturePlanConstants.frontFrameInterval,
    ),
    CaptureStep(
      prompt: turnPromptText(direction),
      promptDuration: CapturePlanConstants.turnReactionDelay,
      frameCount: CapturePlanConstants.turnFrameCount,
      frameInterval: CapturePlanConstants.turnFrameInterval,
    ),
  ];
}

int planFrameCount(List<CaptureStep> plan) =>
    plan.fold(0, (sum, s) => sum + s.frameCount);

/// Executes [plan] against [camera]: shows each prompt, waits, then
/// captures frames at the step interval. Returns frames in order.
Future<List<Uint8List>> runCapturePlan(
  List<CaptureStep> plan,
  CameraService camera, {
  required Future<void> Function(Duration) delay,
  required void Function(String prompt) onPrompt,
}) async {
  final frames = <Uint8List>[];
  for (final step in plan) {
    onPrompt(step.prompt);
    await delay(step.promptDuration);
    for (var i = 0; i < step.frameCount; i++) {
      frames.add(await camera.takePicture());
      if (i < step.frameCount - 1) {
        await delay(step.frameInterval);
      }
    }
  }
  return frames;
}
