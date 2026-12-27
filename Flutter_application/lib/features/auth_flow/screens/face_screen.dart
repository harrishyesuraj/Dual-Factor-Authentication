import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart';
import '../../camera/capture_plan.dart';
import '../models.dart';

class FaceScreen extends ConsumerWidget {
  const FaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(authFlowControllerProvider);
    final camera = ref.watch(cameraServiceProvider);
    final controller = ref.read(authFlowControllerProvider.notifier);

    Widget arrowWidget() {
      final direction = flow.direction;
      if (direction == null) return const SizedBox.shrink();
      final screenDir = arrowFor(direction, camera.previewIsMirrored);
      return Icon(
        key: const Key('turn-arrow'),
        screenDir == ScreenDirection.screenLeft
            ? Icons.arrow_back
            : Icons.arrow_forward,
        size: 48,
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await controller.cancel();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Face verification')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: MediaQuery.of(context).size.height - 48,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColoredBox(
                        color: Colors.black,
                        child: camera.previewWidget(
                          onRetry: flow.sessionId != null
                              ? controller.retryFace
                              : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      arrowWidget(),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          flow.prompt ?? 'Look straight at the camera',
                          style: Theme.of(context).textTheme.titleLarge,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (flow.status == AuthFlowStatus.uploading ||
                      flow.status == AuthFlowStatus.preparingChallenge)
                    const Center(child: CircularProgressIndicator()),
                  if (flow.status == AuthFlowStatus.faceFailed) ...[
                    Text(flow.message ?? 'Face verification failed.',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    if (flow.attemptsLeft != null)
                      Text('Attempts left: ${flow.attemptsLeft}',
                          textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: controller.retryFace,
                      child: const Text('Try again'),
                    ),
                  ],
                  if (flow.status == AuthFlowStatus.error) ...[
                    Text(flow.message ?? 'Something went wrong.',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 12),
                    if (flow.sessionId != null)
                      FilledButton(
                        onPressed: controller.retryFace,
                        child: const Text('Try again'),
                      ),
                  ],
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: controller.cancel,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
