import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_api_client.dart';

void showAdminError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(adminErrorMessage(error))),
  );
}

/// One-time device secret dialog. The secret is held only in this
/// dialog's local state; dismissing clears it (setState to empty) and
/// it is never stored in providers/models or logged.
Future<void> showIssuedSecretDialog(
  BuildContext context, {
  required String deviceId,
  required String secret,
}) {
  var shownSecret = secret;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Device secret — shown once'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text('Device: $deviceId'),
              const SizedBox(height: 12),
              SelectableText(
                shownSecret,
                key: const Key('issued-secret'),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              const Text(
                'Copy this secret now and store it safely (for example in '
                'the device firmware configuration). It will never be '
                'shown again — if it is lost, rotate the secret to issue '
                'a new one.',
               ),
             ],
           ),
         ),
         ),
        actions: [
          TextButton.icon(
            onPressed: shownSecret.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(
                        ClipboardData(text: shownSecret));
                    if (dialogContext.mounted) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(content: Text('Secret copied')),
                      );
                    }
                  },
            icon: const Icon(Icons.copy),
            label: const Text('Copy'),
          ),
          FilledButton(
            onPressed: () {
              setState(() => shownSecret = '');
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Done — I have saved it'),
          ),
        ],
      ),
    ),
  );
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Text(message),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

class AdminLoadingView extends StatelessWidget {
  const AdminLoadingView({super.key});
  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator());
}

class AdminEmptyView extends StatelessWidget {
  const AdminEmptyView(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center,
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      );
}

class AdminErrorView extends StatelessWidget {
  const AdminErrorView({required this.error, required this.onRetry, super.key});
  final Object error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(adminErrorMessage(error), textAlign: TextAlign.center,
                  maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}
