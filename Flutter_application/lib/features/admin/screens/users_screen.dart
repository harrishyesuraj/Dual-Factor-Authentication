import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../admin_api_client.dart';
import '../admin_widgets.dart';

String? validateEmployeeId(String value) {
  if (value.trim().isEmpty) return 'Employee ID is required';
  if (value.trim().length > 64) return 'Employee ID is too long (max 64)';
  return null;
}

String? validateUserName(String value) {
  if (value.trim().isEmpty) return 'Name is required';
  if (value.trim().length > 128) return 'Name is too long (max 128)';
  return null;
}

String? validateOptionalPassword(String value) {
  if (value.isEmpty) return null;
  if (value.length < 8) return 'Password must be at least 8 characters';
  return null;
}

class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});
  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  final _searchController = TextEditingController();
  String _statusFilter = 'all';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _refresh() => ref.invalidate(adminUsersProvider);

  Future<void> _createUser() async {
    final employeeController = TextEditingController();
    final nameController = TextEditingController();
    final passwordController = TextEditingController();
    var role = 'operator';
    String? formError;
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Create user'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                TextField(
                  controller: employeeController,
                  decoration: const InputDecoration(
                    labelText: 'Employee ID',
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
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Role',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'operator', child: Text('Operator')),
                    DropdownMenuItem(value: 'admin', child: Text('Admin')),
                  ],
                  onChanged: (v) => setState(() => role = v ?? 'operator'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password (optional)',
                    helperText: 'At least 8 characters when set',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (formError != null) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(formError!,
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
                final empError = validateEmployeeId(employeeController.text);
                final nameError = validateUserName(nameController.text);
                final pwError =
                    validateOptionalPassword(passwordController.text);
                final error = empError ?? nameError ?? pwError;
                if (error != null) {
                  setState(() => formError = error);
                  return;
                }
                try {
                  await ref.read(adminClientProvider).createUser(
                        employeeId: employeeController.text.trim(),
                        name: nameController.text.trim(),
                        role: role,
                        password: passwordController.text.isEmpty
                            ? null
                            : passwordController.text,
                      );
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(true);
                  }
                } catch (e) {
                  setState(() => formError = adminErrorMessage(e));
                } finally {
                  passwordController.clear();
                }
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    employeeController.dispose();
    nameController.dispose();
    passwordController.dispose();
    if (created == true) {
      _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User created')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(adminEpochProvider);
    final spacing = ref.watch(adminSessionControllerProvider);
    if (!spacing.isLoggedIn) {
      return const AdminEmptyView('Please sign in as an admin.');
    }
    final usersAsync = ref.watch(adminUsersProvider);
    return usersAsync.when(
      loading: () => const AdminLoadingView(),
      error: (e, _) => AdminErrorView(error: e, onRetry: _refresh),
      data: (users) {
        final query = _searchController.text.trim().toLowerCase();
        final visible = users.where((u) {
          final statusOk = _statusFilter == 'all' ||
              (_statusFilter == 'active' && u.isActive) ||
              (_statusFilter == 'disabled' && !u.isActive);
          final queryOk = query.isEmpty ||
              u.name.toLowerCase().contains(query) ||
              u.employeeId.toLowerCase().contains(query);
          return statusOk && queryOk;
        }).toList();
        return Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: TextField(
                    controller: _searchController,
                    decoration: const InputDecoration(
                      labelText: 'Search by name or employee ID',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                 Padding(
                   padding: const EdgeInsets.symmetric(horizontal: 16),
                   child: Wrap(
                     spacing: 8,
                     children: [
                       for (final f in const [
                         ('all', 'All'),
                         ('active', 'Active'),
                         ('disabled', 'Inactive'),
                       ])
                         Padding(
                           padding: const EdgeInsets.only(right: 8),
                           child: FilterChip(
                             label: Text(f.$2),
                             selected: _statusFilter == f.$1,
                             onSelected: (_) =>
                                 setState(() => _statusFilter = f.$1),
                           ),
                         ),
                     ],
                   ),
                 ),
                const SizedBox(height: 8),
                Expanded(
                  child: visible.isEmpty
                      ? const AdminEmptyView(
                          'No users match. Create a user with the + button.')
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final u = visible[i];
                            return ListTile(
                              leading: CircleAvatar(
                                child: Text(u.name.isEmpty
                                    ? '?'
                                    : u.name[0].toUpperCase()),
                              ),
                              title: Row(
                                children: [
                                  Flexible(child: Text(u.name)),
                                  if (u.isInactive) ...[
                                    const SizedBox(width: 8),
                                    const Chip(
                                      key: Key('user-inactive-badge'),
                                      avatar: Icon(Icons.block, size: 14),
                                      label: Text('Inactive'),
                                    ),
                                  ],
                                ],
                              ),
                               subtitle: Text(
                                   '${u.employeeId} • ${u.role} • ${u.isInactive ? 'Inactive' : 'Active'}',
                                   maxLines: 1,
                                   overflow: TextOverflow.ellipsis),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () =>
                                  context.push('/admin/users/${u.userId}'),
                            );
                          },
                        ),
                ),
              ],
            ),
            Positioned(
              right: 16,
              bottom: 16,
              child: FloatingActionButton(
                tooltip: 'Create user',
                onPressed: _createUser,
                child: const Icon(Icons.add),
              ),
            ),
          ],
        );
      },
    );
  }
}
