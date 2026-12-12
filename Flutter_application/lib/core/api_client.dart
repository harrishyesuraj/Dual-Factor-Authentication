import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'api_models.dart';
import 'failures.dart';

/// Typed HTTP client for the operator/auth API.
///
/// Timeouts: connect 5s, receive 15s, upload send 30s. No interceptors
/// are installed, so request/response bodies are never logged (and
/// multipart frames are never logged anywhere).
class ApiClient {
  ApiClient({required this.baseUrl, Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options
      ..connectTimeout = const Duration(seconds: 5)
      ..receiveTimeout = const Duration(seconds: 15)
      ..sendTimeout = const Duration(seconds: 30);
  }

  /// Mutable so Settings can repoint the client without rebuilding the
  /// provider graph.
  String baseUrl;
  final Dio _dio;

  Dio get dio => _dio;

  void dispose() => _dio.close(force: true);

  String _url(String path) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$base$path';
  }

  Future<T> _call<T>(
    Future<Response<dynamic>> Function() request,
    T Function(Map<String, dynamic> json) parse,
  ) async {
    final Response<dynamic> response;
    try {
      response = await request();
    } on DioException catch (e) {
      throw _mapDio(e);
    }
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw const ParseFailure('Expected a JSON object from the server');
    }
    return parse(data);
  }

  Failure _mapDio(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const TimeoutFailure('The server took too long to respond');
      case DioExceptionType.badResponse:
        final statusCode = e.response?.statusCode ?? 0;
        return HttpFailure(statusCode, _detailCode(e.response?.data) ?? 'HTTP_$statusCode');
      case DioExceptionType.connectionError:
        return const NetworkFailure('Cannot reach the server');
      default:
        // Dio surfaces body-decoding failures (e.g. invalid JSON with a
        // JSON content type) as `unknown` with the decoder error attached.
        if (e.error is FormatException) {
          return const ParseFailure('Unexpected server response');
        }
        return NetworkFailure('Network error (${e.type.name})');
    }
  }

  String? _detailCode(dynamic data) {
    if (data is Map && data['detail'] is String) return data['detail'] as String;
    return null;
  }

  Future<HealthStatus> health() => _call(
        () => _dio.get<dynamic>(_url('/health')),
        HealthStatus.fromJson,
      );

  Future<StartResponse> start(String employeeId, String deviceId) => _call(
        () => _dio.post<dynamic>(
          _url('/api/auth/start'),
          data: {'employee_id': employeeId, 'device_id': deviceId},
        ),
        StartResponse.fromJson,
      );

  Future<AuthStatus> status(String sessionId) => _call(
        () => _dio.get<dynamic>(_url('/api/auth/$sessionId/status')),
        AuthStatus.fromJson,
      );

  Future<CancelResponse> cancel(String sessionId) => _call(
        () => _dio.post<dynamic>(_url('/api/auth/$sessionId/cancel')),
        CancelResponse.fromJson,
      );

  Future<FaceChallenge> faceChallenge(String sessionId) => _call(
        () => _dio.post<dynamic>(
          _url('/api/auth/$sessionId/face/challenge'),
          data: <String, dynamic>{},
        ),
        FaceChallenge.fromJson,
      );

  /// Uploads frames as multipart field `frames`, in capture order.
  /// The backend keys challenges by session_id (no challenge_id field).
  Future<FaceVerifyResult> faceVerify(
    String sessionId,
    List<Uint8List> frames,
  ) {
    final form = FormData();
    for (var i = 0; i < frames.length; i++) {
      form.files.add(MapEntry(
        'frames',
        MultipartFile.fromBytes(
          frames[i],
          filename: 'frame_$i.jpg',
          contentType: DioMediaType('image', 'jpeg'),
        ),
      ));
    }
    return _call(
      () => _dio.post<dynamic>(
        _url('/api/auth/$sessionId/face/verify'),
        data: form,
      ),
      FaceVerifyResult.fromJson,
    );
  }
}
