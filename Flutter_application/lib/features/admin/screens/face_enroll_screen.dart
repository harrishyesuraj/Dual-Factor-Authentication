import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../enrollment_controller.dart';
import '../enrollment_plan.dart';

class FaceEnrollScreen extends ConsumerStatefulWidget {
  const FaceEnrollScreen({required this.userId, super.key});
  final String userId;
  @override
  ConsumerState<FaceEnrollScreen> createState() => _FaceEnrollScreenState();
}

class _FaceEnrollScreenState extends ConsumerState<FaceEnrollScreen> {
  @override
  void dispose() {
    // Guaranteed disposal on route pop; the enrollment controller
    // also disposes in its finally block (shared service is
    // idempotent and serialized).
    unawaited(ref.read(cameraServiceProvider).dispose());
    super.dispose();
  }

  Future<void> _start() async {
    await ref
        .read(enrollmentControllerProvider(widget.userId).notifier)
        .start();
    if (!mounted) return;
    final state = ref.read(enrollmentControllerProvider(widget.userId));
    if (state.phase == EnrollmentPhase.done) {
      ref.invalidate(adminFaceStatusProvider(widget.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(enrollmentControllerProvider(widget.userId));
    final camera = ref.watch(cameraServiceProvider);

    ref.listen(enrollmentControllerProvider(widget.userId),
        (prev, next) {
      if (next.phase == EnrollmentPhase.done &&
          prev?.phase != EnrollmentPhase.done) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Face enrolled successfully.')),
        );
      }
    });

    final preview = state.phase == EnrollmentPhase.idle ||
            state.phase == EnrollmentPhase.done ||
            state.phase == EnrollmentPhase.failed
        ? const AspectRatio(
            aspectRatio: 4 / 3,
            child: ColoredBox(
              color: Colors.black12,
              child: Center(
                child: Text('Camera preview will appear here.\n'
                    'Frames are captured in memory only and never saved.'),
              ),
            ),
          )
        : AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                camera.previewWidget(),
                if (state.phase == EnrollmentPhase.counting &&
                    state.countdown != null)
                  Center(
                    child: Text(
                      '${state.countdown}',
                      key: const Key('enroll-countdown'),
                      style: Theme.of(context)
                          .textTheme
                          .displayLarge
                          ?.copyWith(color: Colors.white),
                    ),
                  ),
              ],
            ),
          );

    return Scaffold(
      appBar: AppBar(title: const Text('Enroll face')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Position yourself before starting:',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final tip in enrollmentGuidance)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.circle, size: 8),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tip)),
                ],
              ),
            ),
          const SizedBox(height: 16),
          preview,
          const SizedBox(height: 16),
          if (state.phase == EnrollmentPhase.capturing)
            Text('Capturing ${state.capturedCount}/'
                '${EnrollmentPlanConstants.frameCount} — look straight '
                'at the camera.'),
          if (state.phase == EnrollmentPhase.processing)
            const Text('Checking your frames…'),
          if (state.phase == EnrollmentPhase.uploading)
            const Text('Uploading enrollment…'),
          if (state.phase == EnrollmentPhase.done && state.message != null)
            Text(state.message!,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.primary)),
          if (state.phase == EnrollmentPhase.failed) ...[
            Text(state.message ?? 'Enrollment failed.',
                key: const Key('enroll-error'),
                style:
                    TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 8),
            const Text(
                'Adjust the lighting/position above and try again.'),
          ],
          const SizedBox(height: 20),
          if (state.phase == EnrollmentPhase.done)
            FilledButton(
              onPressed: () => context.pop(),
              child: const Text('Done'),
            )
          else
            FilledButton(
              onPressed: state.isBusy ? null : _start,
              child: Text(state.isBusy
                  ? 'Working…'
                  : state.phase == EnrollmentPhase.failed
                      ? 'Try again'
                      : 'Start enrollment'),
            ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: state.isBusy
                ? null
                : () {
                    ref
                        .read(enrollmentControllerProvider(widget.userId)
                            .notifier)
                        .reset();
                    context.pop();
                  },
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
