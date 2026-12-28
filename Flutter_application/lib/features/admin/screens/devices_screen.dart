import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart';
import '../admin_api_client.dart';
import '../admin_widgets.dart';

String? validateNewDeviceId(String value) {
  if (value.trim().isEmpty) return 'Device ID is required';
  if (!RegExp(r'^[A-Za-z0-9_-]{1,32}$').hasMatch(value.trim())) {
    return 'Device ID must be 1-32 letters, digits, _ or -';
  }
  return null;
}

String? validateDeviceName(String value) {
  if (value.trim().isEmpty) return 'Name is required';
  if (value.trim().length > 128) return 'Name is too long (max 128)';
  return null;
}

class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  void _refresh(WidgetRef ref) => ref.invalidate(adminDevicesProvider);

  Future<void> _createDevice(BuildContext context, WidgetRef ref) async {
    final idController = TextEditingController();
    final nameController = TextEditingController();
    String? error;
    // The issued secret is only ever handed to the one-time dialog.
    String? createdDeviceId;
    String? createdSecret;
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Create device'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                TextField(
                  controller: idController,
                  decoration: const InputDecoration(
                    labelText: 'Device ID',
                    helperText: '1-32 letters, digits, _ or - (e.g. ESP32_001)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
                ],
            ],
          ),
        ),
      ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final idError = validateNewDeviceId(idController.text);
                final nameError = validateDeviceName(nameController.text);
                final validationError = idError ?? nameError;
                if (validationError != null) {
                  setState(() => error = validationError);
                  return;
                }
                try {
                  final result =
                      await ref.read(adminClientProvider).createDevice(
                            idController.text.trim(),
                            nameController.text.trim(),
                          );
                  createdDeviceId = result.issued.deviceId;
                  createdSecret = result.issued.secret;
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(true);
                  }
                } catch (e) {
                  setState(() => error = adminErrorMessage(e));
                }
              },
              child: const Text('Create device'),
            ),
          ],
        ),
      ),
    );
    idController.dispose();
    nameController.dispose();
    _refresh(ref);
    if (created == true &&
        createdDeviceId != null &&
        createdSecret != null &&
        context.mounted) {
      await showIssuedSecretDialog(
        context,
        deviceId: createdDeviceId!,
        secret: createdSecret!,
      );
    }
  }

  Future<void> _rotateSecret(
    BuildContext context,
    WidgetRef ref,
    String deviceId,
  ) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Rotate device secret?',
      message:
          'A new secret will be issued for $deviceId and the old one '
          'will stop working. Update the device firmware with the new '
          'secret right away.',
      confirmLabel: 'Rotate secret',
    );
    if (!ok) return;
    try {
      final issued =
          await ref.read(adminClientProvider).rotateDeviceSecret(deviceId);
      if (context.mounted) {
        await showIssuedSecretDialog(
          context,
          deviceId: issued.deviceId,
          secret: issued.secret,
        );
      }
    } catch (e) {
      if (context.mounted) showAdminError(context, e);
    }
  }

  Future<void> _setStatus(
    BuildContext context,
    WidgetRef ref,
    String deviceId,
    String status,
  ) async {
    try {
      await ref.read(adminClientProvider).patchDevice(deviceId, status);
      _refresh(ref);
    } catch (e) {
      if (context.mounted) showAdminError(context, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(adminEpochProvider);
    final devicesAsync = ref.watch(adminDevicesProvider);
    return devicesAsync.when(
      loading: () => const AdminLoadingView(),
      error: (e, _) => AdminErrorView(error: e, onRetry: () => _refresh(ref)),
      data: (page) => Stack(
        children: [
          if (page.items.isEmpty)
            const AdminEmptyView(
                'No devices yet. Create one with the + button.')
          else
            ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: page.items.length,
              itemBuilder: (context, i) {
                final d = page.items[i];
                return Card(
                  child: ListTile(
                    leading: Icon(
                      d.online ? Icons.door_front_door : Icons.door_sliding,
                      color: d.online ? Colors.green : null,
                    ),
                     title: Text('${d.name} (${d.deviceId})',
                         maxLines: 1,
                         overflow: TextOverflow.ellipsis),
                     subtitle: Text(
                       [
                         d.status,
                         d.online ? 'online' : 'offline',
                         if (d.lastSeen != null) 'last seen ${d.lastSeen}',
                         if (d.lastRelayState != null)
                           'relay ${d.lastRelayState}',
                         if (d.lastIp != null) d.lastIp!,
                       ].join(' • '),
                       maxLines: 2,
                       overflow: TextOverflow.ellipsis),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Device actions',
                      onSelected: (action) {
                        switch (action) {
                          case 'rotate':
                            _rotateSecret(context, ref, d.deviceId);
                          case 'toggle':
                            _setStatus(
                              context,
                              ref,
                              d.deviceId,
                              d.isActive ? 'disabled' : 'active',
                            );
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'rotate',
                          child: Text('Rotate secret'),
                        ),
                        PopupMenuItem(
                          value: 'toggle',
                          child: Text(d.isActive ? 'Disable' : 'Enable'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton(
              tooltip: 'Create device',
              onPressed: () => _createDevice(context, ref),
              child: const Icon(Icons.add),
            ),
          ),
        ],
      ),
    );
  }
}
