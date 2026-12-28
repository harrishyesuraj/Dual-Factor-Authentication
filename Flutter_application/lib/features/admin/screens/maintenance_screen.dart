// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../../../core/failures.dart';
import '../admin_api_client.dart';

class MaintenanceScreen extends ConsumerWidget {
  const MaintenanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Maintenance',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.warning_amber,
                            color: Theme.of(context).colorScheme.error),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text('Danger zone',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Reset all data deletes operators, cards, face templates, '
                      'sessions and (optionally) access logs and devices. '
                      'Admin accounts are kept.',
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Theme.of(context).colorScheme.error,
                          foregroundColor: Theme.of(context).colorScheme.onError,
                        ),
                        onPressed: () => _showResetDialog(context, ref),
                        icon: const Icon(Icons.delete_forever),
                        label: const Text('Reset all data'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showResetDialog(BuildContext context, WidgetRef ref) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _ResetDialog(ref: ref),
    );
  }
}

class _ResetDialog extends ConsumerStatefulWidget {
  const _ResetDialog({required this.ref});
  final WidgetRef ref;

  @override
  ConsumerState<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends ConsumerState<_ResetDialog> {
  final _phraseController = TextEditingController();
  final _passwordController = TextEditingController();
  var _wipeLogs = true;
  var _wipeDevices = false;
  var _resetSetup = false;
  String? _error;
  String? _success;
  bool _submitting = false;

  @override
  void dispose() {
    _phraseController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool get _phraseValid => _phraseController.text == 'DELETE EVERYTHING';
  bool get _passwordValid => _passwordController.text.isNotEmpty;
  bool get _canSubmit => _phraseValid && _passwordValid && !_submitting;

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _success = null;
      _submitting = true;
    });
    try {
      final result = await widget.ref.read(adminClientProvider).resetAdmin(
            confirmPhrase: _phraseController.text,
            password: _passwordController.text,
            wipeLogs: _wipeLogs,
            wipeDevices: _wipeDevices,
          );
      // Clear fields on success
      _phraseController.clear();
      _passwordController.clear();
      if (mounted) {
        setState(() {
          _success = 'Reset complete. Deleted: '
              '${result.deletedUsers} users, '
              '${result.deletedCards} cards, '
              '${result.deletedFaceTemplates} face templates, '
              '${result.deletedAuthAttempts} auth attempts, '
              '${result.deletedAccessLogs} access logs, '
              '${result.deletedDevices} devices. '
              'Kept ${result.keptAdmins} admin(s).';
          _submitting = false;
        });
      }
      // Invalidate all admin data providers
      widget.ref.invalidate(adminUsersProvider);
      widget.ref.invalidate(adminDevicesProvider);
      widget.ref.invalidate(adminLogsProvider(const LogsQuery()));
      widget.ref.invalidate(adminEpochProvider);
      // Clear setup if requested
      if (_resetSetup) {
        await widget.ref.read(settingsRepositoryProvider).clearSetupCompleted();
        if (mounted) context.go('/setup');
      }
    } on HttpFailure catch (e) {
      if (!mounted) return;
      if (e.code == 'RESET_DISABLED') {
        setState(() {
          _error = 'Reset is disabled on the server. Set '
              'ENABLE_ADMIN_RESET=true in backend/.env and restart the backend.';
          _submitting = false;
        });
      } else if (e.statusCode == 401) {
        setState(() {
          _error = 'Invalid password';
          _submitting = false;
        });
      } else {
        setState(() {
          _error = adminErrorMessage(e);
          _submitting = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = adminErrorMessage(e);
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reset all data'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This will permanently delete operators, cards, face templates, '
                'sessions and (optionally) access logs and devices. '
                'Admin accounts are kept.',
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: const Text('Also delete access logs'),
                value: _wipeLogs,
                onChanged: (v) => setState(() => _wipeLogs = v),
              ),
              SwitchListTile(
                title: const Text('Also delete devices'),
                subtitle: const Text(
                    'The ESP32 must be registered again.'),
                value: _wipeDevices,
                onChanged: (v) => setState(() => _wipeDevices = v),
              ),
              SwitchListTile(
                title: const Text('Also reset this app\'s first-time setup'),
                value: _resetSetup,
                onChanged: (v) => setState(() => _resetSetup = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phraseController,
                decoration: const InputDecoration(
                  labelText: 'Type "DELETE EVERYTHING" to confirm',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Admin password',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)),
              ],
              if (_success != null) ...[
                const SizedBox(height: 12),
                Text(_success!,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.primary)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: _canSubmit ? _submit : null,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Yes, Delete Everything'),
        ),
      ],
    );
  }
}
