import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import 'admin_login_screen.dart';

const _destinations = [
  (path: '/admin/users', icon: Icons.people, label: 'Users'),
  (path: '/admin/devices', icon: Icons.door_front_door, label: 'Devices'),
  (path: '/admin/logs', icon: Icons.fact_check, label: 'Logs'),
  (path: '/admin/maintenance', icon: Icons.build, label: 'Maintenance'),
];

int _indexForLocation(String location) {
  for (var i = 0; i < _destinations.length; i++) {
    if (location.startsWith(_destinations[i].path)) return i;
  }
  return 0;
}

/// Shell around the admin sections: navigation rail at >=800px wide,
/// bottom navigation below that. Logout clears the in-memory session
/// (token is never persisted).
class AdminShell extends ConsumerWidget {
  const AdminShell({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = GoRouterState.of(context).uri.path;
    final index = _indexForLocation(location);
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final session = ref.watch(adminSessionControllerProvider);

    void goTo(int i) => context.go(_destinations[i].path);

    Future<void> logout() async {
      ref.read(adminSessionControllerProvider.notifier).logout();
      await ref.read(cameraServiceProvider).dispose();
      if (context.mounted) context.go('/');
    }

    final body = wide
        ? Row(
            children: [
              NavigationRail(
                selectedIndex: index,
                onDestinationSelected: goTo,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final d in _destinations)
                    NavigationRailDestination(
                      icon: Icon(d.icon),
                      label: Text(d.label),
                    ),
                ],
                trailing: Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: IconButton(
                        tooltip: 'Log out',
                        onPressed: logout,
                        icon: const Icon(Icons.logout),
                      ),
                    ),
                  ),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: child),
            ],
          )
        : child;

    return Scaffold(
      appBar: AppBar(
        title: Text('Admin — ${_destinations[index].label}'),
        actions: [
          if (session.employeeId != null)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  child: Text(
                    session.employeeId!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Log out',
            onPressed: logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: goTo,
              destinations: [
                for (final d in _destinations)
                  NavigationDestination(icon: Icon(d.icon), label: d.label),
              ],
            ),
    );
  }
}

/// Route guard helper: returns the redirect target for admin routes.
String? adminRedirect(WidgetRef ref, String location) {
  if (!location.startsWith('/admin')) return null;
  if (location == '/admin/login') return null;
  final session = ref.read(adminSessionControllerProvider);
  if (!session.isLoggedIn) return '/admin/login';
  if (location == '/admin') return '/admin/users';
  return null;
}

/// Convenience builder used by routes that guard on login inside the
/// shell (login screen has no shell).
Widget guardedAdmin(WidgetRef ref, Widget child) {
  final session = ref.watch(adminSessionControllerProvider);
  if (!session.isLoggedIn) return const AdminLoginScreen();
  return child;
}
