import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/admin_widgets.dart';
import 'package:flutter_application_1/features/admin/screens/admin_login_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import 'package:flutter_application_1/features/settings/settings_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fakes.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s,
          Future<void>? c) =>
      handler(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );

AdminSessionController _sessionController(String role) {
  final dio = Dio()
    ..httpClientAdapter = _Adapter(
      (_) async => _json({
        'access_token': 'secret-token-value',
        'token_type': 'bearer',
        'user_id': 'USR_1',
        'role': role,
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

List<Override> _settingsOverrides() => [
      setupCompletedProvider.overrideWith((ref) => true),
      settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      cameraServiceProvider.overrideWithValue(FakeCameraService()),
      apiClientProvider
          .overrideWithValue(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
      appSettingsProvider
          .overrideWith((ref) async => AppSettings.defaults()),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'setup_completed': true});
  });

  testWidgets('Settings at 320px wide has no overflow (dropdown expanded)',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _settingsOverrides(),
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(DropdownButtonFormField<String?>), findsOneWidget);
    // A RenderFlex overflow from a non-expanded dropdown would have
    // thrown above (takeException) at this 320px width.
  });

  testWidgets('Issued secret dialog shows once and clears on dismiss',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showIssuedSecretDialog(
                  context,
                  deviceId: 'ESP32_001',
                  secret: 'one-time-secret-xyz',
                ),
                child: const Text('create'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('create'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('issued-secret')), findsOneWidget);
    expect(find.text('one-time-secret-xyz'), findsOneWidget);

    await tester.tap(find.text('Done — I have saved it'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('issued-secret')), findsNothing);
    expect(find.text('one-time-secret-xyz'), findsNothing);
  });

  testWidgets('Admin login clears password field after submit',
      (tester) async {
    final controller = _sessionController('operator');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._settingsOverrides(),
          adminSessionControllerProvider.overrideWith((ref) => controller),
        ],
        child: const MaterialApp(home: AdminLoginScreen()),
      ),
    );
    await tester.pump();
    await tester.enterText(
        find.widgetWithText(TextField, 'Employee ID'), 'E002');
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'operator-pw');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    final passwordField =
        tester.widget<TextField>(find.widgetWithText(TextField, 'Password'));
    expect(passwordField.controller!.text, isEmpty);
    expect(find.text('Admin access required'), findsOneWidget);
    expect(controller.state.token, isNull);
  });

  test('admin token is never written to SharedPreferences', () async {
    final controller = _sessionController('admin');
    await controller.login('E001', 'pw');
    expect(controller.state.token, 'secret-token-value');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k != 'setup_completed'), isEmpty);
    expect(prefs.getKeys().toString(),
        isNot(contains('secret-token-value')));
  });

  testWidgets('Welcome screen has Admin button going to admin login',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _settingsOverrides(),
        child: const DualFactorApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Admin'), findsOneWidget);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Admin sign in'), findsOneWidget);
    expect(adminEpochProvider, isNotNull);
  });
}
