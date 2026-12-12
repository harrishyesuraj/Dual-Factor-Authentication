import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/admin_session.dart';
import 'package:dio/dio.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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

AdminSessionController _controllerWith(
  Future<ResponseBody> Function(RequestOptions) handler, {
  required List<DateTime> clockTimes,
  void Function()? onCleared,
}) {
  final dio = Dio()..httpClientAdapter = _Adapter(handler);
  late AdminSessionController controller;
  final client = AdminApiClient(
    baseUrlProvider: () => 'http://test:8000',
    tokenProvider: () => controller.currentState.token,
    onUnauthorized: () => controller.handleUnauthorized(),
    onForbidden: () => controller.handleForbidden(),
    dio: dio,
  );
  var tick = 0;
  controller = AdminSessionController(
    client: client,
    clock: () => clockTimes[tick < clockTimes.length ? tick++ : clockTimes.length - 1],
    onSessionCleared: onCleared,
  );
  return controller;
}

void main() {
  group('AdminSessionController', () {
    test('admin login stores token in memory only', () async {
      var cleared = 0;
      final clockTimes = [DateTime(2026, 1, 1, 12)];
      final controller = _controllerWith(
        (_) async => _json({
          'access_token': 'tok',
          'token_type': 'bearer',
          'user_id': 'USR_1',
          'role': 'admin',
        }, 200),
        clockTimes: clockTimes,
        onCleared: () => cleared++,
      );
      await controller.login('E001', 'pw');
      expect(controller.state.isLoggedIn, isTrue);
      expect(controller.state.token, 'tok');
      expect(controller.state.userId, 'USR_1');
      expect(cleared, 0);
    });

    test('operator login is rejected as Admin access required, token not stored',
        () async {
      final controller = _controllerWith(
        (_) async => _json({
          'access_token': 'op-tok',
          'token_type': 'bearer',
          'user_id': 'USR_2',
          'role': 'operator',
        }, 200),
        clockTimes: [DateTime(2026)],
      );
      await controller.login('E002', 'pw');
      expect(controller.state.isLoggedIn, isFalse);
      expect(controller.state.token, isNull);
      expect(controller.state.message, 'Admin access required');
    });

    test('401 login shows Invalid employee ID or password', () async {
      final controller = _controllerWith(
        (_) async => _json({'detail': 'Invalid credentials'}, 401),
        clockTimes: [DateTime(2026)],
      );
      await controller.login('E001', 'wrong');
      expect(controller.state.message, 'Invalid employee ID or password');
      expect(controller.state.isLoggedIn, isFalse);
    });

    test('401 on admin call clears session + bumps epoch callback', () async {
      var cleared = 0;
      final controller = _controllerWith(
        (options) async {
          if (options.uri.path.endsWith('/login')) {
            return _json({
              'access_token': 'tok',
              'token_type': 'bearer',
              'user_id': 'USR_1',
              'role': 'admin',
            }, 200);
          }
          return _json({'detail': 'token expired'}, 401);
        },
        clockTimes: [DateTime(2026)],
        onCleared: () => cleared++,
      );
      await controller.login('E001', 'pw');
      expect(controller.state.isLoggedIn, isTrue);
      await expectLater(
          controller.client.listUsers(), throwsA(isA<HttpFailure>()));
      expect(controller.state.isLoggedIn, isFalse);
      expect(controller.state.token, isNull);
      expect(controller.state.message, contains('Session expired'));
      expect(cleared, 1);
    });

    test('403 on admin call clears with Admin access required', () async {
      final controller = _controllerWith(
        (options) async {
          if (options.uri.path.endsWith('/login')) {
            return _json({
              'access_token': 'tok',
              'token_type': 'bearer',
              'user_id': 'USR_1',
              'role': 'admin',
            }, 200);
          }
          return _json({'detail': 'forbidden'}, 403);
        },
        clockTimes: [DateTime(2026)],
      );
      await controller.login('E001', 'pw');
      await expectLater(
          controller.client.listDevices(), throwsA(isA<HttpFailure>()));
      expect(controller.state.message, 'Admin access required');
      expect(controller.state.isLoggedIn, isFalse);
    });

    test('background >5min auto-logs out; <5min keeps session', () async {
      final t0 = DateTime(2026, 1, 1, 12);
      final times = <DateTime>[
        t0, // pause #1 (short)
        t0.add(const Duration(minutes: 4)), // resume #1
        t0.add(const Duration(minutes: 4)), // pause #2
        t0.add(const Duration(minutes: 10)), // resume #2 (>5 after pause2)
      ];
      var cleared = 0;
      final controller = _controllerWith(
        (_) async => _json({
          'access_token': 'tok',
          'token_type': 'bearer',
          'user_id': 'USR_1',
          'role': 'admin',
        }, 200),
        clockTimes: times,
        onCleared: () => cleared++,
      );
      await controller.login('E001', 'pw');
      controller.onAppPaused();
      controller.onAppResumed();
      expect(controller.state.isLoggedIn, isTrue);
      expect(cleared, 0);

      controller.onAppPaused();
      controller.onAppResumed();
      expect(controller.state.isLoggedIn, isFalse);
      expect(controller.state.message, contains('Session expired'));
      expect(cleared, 1);
    });

    test('logout clears token', () async {
      final controller = _controllerWith(
        (_) async => _json({
          'access_token': 'tok',
          'token_type': 'bearer',
          'user_id': 'USR_1',
          'role': 'admin',
        }, 200),
        clockTimes: [DateTime(2026)],
      );
      await controller.login('E001', 'pw');
      controller.logout();
      expect(controller.state.isLoggedIn, isFalse);
      expect(controller.currentIdentityForTest, isNull);
    });
  });

  test('AdminLoginResponse parse sanity (type used by session)', () {
    final r = AdminLoginResponse.fromJson({
      'access_token': 't',
      'token_type': 'bearer',
      'user_id': 'U',
      'role': 'admin',
    });
    expect(r.role, 'admin');
  });
}
