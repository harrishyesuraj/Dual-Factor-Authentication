import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';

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

void main() {
  group('AdminApiClient reset', () {
    test('resetAdmin parses deleted counts and kept_admins', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'deleted': {
            'users': 5,
            'cards': 12,
            'face_templates': 3,
            'auth_attempts': 100,
            'access_logs': 250,
            'devices': 2,
          },
          'kept_admins': 1,
        }, 200);
      });
      final result = await client.resetAdmin(
        confirmPhrase: 'DELETE EVERYTHING',
        password: 'secret',
        wipeLogs: true,
        wipeDevices: false,
      );
      expect(result.deletedUsers, 5);
      expect(result.deletedCards, 12);
      expect(result.deletedFaceTemplates, 3);
      expect(result.deletedAuthAttempts, 100);
      expect(result.deletedAccessLogs, 250);
      expect(result.deletedDevices, 2);
      expect(result.keptAdmins, 1);
      expect(result.totalDeleted, 372);
      expect(captured.method, 'POST');
      expect(captured.uri.path, '/api/admin/reset');
      final data = captured.data as Map;
      expect(data['confirm_phrase'], 'DELETE EVERYTHING');
      expect(data['password'], 'secret');
      expect(data['wipe_logs'], true);
      expect(data['wipe_devices'], false);
      expect(captured.headers['Authorization'], 'Bearer tok-123');
    });

    test('resetAdmin sends wipe defaults correctly', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'deleted': {
            'users': 0,
            'cards': 0,
            'face_templates': 0,
            'auth_attempts': 0,
            'access_logs': 0,
            'devices': 0,
          },
          'kept_admins': 2,
        }, 200);
      });
      await client.resetAdmin(
        confirmPhrase: 'DELETE EVERYTHING',
        password: 'secret',
        wipeLogs: false,
        wipeDevices: true,
      );
      final data = captured.data as Map;
      expect(data['wipe_logs'], false);
      expect(data['wipe_devices'], true);
    });

    test('resetAdmin 403 RESET_DISABLED fires onForbidden', () async {
      var forbidden = 0;
      final client = _client(
        (_) async => _json({'detail': 'RESET_DISABLED'}, 403),
        onForbidden: () => forbidden++,
      );
      await expectLater(
        client.resetAdmin(
          confirmPhrase: 'DELETE EVERYTHING',
          password: 'secret',
          wipeLogs: true,
          wipeDevices: false,
        ),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 403)),
      );
      expect(forbidden, 1);
    });

    test('resetAdmin 401 INVALID_PASSWORD fires onUnauthorized', () async {
      var unauthorized = 0;
      final client = _client(
        (_) async => _json({'detail': 'INVALID_PASSWORD'}, 401),
        onUnauthorized: () => unauthorized++,
      );
      await expectLater(
        client.resetAdmin(
          confirmPhrase: 'DELETE EVERYTHING',
          password: 'wrong',
          wipeLogs: true,
          wipeDevices: false,
        ),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 401)),
      );
      expect(unauthorized, 1);
    });

    test('resetAdmin 404 maps to HttpFailure', () async {
      final client = _client(
          (_) async => _json({'detail': 'Not found'}, 404));
      await expectLater(
        client.resetAdmin(
          confirmPhrase: 'DELETE EVERYTHING',
          password: 'secret',
          wipeLogs: true,
          wipeDevices: false,
        ),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 404)),
      );
    });

    test('resetAdmin 409 maps to HttpFailure', () async {
      final client = _client(
          (_) async => _json({'detail': 'Conflict'}, 409));
      await expectLater(
        client.resetAdmin(
          confirmPhrase: 'DELETE EVERYTHING',
          password: 'secret',
          wipeLogs: true,
          wipeDevices: false,
        ),
        throwsA(isA<HttpFailure>().having((f) => f.statusCode, 's', 409)),
      );
    });

    test('adminErrorMessage for RESET_DISABLED / INVALID_PASSWORD', () {
      expect(
        adminErrorMessage(const HttpFailure(403, 'RESET_DISABLED')),
        'Admin access required',
      );
      expect(
        adminErrorMessage(const HttpFailure(401, 'INVALID_PASSWORD')),
        'Session expired. Please log in again.',
      );
    });

    test('resetAdmin network error maps to NetworkFailure', () async {
      final client = _client(
        (_) async => throw Exception('Cannot connect'),
      );
      await expectLater(
        client.resetAdmin(
          confirmPhrase: 'DELETE EVERYTHING',
          password: 'secret',
          wipeLogs: true,
          wipeDevices: false,
        ),
        throwsA(isA<Failure>()),
      );
    });
  });
}
