import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/api_client.dart';
import 'core/platform_defaults.dart';
import 'features/auth_flow/controller.dart';
import 'features/auth_flow/models.dart';
import 'features/auth_flow/repository.dart';
import 'features/auth_flow/screens/face_screen.dart';
import 'features/auth_flow/screens/result_screen.dart';
import 'features/auth_flow/screens/rfid_wait_screen.dart';
import 'features/auth_flow/screens/welcome_screen.dart';
import 'features/camera/camera_service.dart';
import 'features/dev_tools/dev_tools_screen.dart';
import 'features/settings/settings_model.dart';
import 'features/settings/settings_repository.dart';
import 'features/settings/settings_screen.dart';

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

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/',
    redirect: (context, state) {
      final flow = ref.read(authFlowControllerProvider);
      final target = routeForStatus(flow.status);
      if (target == null || target == state.uri.path) return null;
      return target;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
          path: '/dev-tools', builder: (_, _) => const DevToolsScreen()),
      GoRoute(path: '/face', builder: (_, _) => const FaceScreen()),
      GoRoute(path: '/rfid', builder: (_, _) => const RfidWaitScreen()),
      GoRoute(path: '/result', builder: (_, _) => const ResultScreen()),
    ],
  );
  ref.listen<AuthFlowState>(authFlowControllerProvider, (_, _) {
    router.refresh();
  });
  ref.listen<AsyncValue<AppSettings>>(appSettingsProvider, (_, next) {
    next.whenData((s) => ref.read(apiClientProvider).baseUrl = s.backendBaseUrl);
  });
  ref.onDispose(router.dispose);
  return router;
});

class DualFactorApp extends ConsumerWidget {
  const DualFactorApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Dual-Factor Access',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
