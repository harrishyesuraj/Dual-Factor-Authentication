import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../admin_api_client.dart';
import '../admin_models.dart';
import '../admin_widgets.dart';
import '../card_uid.dart';
import 'users_screen.dart' show validateUserName;

class UserDetailScreen extends ConsumerStatefulWidget {
  const UserDetailScreen({required this.userId, super.key});
  final String userId;
  @override
  ConsumerState<UserDetailScreen> createState() => _UserDetailScreenState();
}

class _UserDetailScreenState extends ConsumerState<UserDetailScreen> {
  final _nameController = TextEditingController();
  bool _nameLoaded = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _refreshAll() {
    ref.invalidate(adminUserDetailProvider(widget.userId));
    ref.invalidate(adminUserCardsProvider(widget.userId));
    ref.invalidate(adminFaceStatusProvider(widget.userId));
    ref.invalidate(adminUsersProvider);
  }

  Future<void> _saveName(AdminUser user) async {
    final nameError = validateUserName(_nameController.text);
    if (nameError != null) {
      showAdminError(context, nameError);
      return;
    }
    final newName = _nameController.text.trim();
    if (newName == user.name) return;
    try {
      await ref
          .read(adminClientProvider)
          .patchUser(widget.userId, name: newName);
      _refreshAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Name updated')),
        );
      }
    } catch (e) {
      if (mounted) showAdminError(context, e);
    }
  }

  Future<void> _setUserStatus(AdminUser user, String status) async {
    try {
      await ref
          .read(adminClientProvider)
          .patchUser(widget.userId, status: status);
      _refreshAll();
    } catch (e) {
      if (mounted) showAdminError(context, e);
    }
  }

  /// Deactivate/Reactivate via PATCH {"status": "disabled"|"active"}
  /// (the backend contract; there is no DELETE and no is_active field).
  Future<void> _toggleUserActive(AdminUser user) async {
    final deactivate = user.isActive;
    final ok = await showConfirmDialog(
      context,
      title: deactivate ? 'Deactivate user?' : 'Reactivate user?',
      message: deactivate
          ? '${user.name} will no longer be able to sign in or pass '
              'face/RFID verification until reactivated.'
          : '${user.name} will be able to sign in and verify again.',
      confirmLabel: deactivate ? 'Deactivate user' : 'Reactivate user',
    );
    if (!ok) return;
    await _setUserStatus(user, deactivate ? 'disabled' : 'active');
  }

  Future<void> _addCard() async {
    final uidController = TextEditingController();
    String? error;
    final added = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Add card'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                TextField(
                  controller: uidController,
                  decoration: const InputDecoration(
                    labelText: 'Card UID',
                    helperText:
                        '8, 14 or 20 hex characters. Spaces, colons and '
                        'dashes are removed.',
                    border: OutlineInputBorder(),
                  ),
                  textCapitalization: TextCapitalization.characters,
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
                final validationError = validateCardUid(uidController.text);
                if (validationError != null) {
                  setState(() => error = validationError);
                  return;
                }
                try {
                  await ref.read(adminClientProvider).createCard(
                        widget.userId,
                        normalizeCardUid(uidController.text),
                      );
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(true);
                  }
                } catch (e) {
                  setState(() => error = adminErrorMessage(e));
                }
              },
              child: const Text('Add card'),
            ),
          ],
        ),
      ),
    );
    uidController.dispose();
    if (added == true) _refreshAll();
  }

  Future<void> _setCardStatus(AdminCard card, String status) async {
    try {
      await ref.read(adminClientProvider).patchCard(card.cardUid, status);
      _refreshAll();
    } catch (e) {
      if (mounted) showAdminError(context, e);
    }
  }

  /// Revoke/Reactivate via PATCH {"status": "disabled"|"active"} on
  /// the card UID. Revoked cards cannot be used for 2FA.
  Future<void> _toggleCardActive(AdminCard card) async {
    final revoke = card.isActive;
    final ok = await showConfirmDialog(
      context,
      title: revoke ? 'Revoke card?' : 'Reactivate card?',
      message: revoke
          ? 'Card ${card.cardUid} will no longer work for RFID '
              'verification until it is reactivated.'
          : 'Card ${card.cardUid} will work for RFID verification again.',
      confirmLabel: revoke ? 'Revoke card' : 'Reactivate card',
    );
    if (!ok) return;
    await _setCardStatus(card, revoke ? 'disabled' : 'active');
  }

  Future<void> _deleteFace() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete enrolled face?',
      message:
          'This user will no longer be able to pass face verification '
          'until a new face is enrolled.',
      confirmLabel: 'Delete face',
    );
    if (!ok) return;
    try {
      await ref.read(adminClientProvider).deleteFace(widget.userId);
      ref.invalidate(adminFaceStatusProvider(widget.userId));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enrolled face deleted')),
        );
      }
    } catch (e) {
      if (mounted) showAdminError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(adminEpochProvider);
    // Seed the name field from the loaded user (outside build data
    // assignment, which would notify listeners during build).
    ref.listen<AsyncValue<AdminUser>>(adminUserDetailProvider(widget.userId),
        (_, next) {
      next.whenData((user) {
        if (!_nameLoaded) {
          _nameLoaded = true;
          _nameController.text = user.name;
        }
      });
    });
    final userAsync = ref.watch(adminUserDetailProvider(widget.userId));
    final cardsAsync = ref.watch(adminUserCardsProvider(widget.userId));
    final faceAsync = ref.watch(adminFaceStatusProvider(widget.userId));

    return userAsync.when(
      loading: () => const AdminLoadingView(),
      error: (e, _) => AdminErrorView(error: e, onRetry: _refreshAll),
      data: (user) {
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(user.employeeId,
                      style: Theme.of(context).textTheme.headlineSmall),
                ),
                if (user.isInactive)
                  const Chip(
                    key: Key('user-inactive-badge'),
                    avatar: Icon(Icons.block, size: 16),
                    label: Text('Inactive'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                'Role: ${user.role} • Status: ${user.isInactive ? 'Inactive (disabled)' : 'Active'}'),
            if (user.createdAt != null) Text('Created: ${user.createdAt}'),
            const SizedBox(height: 24),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Full name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton(onPressed: () => _saveName(user), child: const Text('Save name')),
                if (user.isActive)
                  OutlinedButton(
                    key: const Key('deactivate-user-button'),
                    onPressed: () => _toggleUserActive(user),
                    child: const Text('Deactivate user'),
                  )
                else
                  OutlinedButton(
                    key: const Key('reactivate-user-button'),
                    onPressed: () => _toggleUserActive(user),
                    child: const Text('Reactivate user'),
                  ),
              ],
            ),
            const Divider(height: 40),
            Text('Face enrollment',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            faceAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(adminErrorMessage(e)),
              data: (face) => Text(face.enrolled
                  ? 'Enrolled${face.createdAt != null ? ' on ${face.createdAt}' : ''}.'
                  : 'No face enrolled.'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: () =>
                      context.push('/admin/users/${widget.userId}/enroll'),
                  icon: const Icon(Icons.face),
                  label: const Text('Enroll face'),
                ),
                OutlinedButton.icon(
                  onPressed: _deleteFace,
                  icon: const Icon(Icons.face_retouching_off_outlined),
                  label: const Text('Delete face'),
                ),
              ],
            ),
            const Divider(height: 40),
            Row(
              children: [
                Flexible(
                  child: Text('Cards',
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _addCard,
                  icon: const Icon(Icons.add_card),
                  label: const Text('Add card'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            cardsAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(adminErrorMessage(e)),
              data: (page) {
                if (page.items.isEmpty) {
                  return const Text('No cards assigned to this user yet.');
                }
                return Column(
                  children: [
                    for (final card in page.items)
                      Card(
                        child: ListTile(
                          leading: Icon(
                            Icons.credit_card,
                            color: card.isRevoked ? Colors.red : null,
                          ),
                           title: Text(card.cardUid,
                               style: TextStyle(
                                 fontFamily: 'monospace',
                                 color: card.isRevoked ? Colors.red : null,
                                 decoration: card.isRevoked
                                     ? TextDecoration.lineThrough
                                     : null,
                               ),
                               maxLines: 1,
                               overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${card.isRevoked ? 'Revoked' : 'Active'}${card.createdAt != null ? ' • added ${card.createdAt}' : ''}'),
                          trailing: TextButton(
                            key: Key(
                                'card-toggle-${card.cardUid}'),
                            onPressed: () => _toggleCardActive(card),
                            child: Text(
                                card.isActive ? 'Revoke' : 'Reactivate'),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }
}
