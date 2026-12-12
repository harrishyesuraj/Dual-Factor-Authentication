import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/screens/user_detail_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class _FakeBackend {
  String userStatus = 'active';
  String cardStatus = 'active';
  final patches = <(String, String, Object?)>[];

  Map<String, dynamic> _user() => {
        'user_id': 'USR_1',
        'employee_id': 'E001',
        'name': 'Ada Operator',
        'role': 'operator',
        'status': userStatus,
        'created_at': '2026-01-01T00:00:00+00:00',
      };

  Future<ResponseBody> handler(RequestOptions options) async {
    final path = options.uri.path;
    if (options.method == 'PATCH') {
      patches.add((options.method, path, options.data));
      final data = (options.data as Map).cast<String, dynamic>();
      if (path.contains('/cards/')) {
        cardStatus = data['status'] as String;
        return _json({
          'card_id': 'CARD_1',
          'user_id': 'USR_1',
          'card_uid': 'A1B2C3D4',
          'status': cardStatus,
          'created_at': null,
        }, 200);
      }
      userStatus = data['status'] as String;
      return _json(_user(), 200);
    }
    if (path.endsWith('/cards')) {
      return _json({
        'items': [
          {
            'card_id': 'CARD_1',
            'user_id': 'USR_1',
            'card_uid': 'A1B2C3D4',
            'status': cardStatus,
            'created_at': '2026-01-02T00:00:00+00:00',
          }
        ],
        'total': 1,
      }, 200);
    }
    if (path.endsWith('/face')) {
      return _json(
          {'user_id': 'USR_1', 'enrolled': false, 'created_at': null}, 200);
    }
    if (path.endsWith('/api/admin/users/USR_1')) {
      return _json(_user(), 200);
    }
    return _json({'detail': 'not found'}, 404);
  }
}

AdminApiClient _clientFor(_FakeBackend backend) {
  final dio = Dio()..httpClientAdapter = _Adapter(backend.handler);
  return AdminApiClient(
    baseUrlProvider: () => 'http://test:8000',
    tokenProvider: () => 'tok',
    dio: dio,
  );
}

AdminSessionController _loggedOutSession() {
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

/// Bounded settle: pump fixed steps instead of pumpAndSettle, which
/// never returns while an indeterminate progress indicator is visible.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<AdminSessionController> _loggedInSession(
    WidgetTester tester) async {
  final session = _loggedOutSession();
  await tester.runAsync(() => session.login('ADMIN1', 'pw'));
  return session;
}

Widget _host(_FakeBackend backend, AdminSessionController session) =>
    ProviderScope(
      overrides: [
        adminSessionControllerProvider.overrideWith((ref) => session),
        adminClientProvider.overrideWithValue(_clientFor(backend)),
      ],
      child: const MaterialApp(
        home: Scaffold(body: UserDetailScreen(userId: 'USR_1')),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Deactivate user: confirmation, PATCH status disabled, Inactive badge; '
      'then reactivate', (tester) async {
    final backend = _FakeBackend();
    final session = await _loggedInSession(tester);
    expect(session.state.isLoggedIn, isTrue);

    await tester.pumpWidget(_host(backend, session));
    await _settle(tester);

    expect(find.byKey(const Key('user-inactive-badge')), findsNothing);
    expect(find.text('Deactivate user'), findsOneWidget);

    // Cancel path: no PATCH sent.
    await tester.tap(find.text('Deactivate user'));
    await _settle(tester);
    expect(find.text('Deactivate user?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await _settle(tester);
    expect(backend.patches, isEmpty);

    // Confirm path.
    await tester.tap(find.text('Deactivate user'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Deactivate user'));
    await _settle(tester);

    expect(backend.patches, hasLength(1));
    expect(backend.patches.single.$2, '/api/admin/users/USR_1');
    expect(backend.patches.single.$3, {'status': 'disabled'});
    expect(backend.userStatus, 'disabled');
    expect(find.byKey(const Key('user-inactive-badge')), findsOneWidget);
    expect(find.text('Reactivate user'), findsOneWidget);

    // Reactivate.
    await tester.tap(find.text('Reactivate user'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Reactivate user'));
    await _settle(tester);
    expect(backend.patches, hasLength(2));
    expect(backend.patches.last.$3, {'status': 'active'});
    expect(find.byKey(const Key('user-inactive-badge')), findsNothing);
  });

  testWidgets('Revoke card: confirmation, PATCH cards/{uid} disabled, '
      'Revoked shown; then reactivate', (tester) async {
    final backend = _FakeBackend();
    final session = await _loggedInSession(tester);

    await tester.pumpWidget(_host(backend, session));
    await _settle(tester);

    expect(find.text('Revoke'), findsOneWidget);
    await tester.ensureVisible(find.text('Revoke'));
    await _settle(tester);
    await tester.tap(find.text('Revoke'));
    await _settle(tester);
    expect(find.text('Revoke card?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke card'));
    await _settle(tester);

    expect(backend.patches, hasLength(1));
    expect(backend.patches.single.$2, '/api/admin/cards/A1B2C3D4');
    expect(backend.patches.single.$3, {'status': 'disabled'});
    expect(find.textContaining('Revoked'), findsWidgets);
    expect(find.text('Reactivate'), findsOneWidget);

    await tester.ensureVisible(find.text('Reactivate'));
    await _settle(tester);
    await tester.tap(find.text('Reactivate'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Reactivate card'));
    await _settle(tester);
    expect(backend.patches, hasLength(2));
    expect(backend.patches.last.$3, {'status': 'active'});
    expect(find.text('Revoke'), findsOneWidget);
  });
}
