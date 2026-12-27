import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart';
import '../controller.dart';

class RfidWaitScreen extends ConsumerStatefulWidget {
  const RfidWaitScreen({super.key});
  @override
  ConsumerState<RfidWaitScreen> createState() => _RfidWaitScreenState();
}

class _RfidWaitScreenState extends ConsumerState<RfidWaitScreen>
    with WidgetsBindingObserver {
  late final AuthFlowController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(authFlowControllerProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.pausePolling();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = ref.read(authFlowControllerProvider.notifier);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      controller.pausePolling();
    } else if (state == AppLifecycleState.resumed) {
      controller.resumePolling();
    }
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(authFlowControllerProvider);
    final controller = ref.read(authFlowControllerProvider.notifier);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await controller.cancel();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Scan your card')),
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
                  const Icon(Icons.nfc, size: 96),
                  const SizedBox(height: 24),
                  Text(
                    'Scan your RFID card at the reader',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  if (flow.secondsLeft != null) ...[
                    Text(
                      '${flow.secondsLeft}',
                      key: const Key('seconds-left'),
                      style: Theme.of(context).textTheme.displayMedium,
                      textAlign: TextAlign.center,
                    ),
                    const Text('seconds left', textAlign: TextAlign.center),
                  ],
                  if (flow.message != null) ...[
                    const SizedBox(height: 12),
                    Text(flow.message!, textAlign: TextAlign.center,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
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
