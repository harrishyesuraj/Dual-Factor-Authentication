import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/card_uid.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  @override
  Future<ResponseBody> fetch(RequestOptions options,
          Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      handler(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int statusCode) => ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );

AdminApiClient _client(
  Future<ResponseBody> Function(RequestOptions) handler, {
  String? token = 'tok-123',
  void Function()? onUnauthorized,
  void Function()? onForbidden,
}) {
  final dio = Dio()..httpClientAdapter = _FakeAdapter(handler);
  return AdminApiClient(
    baseUrlProvider: () => 'http://test:8000',
    tokenProvider: () => token,
    onUnauthorized: onUnauthorized,
    onForbidden: onForbidden,
    dio: dio,
  );
}

Map<String, dynamic> _userJson() => {
      'user_id': 'USR_1',
      'employee_id': 'E001',
      'name': 'Ada Admin',
      'role': 'admin',
      'status': 'active',
      'created_at': '2026-01-01T00:00:00+00:00',
    };

Map<String, dynamic> _devicePublicJson() => {
      'device_id': 'ESP32_001',
      'name': 'Door lock',
      'status': 'active',
      'online': true,
      'last_seen': '2026-01-01T00:00:00+00:00',
      'last_relay_state': 'OFF',
      'last_ip': '192.168.1.20',
    };

void main() {
  group('AdminApiClient', () {
    test('login parses token response without Authorization header', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'access_token': 'tok-123',
          'token_type': 'bearer',
          'user_id': 'USR_1',
          'role': 'admin',
        }, 200);
      }, token: null);
      final result = await client.login('E001', 'secret-password');
      expect(result.accessToken, 'tok-123');
      expect(result.role, 'admin');
      expect(captured.uri.path, '/api/admin/login');
      expect((captured.data as Map)['employee_id'], 'E001');
      // Login never sends a stored token.
      expect(captured.headers['Authorization'], isNull);
    });

    test('authenticated calls send Bearer token per-request', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({'items': [_userJson()], 'total': 1}, 200);
      });
      final page = await client.listUsers();
      expect(page.items.single.employeeId, 'E001');
      expect(page.total, 1);
      expect(captured.headers['Authorization'], 'Bearer tok-123');
      expect(captured.method, 'GET');
    });

    test('401 on authenticated call fires onUnauthorized, login 401 does not',
        () async {
      var unauthorized = 0;
      final failing = _client(
        (_) async => _json({'detail': 'Invalid credentials'}, 401),
        onUnauthorized: () => unauthorized++,
      );
      await expectLater(
        failing.listUsers(),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 401)),
      );
      expect(unauthorized, 1);

      await expectLater(
        failing.login('E001', 'wrong'),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 401)),
      );
      expect(unauthorized, 1); // unchanged by login
    });

    test('403 fires onForbidden; 409 sentence maps through', () async {
      var forbidden = 0;
      final client403 = _client(
        (_) async => _json({'detail': 'Admin required'}, 403),
        onForbidden: () => forbidden++,
      );
      await expectLater(client403.listDevices(), throwsA(isA<HttpFailure>()));
      expect(forbidden, 1);
      expect(adminErrorMessage(const HttpFailure(403, 'X')),
          'Admin access required');

      final client409 =
          _client((_) async => _json({'detail': 'Employee already exists'}, 409));
      try {
        await client409.createUser(
            employeeId: 'E001', name: 'Ada', role: 'operator');
        fail('expected throw');
      } on HttpFailure catch (e) {
        expect(adminErrorMessage(e), 'Employee already exists');
      }
    });

    test('422 array detail maps to HTTP_422 + friendly validation message',
        () async {
      final client = _client((_) async => _json({
            'detail': [
              {'loc': ['body', 'card_uid'], 'msg': 'pattern mismatch'}
            ]
          }, 422));
      try {
        await client.createCard('USR_1', 'bad');
        fail('expected throw');
      } on HttpFailure catch (e) {
        expect(e.statusCode, 422);
        expect(e.code, 'HTTP_422');
        expect(adminErrorMessage(e),
            'Please check the entered values and try again.');
      }
    });

    test('patchUser sends only changed fields', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json(_userJson(), 200);
      });
      await client.patchUser('USR_1', status: 'disabled');
      final data = captured.data as Map;
      expect(captured.method, 'PATCH');
      expect(data, {'status': 'disabled'});
      expect(data.containsKey('name'), isFalse);
    });

    test('createCard normalizes via caller; patchCard keys by UID', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'card_id': 'CARD_1',
          'user_id': 'USR_1',
          'card_uid': 'A1B2C3D4',
          'status': 'active',
          'created_at': null,
        }, 200);
      });
      await client.createCard('USR_1', normalizeCardUid('a1:b2-c3 d4'));
      expect(captured.uri.path, '/api/admin/users/USR_1/cards');
      expect((captured.data as Map)['card_uid'], 'A1B2C3D4');

      await client.patchCard('A1B2C3D4', 'disabled');
      expect(captured.uri.path, '/api/admin/cards/A1B2C3D4');
      expect(captured.method, 'PATCH');
    });

    test('createDevice parses one-time secret; list device has no secret',
        () async {
      final createdJson = {..._devicePublicJson(), 'secret': 'one-time-1'};
      final clientCreate = _client((_) async => _json(createdJson, 201));
      final creation = await clientCreate.createDevice('ESP32_001', 'Door');
      expect(creation.device.deviceId, 'ESP32_001');
      expect(creation.issued.secret, 'one-time-1');

      final clientList = _client((_) async =>
          _json({'items': [_devicePublicJson()], 'total': 1}, 200));
      final page = await clientList.listDevices();
      expect(page.items.single.online, isTrue);
      expect(page.items.single.lastIp, '192.168.1.20');
    });

    test('rotateDeviceSecret parses issued secret', () async {
      final client = _client((_) async =>
          _json({'device_id': 'ESP32_001', 'secret': 'rotated-2'}, 200));
      final issued = await client.rotateDeviceSecret('ESP32_001');
      expect(issued.secret, 'rotated-2');
    });

    test('listLogs sends filters + limit/offset and parses page', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'items': [
            {
              'id': 7,
              'timestamp': '2026-01-01T00:00:00+00:00',
              'user_id': 'USR_1',
              'device_id': 'ESP32_001',
              'session_id': 'AUTH_1',
              'card_uid': 'A1B2C3D4',
              'face_result': 'PASSED',
              'rfid_result': 'PASSED',
              'result': 'GRANTED',
              'reason': null,
              'source_ip': '192.168.1.5',
            }
          ],
          'total': 1,
          'limit': 50,
          'offset': 0,
        }, 200);
      });
      final page = await client.listLogs(
          userId: 'USR_1', result: 'GRANTED', limit: 50, offset: 0);
      expect(page.items.single.result, 'GRANTED');
      expect(captured.queryParameters['user_id'], 'USR_1');
      expect(captured.queryParameters['result'], 'GRANTED');
      expect(captured.queryParameters['limit'], 50);
      expect(captured.queryParameters.containsKey('device_id'), isFalse);
    });

    test('enrollFace sends multipart field "frames" in order', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json(
            {'user_id': 'USR_1', 'enrolled': true, 'created_at': '2026-01-01'},
            201);
      });
      final result = await client.enrollFace('USR_1', [
        Uint8List.fromList([1]),
        Uint8List.fromList([2]),
      ]);
      expect(result.enrolled, isTrue);
      expect(captured.uri.path, '/api/admin/users/USR_1/face/enroll');
      final form = captured.data as FormData;
      expect(form.files.map((e) => e.key), ['frames', 'frames']);
      expect(form.files.map((e) => e.value.filename),
          ['frame_0.jpg', 'frame_1.jpg']);
      expect(captured.headers['Authorization'], 'Bearer tok-123');
    });

    test('enroll DUPLICATE_FACE 409 maps with generic message (no user named)',
        () async {
      final client = _client(
          (_) async => _json({'detail': 'DUPLICATE_FACE'}, 409));
      try {
        await client.enrollFace('USR_1', [Uint8List(1)]);
        fail('expected throw');
      } on HttpFailure catch (e) {
        expect(e.code, 'DUPLICATE_FACE');
        final msg = adminErrorMessage(e);
        expect(msg, isNot(contains('USR_')));
      }
    });

    test('face status + delete parse', () async {
      var call = 0;
      final client = _client((_) async {
        call++;
        return call == 1
            ? _json({'user_id': 'USR_1', 'enrolled': true, 'created_at': 'x'}, 200)
            : _json({'user_id': 'USR_1', 'enrolled': false, 'deleted': true}, 200);
      });
      expect((await client.faceStatus('USR_1')).enrolled, isTrue);
      final deleted = await client.deleteFace('USR_1');
      expect(deleted.enrolled, isFalse);
      expect(deleted.deleted, isTrue);
    });
  });

  group('card UID', () {
    test('normalize strips separators and uppercases', () {
      expect(normalizeCardUid('a1:b2-c3 d4'), 'A1B2C3D4');
      expect(normalizeCardUid('  a1b2c3d4e5f60708  '), 'A1B2C3D4E5F60708');
    });
    test('validates 8/14/20 hex lengths only', () {
      expect(isValidCardUid('A1B2C3D4'), isTrue);
      expect(isValidCardUid('A1B2C3D4E5F607'), isTrue); // 14
      expect(isValidCardUid('A1B2C3D4E5F60708A1B2'), isTrue); // 20
      expect(isValidCardUid('A1B2C3'), isFalse);
      expect(isValidCardUid('ZZZZZZZZ'), isFalse);
      expect(validateCardUid(''), isNotNull);
      expect(validateCardUid('a1b2c3d4'), isNull);
    });
  });
}
