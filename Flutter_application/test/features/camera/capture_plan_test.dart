import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/camera/capture_plan.dart';

import '../../helpers/fakes.dart';

void main() {
  group('arrowFor (direction, previewIsMirrored) - all four combinations', () {
    test('mirrored preview: own LEFT is screen-left, own RIGHT screen-right', () {
      expect(arrowFor('TURN_LEFT', true), ScreenDirection.screenLeft);
      expect(arrowFor('TURN_RIGHT', true), ScreenDirection.screenRight);
    });

    test('unmirrored preview: both arrows reverse', () {
      expect(arrowFor('TURN_LEFT', false), ScreenDirection.screenRight);
      expect(arrowFor('TURN_RIGHT', false), ScreenDirection.screenLeft);
    });

    test('prompt wording is explicit about the user\'s own side', () {
      expect(turnPromptText('TURN_LEFT'), 'Turn your head to YOUR LEFT');
      expect(turnPromptText('TURN_RIGHT'), 'Turn your head to YOUR RIGHT');
    });
  });

  group('runCapturePlan with fake camera and fake clock', () {
    for (final direction in ['TURN_LEFT', 'TURN_RIGHT']) {
      test('$direction: 5 frames, order, timing and prompts', () async {
        final clock = FakeClock();
        final camera = FakeCameraService(clock: clock);
        final prompts = <String>[];
        final plan = buildCapturePlan(direction);

        expect(planFrameCount(plan), 5);
        expect(planFrameCount(plan),
            greaterThanOrEqualTo(CapturePlanConstants.minBackendFrames));
        expect(planFrameCount(plan),
            lessThanOrEqualTo(CapturePlanConstants.maxBackendFrames));

        final frames = await runCapturePlan(
          plan,
          camera,
          delay: clock.delay,
          onPrompt: prompts.add,
        );

        expect(prompts, [
          'Look straight at the camera',
          turnPromptText(direction),
        ]);
        expect(frames.map((f) => f.first), [0, 1, 2, 3, 4]);
        expect(
          camera.captureTimes.map((d) => d.inMilliseconds),
          [1500, 2000, 2800, 3400, 4000],
        );
        expect(clock.delays.map((d) => d.inMilliseconds),
            [1500, 500, 800, 600, 600]);
      });
    }

    test('null direction (liveness off): front-only 3 frames', () async {
      final clock = FakeClock();
      final camera = FakeCameraService(clock: clock);
      final prompts = <String>[];
      final frames = await runCapturePlan(
        buildCapturePlan(null),
        camera,
        delay: clock.delay,
        onPrompt: prompts.add,
      );
      expect(frames, hasLength(3));
      expect(prompts, ['Look straight at the camera']);
      expect(camera.captureTimes.map((d) => d.inMilliseconds),
          [1500, 2000, 2500]);
    });
  });
}
