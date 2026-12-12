import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/core/api_models.dart';
import 'package:flutter_application_1/core/failures.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int statusCode) => ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ApiClient _client(Future<ResponseBody> Function(RequestOptions) handler) {
  final dio = Dio()..httpClientAdapter = _FakeAdapter(handler);
  return ApiClient(baseUrl: 'http://test:8000', dio: dio);
}

Map<String, dynamic> _statusJson(String status, {String reason = '', int secondsLeft = 30}) =>
    {
      'session_id': 'AUTH_1',
      'user_id': 'USR_1',
      'device_id': 'ESP32_001',
      'status': status,
      'face_result': status == 'FACE_VERIFIED' || status == 'GRANTED' ? 'PASSED' : 'NOT_ATTEMPTED',
      'rfid_result': status == 'GRANTED' ? 'PASSED' : 'NOT_ATTEMPTED',
      'seconds_left': secondsLeft,
      'reason': reason,
      'expires_at': null,
    };

void main() {
  group('ApiClient parsing', () {
    test('health parses', () async {
      final client = _client((_) async => _json({'status': 'ok'}, 200));
      expect((await client.health()).status, 'ok');
    });

    test('start parses session', () async {
      final client = _client((_) async => _json(
          {'session_id': 'AUTH_1', 'status': 'PENDING_FACE', 'expires_at': null},
          200));
      final started = await client.start('E001', 'ESP32_001');
      expect(started.sessionId, 'AUTH_1');
      expect(started.status, 'PENDING_FACE');
    });

    test('status parses all fields', () async {
      final client = _client((_) async => _json(_statusJson('FACE_VERIFIED', secondsLeft: 42), 200));
      final status = await client.status('AUTH_1');
      expect(status.secondsLeft, 42);
      expect(status.faceResult, 'PASSED');
      expect(status.deviceId, 'ESP32_001');
    });

    test('cancel parses', () async {
      final client = _client((_) async =>
          _json({'session_id': 'AUTH_1', 'status': 'CANCELLED'}, 200));
      expect((await client.cancel('AUTH_1')).status, 'CANCELLED');
    });

    test('challenge parses direction and off mode', () async {
      var client = _client((_) async => _json({
            'session_id': 'AUTH_1',
            'mode': 'challenge',
            'direction': 'TURN_RIGHT',
            'expires_at': '2026-01-01T00:00:30+00:00',
            'ttl_seconds': 30,
          }, 200));
      final challenge = await client.faceChallenge('AUTH_1');
      expect(challenge.direction, 'TURN_RIGHT');
      expect(challenge.ttlSeconds, 30);

      client = _client((_) async => _json({
            'session_id': 'AUTH_1',
            'mode': 'off',
            'direction': null,
            'expires_at': null,
            'ttl_seconds': 0,
          }, 200));
      expect((await client.faceChallenge('AUTH_1')).direction, isNull);
    });

    test('verify passed decision parses (HTTP 200)', () async {
      final client = _client((_) async => _json({
            'session_id': 'AUTH_1',
            'status': 'FACE_VERIFIED',
            'passed': true,
            'face_result': 'PASSED',
            'reason': '',
            'attempts_left': 3,
            'expires_at': null,
          }, 200));
      final result = await client.faceVerify('AUTH_1', [Uint8List(3)]);
      expect(result.passed, isTrue);
      expect(result.faceResult, 'PASSED');
    });

    test('verify sends frames in capture order as field "frames"', () async {
      late RequestOptions captured;
      final client = _client((options) async {
        captured = options;
        return _json({
          'session_id': 'AUTH_1',
          'status': 'PENDING_FACE',
          'passed': false,
          'face_result': 'FAILED',
          'reason': 'FACE_NOT_RECOGNISED',
          'attempts_left': 2,
          'expires_at': null,
        }, 200);
      });
      final result = await client.faceVerify('AUTH_1', [
        Uint8List.fromList([1]),
        Uint8List.fromList([2]),
        Uint8List.fromList([3]),
      ]);
      expect(result.reason, 'FACE_NOT_RECOGNISED');
      expect(result.attemptsLeft, 2);
      final form = captured.data as FormData;
      expect(form.files.map((e) => e.key), ['frames', 'frames', 'frames']);
      expect(form.files.map((e) => e.value.filename),
          ['frame_0.jpg', 'frame_1.jpg', 'frame_2.jpg']);
    });
  });

  group('ApiClient error mapping', () {
    test('409 DEVICE_OFFLINE maps to HttpFailure with code', () async {
      final client = _client((_) async => _json({'detail': 'DEVICE_OFFLINE'}, 409));
      await expectLater(
        client.start('E001', 'ESP32_001'),
        throwsA(isA<HttpFailure>()
            .having((f) => f.statusCode, 'statusCode', 409)
            .having((f) => f.code, 'code', 'DEVICE_OFFLINE')),
      );
    });

    test('429, 503 and 413 codes map through', () async {
      for (final (status, code) in [
        (429, 'FACE_LOCKED_OUT'),
        (503, 'FACE_ENGINE_UNAVAILABLE'),
        (413, 'FRAME_TOO_LARGE'),
      ]) {
        final client = _client((_) async => _json({'detail': code}, status));
        await expectLater(
          client.faceVerify('AUTH_1', [Uint8List(1)]),
          throwsA(isA<HttpFailure>()
              .having((f) => f.statusCode, 'statusCode', status)
              .having((f) => f.code, 'code', code)),
        );
      }
    });

    test('connection error maps to NetworkFailure', () async {
      final client = _client((_) async => throw DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionError,
          ));
      await expectLater(client.health(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout maps to TimeoutFailure', () async {
      final client = _client((_) async => throw DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionTimeout,
          ));
      await expectLater(client.health(), throwsA(isA<TimeoutFailure>()));
    });

    test('non-JSON-object body maps to ParseFailure', () async {
      final client = _client((_) async => ResponseBody.fromString(
            'not json',
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType]
            },
          ));
      await expectLater(client.health(), throwsA(isA<ParseFailure>()));
    });

    test('missing fields map to ParseFailure', () async {
      final client = _client((_) async => _json({'status': 'ok'}, 200));
      await expectLater(client.status('AUTH_1'), throwsA(isA<ParseFailure>()));
      expect(const HealthStatus('ok').status, 'ok');
    });
  });
}
