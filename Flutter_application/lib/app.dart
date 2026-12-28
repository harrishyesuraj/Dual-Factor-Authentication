import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/api_client.dart';
import 'core/platform_defaults.dart';
import 'features/admin/admin_providers.dart';
import 'features/admin/enrollment_controller.dart';
import 'features/admin/screens/admin_login_screen.dart';
import 'features/admin/screens/admin_shell.dart';
import 'features/admin/screens/maintenance_screen.dart';
import 'features/admin/screens/devices_screen.dart';
import 'features/admin/screens/face_enroll_screen.dart';
import 'features/admin/screens/logs_screen.dart';
import 'features/admin/screens/user_detail_screen.dart';
import 'features/admin/screens/users_screen.dart';
import 'features/auth_flow/controller.dart';
import 'features/auth_flow/models.dart';
import 'features/auth_flow/repository.dart';
import 'features/auth_flow/screens/face_screen.dart';
import 'features/auth_flow/screens/result_screen.dart';
import 'features/auth_flow/screens/rfid_wait_screen.dart';
import 'features/auth_flow/screens/welcome_screen.dart';
import 'features/camera/camera_service.dart';
import 'features/camera/frame_processor.dart';
import 'features/dev_tools/dev_tools_screen.dart';
import 'features/settings/settings_model.dart';
import 'features/settings/settings_repository.dart';
import 'features/settings/settings_screen.dart';
import 'features/setup/setup_screen.dart';

export 'features/admin/admin_providers.dart';

final settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) => SettingsRepository());

final cameraServiceProvider =
    Provider<CameraService>((ref) => CameraServiceImpl());

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(baseUrl: defaultBaseUrl());
  ref.onDispose(client.dispose);
  return client;
});

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => ApiAuthRepository(ref.watch(apiClientProvider)),
);

final appSettingsProvider = FutureProvider<AppSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).load(),
);

final authFlowControllerProvider =
    StateNotifierProvider<AuthFlowController, AuthFlowState>((ref) {
  return AuthFlowController(
    repository: ref.watch(authRepositoryProvider),
    camera: ref.watch(cameraServiceProvider),
    loadSettings: () => ref.read(settingsRepositoryProvider).load(),
  );
});

// ---- admin ----------------------------------------------------------

final enrollmentControllerProvider =
    StateNotifierProvider.family<EnrollmentController, EnrollmentState, String>(
        (ref, userId) {
  return EnrollmentController(
    camera: ref.watch(cameraServiceProvider),
    processFn: processFramesDefault,
    enrollFn: (frames) =>
        ref.read(adminClientProvider).enrollFace(userId, frames),
    loadCameraSettings: () async {
      final settings = await ref.read(settingsRepositoryProvider).load();
      return (settings.cameraName, settings.flipUploadedFrames);
    },
  );
});

String? routeForStatus(AuthFlowStatus status) => switch (status) {
      AuthFlowStatus.preparingChallenge ||
      AuthFlowStatus.capturing ||
      AuthFlowStatus.uploading ||
      AuthFlowStatus.faceFailed ||
      AuthFlowStatus.faceVerified =>
        '/face',
      AuthFlowStatus.awaitingCard => '/rfid',
      AuthFlowStatus.granted ||
      AuthFlowStatus.denied ||
      AuthFlowStatus.expired ||
      AuthFlowStatus.cancelled =>
        '/result',
      _ => null,
    };

// settingsCompleted provider re-exported there

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/',
      redirect: (context, state) {
        final location = state.uri.path;
        // Setup wizard gate.
        final setupDone = ref.watch(setupCompletedProvider);
        if (!setupDone && location != '/setup') return '/setup';
        if (setupDone && location == '/setup') return '/';
        // Admin guard (login page is the only public admin route).
      if (location.startsWith('/admin')) {
        if (location == '/admin/login') return null;
        final session = ref.read(adminSessionControllerProvider);
        if (!session.isLoggedIn) return '/admin/login';
        if (location == '/admin') return '/admin/users';
        return null;
      }
      final flow = ref.read(authFlowControllerProvider);
      final target = routeForStatus(flow.status);
      if (target == null || target == location) return null;
      return target;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/setup', builder: (_, _) => const SetupScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
          path: '/dev-tools', builder: (_, _) => const DevToolsScreen()),
      GoRoute(path: '/face', builder: (_, _) => const FaceScreen()),
      GoRoute(path: '/rfid', builder: (_, _) => const RfidWaitScreen()),
      GoRoute(path: '/result', builder: (_, _) => const ResultScreen()),
      GoRoute(
          path: '/admin/login',
          builder: (_, _) => const AdminLoginScreen()),
      ShellRoute(
        builder: (context, state, child) => AdminShell(child: child),
        routes: [
          GoRoute(path: '/admin/users', builder: (_, _) => const UsersScreen()),
          GoRoute(
            path: '/admin/users/:userId',
            builder: (_, state) =>
                UserDetailScreen(userId: state.pathParameters['userId']!),
          ),
          GoRoute(
            path: '/admin/users/:userId/enroll',
            builder: (_, state) =>
                FaceEnrollScreen(userId: state.pathParameters['userId']!),
          ),
          GoRoute(
              path: '/admin/devices',
              builder: (_, _) => const DevicesScreen()),
          GoRoute(path: '/admin/logs', builder: (_, _) => const LogsScreen()),
GoRoute(path: '/admin/maintenance', builder: (_, _) => const MaintenanceScreen()),
        ],
      ),
    ],
  );
  ref.listen<AuthFlowState>(authFlowControllerProvider, (_, _) {
    router.refresh();
  });
  ref.listen<bool>(setupCompletedProvider, (_, _) {
    router.refresh();
  });
  ref.listen<AdminSessionState>(adminSessionControllerProvider, (_, _) {
    router.refresh();
  });
  ref.listen<AsyncValue<AppSettings>>(appSettingsProvider, (_, next) {
    next.whenData((s) => ref.read(apiClientProvider).baseUrl = s.backendBaseUrl);
  });
  ref.onDispose(router.dispose);
  return router;
});

/// App-lifecycle hook: records backgrounding for the admin
/// auto-logout (>5 min in background clears the session).
class AdminLifecycleObserver extends ConsumerStatefulWidget {
  const AdminLifecycleObserver({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<AdminLifecycleObserver> createState() =>
      _AdminLifecycleObserverState();
}

class _AdminLifecycleObserverState extends ConsumerState<AdminLifecycleObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = ref.read(adminSessionControllerProvider.notifier);
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        controller.onAppPaused();
      case AppLifecycleState.resumed:
        controller.onAppResumed();
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class DualFactorApp extends ConsumerWidget {
  const DualFactorApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Dual-Factor Access',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) =>
          AdminLifecycleObserver(child: child ?? const SizedBox.shrink()),
    );
  }
}
