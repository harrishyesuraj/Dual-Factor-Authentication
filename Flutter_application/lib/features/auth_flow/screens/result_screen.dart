import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../models.dart';

class ResultScreen extends ConsumerWidget {
  const ResultScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(authFlowControllerProvider);
    final (icon, title, body) = switch (flow.status) {
      AuthFlowStatus.granted => (
          Icons.check_circle,
          'Access granted - the device has been authorized',
          'The reader authorized access. You can pass through now.'
        ),
      AuthFlowStatus.denied => (
          Icons.cancel,
          'Access denied',
          flow.message ?? 'Access was denied.'
        ),
      AuthFlowStatus.expired => (
          Icons.timer_off,
          'Session expired',
          flow.message ?? 'This session expired. Please start again.'
        ),
      AuthFlowStatus.cancelled => (
          Icons.do_not_disturb,
          'Cancelled',
          'This session was cancelled.'
        ),
      _ => (
          Icons.help,
          'No result yet',
          'Complete verification to see your result here.'
        ),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Result')),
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
                Icon(icon, size: 96),
                const SizedBox(height: 24),
                Text(title,
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                Text(body, textAlign: TextAlign.center,
                    maxLines: 3, overflow: TextOverflow.ellipsis),
                FilledButton(
                  onPressed: () {
                    ref.read(authFlowControllerProvider.notifier).reset();
                    context.go('/');
                  },
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
