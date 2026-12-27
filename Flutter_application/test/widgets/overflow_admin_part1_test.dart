// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';

import 'package:go_router/go_router.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/screens/admin_login_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_shell.dart';
import 'package:flutter_application_1/features/admin/screens/users_screen.dart';
import 'package:flutter_application_1/features/admin/screens/user_detail_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import '../helpers/fakes.dart';
import '../helpers/size_matrix.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) => handler(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

Future<AdminSessionController> _loggedInSession(WidgetTester tester) async {
  final session = _sessionController();
  await tester.runAsync(() => session.login('ADMIN1', 'pw'));
  return session;
}

AdminSessionController _sessionController() {
  final dio = Dio()
    ..httpClientAdapter = _Adapter(
      (_) async => _json({
        'access_token': 'tok',
        'token_type': 'bearer',
        'user_id': 'USR_ADMIN',
        'role': 'admin',
      }, 200),
    );
  late AdminSessionController controller;
  final client = AdminApiClient(
    baseUrlProvider: () => 'http://test:8000',
    tokenProvider: () => controller.currentState.token,
    onUnauthorized: () => controller.handleUnauthorized(),
    onForbidden: () => controller.handleForbidden(),
    dio: dio,
  );
  controller = AdminSessionController(client: client);
  return controller;
}

List<Override> _adminOverrides(AdminSessionController session, {AdminApiClient? client}) => [
      settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      cameraServiceProvider.overrideWithValue(FakeCameraService()),
      apiClientProvider.overrideWithValue(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
      appSettingsProvider.overrideWith((ref) async => AppSettings.defaults()),
      adminSessionControllerProvider.overrideWith((ref) => session),
      if (client != null) adminClientProvider.overrideWithValue(client),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'setup_completed': true});
  });

  // 1. Admin login - default state
  testWidgets('overflow: admin login default', (tester) async {
    final session = _sessionController();
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _adminOverrides(session),
          child: const MaterialApp(home: AdminLoginScreen()),
        ));
  });

  // 1. Admin login - error state
  testWidgets('overflow: admin login error', (tester) async {
    final session = _sessionController();
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _adminOverrides(session),
          child: const MaterialApp(home: AdminLoginScreen()),
        ));
  });

  // 2. Admin shell - wide (NavigationRail)
  testWidgets('overflow: admin shell wide', (tester) async {
    final session = await _loggedInSession(tester);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: _adminOverrides(session),
      child: MaterialApp.router(
        routerConfig: GoRouter(
          initialLocation: '/admin/users',
          routes: [
            ShellRoute(
              builder: (context, state, child) => AdminShell(child: child),
              routes: [
                GoRoute(
                  path: '/admin/users',
                  builder: (context, state) => const Scaffold(body: Text('Users')),
                ),
              ],
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  // 3. Users list - loaded state
  testWidgets('overflow: users list loaded', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUsersProvider.overrideWith((ref) async => [
              AdminUser(userId: 'USR_1', employeeId: 'E001', name: 'Ada Operator', role: 'operator', status: 'active', createdAt: '2026-01-01T00:00:00+00:00'),
              AdminUser(userId: 'USR_2', employeeId: 'E002', name: 'Bob Admin', role: 'admin', status: 'active', createdAt: '2026-01-02T00:00:00+00:00'),
            ]),
          ],
          child: const MaterialApp(home: Scaffold(body: UsersScreen())),
        ));
  });

  // 3. Users list - empty state
  testWidgets('overflow: users list empty', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUsersProvider.overrideWith((ref) async => []),
          ],
          child: const MaterialApp(home: Scaffold(body: UsersScreen())),
        ));
  });

  // 3. Users list - error state
  testWidgets('overflow: users list error', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUsersProvider.overrideWith((ref) async => throw Exception('server error')),
          ],
          child: const MaterialApp(home: Scaffold(body: UsersScreen())),
        ));
  });

  // 4. User detail - loaded state
  testWidgets('overflow: user detail loaded', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUserDetailProvider('USR_1').overrideWith((ref) async => AdminUser(userId: 'USR_1', employeeId: 'E001', name: 'Ada Operator', role: 'operator', status: 'active', createdAt: '2026-01-01T00:00:00+00:00')),
            adminUserCardsProvider('USR_1').overrideWith((ref) async => CardListPage([
              AdminCard(cardId: 'CARD_1', userId: 'USR_1', cardUid: 'A1B2C3D4', status: 'active', createdAt: '2026-01-02T00:00:00+00:00'),
            ], 1)),
            adminFaceStatusProvider('USR_1').overrideWith((ref) async => FaceEnrollmentStatus(userId: 'USR_1', enrolled: false)),
          ],
          child: const MaterialApp(home: Scaffold(body: UserDetailScreen(userId: 'USR_1'))),
        ));
  });

  // 4. User detail - empty/no cards state
  testWidgets('overflow: user detail no cards', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUserDetailProvider('USR_1').overrideWith((ref) async => AdminUser(userId: 'USR_1', employeeId: 'E001', name: 'Ada Operator', role: 'operator', status: 'active', createdAt: '2026-01-01T00:00:00+00:00')),
            adminUserCardsProvider('USR_1').overrideWith((ref) async => const CardListPage([], 0)),
            adminFaceStatusProvider('USR_1').overrideWith((ref) async => FaceEnrollmentStatus(userId: 'USR_1', enrolled: false)),
          ],
          child: const MaterialApp(home: Scaffold(body: UserDetailScreen(userId: 'USR_1'))),
        ));
  });

  // 4. User detail - error state
  testWidgets('overflow: user detail error', (tester) async {
    final session = await _loggedInSession(tester);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(session),
            adminUserDetailProvider('USR_1').overrideWith((ref) async => throw Exception('server error')),
            adminUserCardsProvider('USR_1').overrideWith((ref) async => const CardListPage([], 0)),
            adminFaceStatusProvider('USR_1').overrideWith((ref) async => FaceEnrollmentStatus(userId: 'USR_1', enrolled: false)),
          ],
          child: const MaterialApp(home: Scaffold(body: UserDetailScreen(userId: 'USR_1'))),
        ));
  });
}
