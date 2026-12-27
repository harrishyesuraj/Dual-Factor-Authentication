import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../models.dart';

class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});
  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final _employeeIdController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _employeeIdController.dispose();
    super.dispose();
  }

  Future<void> _onStart() async {
    final employeeId = _employeeIdController.text.trim();
    if (employeeId.isEmpty) {
      setState(() => _validationError = 'Enter your employee ID');
      return;
    }
    setState(() => _validationError = null);
    final settings = await ref.read(appSettingsProvider.future);
    ref.read(apiClientProvider).baseUrl = settings.backendBaseUrl;
    await ref
        .read(authFlowControllerProvider.notifier)
        .start(employeeId, settings.deviceId);
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(authFlowControllerProvider);
    final busy = flow.status == AuthFlowStatus.starting;
    final startError =
        flow.status == AuthFlowStatus.error && flow.sessionId == null
            ? flow.message
            : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Dual-Factor Access')),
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
                const SizedBox(height: 32),
                const Icon(Icons.lock_person, size: 72),
                const SizedBox(height: 16),
                Text(
                  'Verify your identity to open the door',
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _employeeIdController,
                  decoration: InputDecoration(
                    labelText: 'Employee ID',
                    errorText: _validationError,
                    border: const OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _onStart(),
                ),
                const SizedBox(height: 16),
                if (startError != null) ...[
                  Text(startError,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                  const SizedBox(height: 12),
                ],
                FilledButton(
                  onPressed: busy ? null : _onStart,
                  child: busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Start'),
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => context.push('/settings'),
                      icon: const Icon(Icons.settings),
                      label: const Text('Settings'),
                    ),
                    TextButton.icon(
                      onPressed: () => context.push('/admin/login'),
                      icon: const Icon(Icons.admin_panel_settings),
                      label: const Text('Admin'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
