import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/failures.dart';
import 'admin_models.dart';

/// Friendly message for admin API failures. 409/404 backend details are
/// plain sentences and are shown as-is; 422 (validation array detail)
/// maps to a generic check-your-input message.
String adminErrorMessage(Object error) {
  if (error is HttpFailure) {
    switch (error.statusCode) {
      case 401:
        return 'Session expired. Please log in again.';
      case 403:
        return 'Admin access required';
      case 409:
      case 404:
        return _isSentence(error.code) ? error.code : 'That already exists / was not found.';
      case 422:
        return 'Please check the entered values and try again.';
      case 503:
        return 'Face verification is temporarily unavailable. Please try again later.';
      default:
        return error.message;
    }
  }
  if (error is Failure) return error.message;
  return error.toString();
}

bool _isSentence(String code) => code.contains(' ');

/// HTTP client for the admin API (`/api/admin/...`).
///
/// The bearer token lives only in memory: it is read per-request via
/// [tokenProvider] and set as a header on each call (never stored in
/// `dio.options`, never persisted, never logged). A 401 on any
/// authenticated call invokes [onUnauthorized]; a 403 invokes
/// [onForbidden]. Login itself never triggers those callbacks.
class AdminApiClient {
  AdminApiClient({
    required this.baseUrlProvider,
    required this.tokenProvider,
    this.onUnauthorized,
    this.onForbidden,
    Dio? dio,
  }) : _dio = dio ?? Dio() {
    _dio.options
      ..connectTimeout = const Duration(seconds: 5)
      ..receiveTimeout = const Duration(seconds: 15)
      ..sendTimeout = const Duration(seconds: 30);
  }

  final String Function() baseUrlProvider;
  final String? Function() tokenProvider;
  final void Function()? onUnauthorized;
  final void Function()? onForbidden;
  final Dio _dio;

  Dio get dio => _dio;
  void dispose() => _dio.close(force: true);

  String _url(String path) {
    final base = baseUrlProvider();
    final trimmed = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    return '$trimmed$path';
  }

  Options _authOptions() {
    final token = tokenProvider();
    if (token == null || token.isEmpty) return Options();
    return Options(headers: {'Authorization': 'Bearer $token'});
  }

  Future<T> _call<T>(
    Future<Response<dynamic>> Function() request,
    T Function(Map<String, dynamic> json) parse, {
    bool authenticated = true,
  }) async {
    final Response<dynamic> response;
    try {
      response = await request();
    } on DioException catch (e) {
      final failure = _mapDio(e);
      if (authenticated && failure is HttpFailure) {
        if (failure.statusCode == 401) onUnauthorized?.call();
        if (failure.statusCode == 403) onForbidden?.call();
      }
      throw failure;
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
        return HttpFailure(
            statusCode, _detailCode(e.response?.data) ?? 'HTTP_$statusCode');
      case DioExceptionType.connectionError:
        return const NetworkFailure('Cannot reach the server');
      default:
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

  // ---- auth ---------------------------------------------------------

  Future<AdminLoginResponse> login(String employeeId, String password) =>
      _call(
        () => _dio.post<dynamic>(
          _url('/api/admin/login'),
          data: {'employee_id': employeeId, 'password': password},
        ),
        AdminLoginResponse.fromJson,
        authenticated: false,
      );

  // ---- users --------------------------------------------------------

  Future<UserListPage> listUsers() => _call(
        () => _dio.get<dynamic>(_url('/api/admin/users'),
            options: _authOptions()),
        UserListPage.fromJson,
      );

  Future<AdminUser> getUser(String userId) => _call(
        () => _dio.get<dynamic>(_url('/api/admin/users/$userId'),
            options: _authOptions()),
        AdminUser.fromJson,
      );

  Future<AdminUser> createUser({
    required String employeeId,
    required String name,
    required String role,
    String? password,
  }) {
    final data = <String, dynamic>{
      'employee_id': employeeId,
      'name': name,
      'role': role,
    };
    if (password != null && password.isNotEmpty) {
      data['password'] = password;
    }
    return _call(
      () => _dio.post<dynamic>(
        _url('/api/admin/users'),
        options: _authOptions(),
        data: data,
      ),
      AdminUser.fromJson,
    );
  }

  /// Sends ONLY the fields that changed (name and/or status).
  Future<AdminUser> patchUser(
    String userId, {
    String? name,
    String? status,
  }) {
    final data = <String, dynamic>{};
    if (name != null) data['name'] = name;
    if (status != null) data['status'] = status;
    return _call(
      () => _dio.patch<dynamic>(
        _url('/api/admin/users/$userId'),
        options: _authOptions(),
        data: data,
      ),
      AdminUser.fromJson,
    );
  }

  // ---- cards --------------------------------------------------------

  Future<CardListPage> listCards(String userId) => _call(
        () => _dio.get<dynamic>(_url('/api/admin/users/$userId/cards'),
            options: _authOptions()),
        CardListPage.fromJson,
      );

  Future<AdminCard> createCard(String userId, String cardUid) => _call(
        () => _dio.post<dynamic>(
          _url('/api/admin/users/$userId/cards'),
          options: _authOptions(),
          data: {'card_uid': cardUid},
        ),
        AdminCard.fromJson,
      );

  /// Patch is keyed by card UID, not card_id.
  Future<AdminCard> patchCard(String cardUid, String status) => _call(
        () => _dio.patch<dynamic>(
          _url('/api/admin/cards/$cardUid'),
          options: _authOptions(),
          data: {'status': status},
        ),
        AdminCard.fromJson,
      );

  // ---- devices ------------------------------------------------------

  Future<DeviceListPage> listDevices() => _call(
        () => _dio.get<dynamic>(_url('/api/admin/devices'),
            options: _authOptions()),
        DeviceListPage.fromJson,
      );

  Future<DeviceCreation> createDevice(String deviceId, String name) =>
      _call<DeviceCreation>(
        () => _dio.post<dynamic>(
          _url('/api/admin/devices'),
          options: _authOptions(),
          data: {'device_id': deviceId, 'name': name},
        ),
        (j) => DeviceCreation(
          DeviceInfo.fromJson(j),
          IssuedSecret.fromCreateJson(j),
        ),
      );

  Future<DeviceInfo> patchDevice(String deviceId, String status) => _call(
        () => _dio.patch<dynamic>(
          _url('/api/admin/devices/$deviceId'),
          options: _authOptions(),
          data: {'status': status},
        ),
        DeviceInfo.fromJson,
      );

  Future<IssuedSecret> rotateDeviceSecret(String deviceId) => _call(
        () => _dio.post<dynamic>(
          _url('/api/admin/devices/$deviceId/rotate-secret'),
          options: _authOptions(),
          data: <String, dynamic>{},
        ),
        IssuedSecret.fromRotateJson,
      );

  Future<CardCapture> startCardCapture(String deviceId) => _call(
        () => _dio.post<dynamic>(
          _url('/api/admin/devices/$deviceId/card-capture'),
          options: _authOptions(),
          data: <String, dynamic>{},
        ),
        CardCapture.fromJson,
      );

  Future<CardCapture> getCardCapture(String captureId) => _call(
        () => _dio.get<dynamic>(
          _url('/api/admin/card-capture/$captureId'),
          options: _authOptions(),
        ),
        CardCapture.fromJson,
      );

  Future<void> cancelCardCapture(String captureId) async {
    await _dio.post<dynamic>(
      _url('/api/admin/card-capture/$captureId/cancel'),
      options: _authOptions(),
      data: <String, dynamic>{},
    );
  }

  Future<ResetResult> resetAdmin({
    required String confirmPhrase,
    required String password,
    required bool wipeLogs,
    required bool wipeDevices,
  }) => _call(
        () => _dio.post<dynamic>(
          _url('/api/admin/reset'),
          options: _authOptions(),
          data: {
            'confirm_phrase': confirmPhrase,
            'password': password,
            'wipe_logs': wipeLogs,
            'wipe_devices': wipeDevices,
          },
        ),
        ResetResult.fromJson,
      );

  // ---- logs ---------------------------------------------------------

  Future<LogPage> listLogs({
    String? userId,
    String? deviceId,
    String? result,
    String? reason,
    int limit = 50,
    int offset = 0,
  }) =>
      _call(
        () => _dio.get<dynamic>(
          _url('/api/admin/logs'),
          options: _authOptions(),
          queryParameters: {
            if (userId != null && userId.isNotEmpty) 'user_id': userId,
            if (deviceId != null && deviceId.isNotEmpty)
              'device_id': deviceId,
            if (result != null && result.isNotEmpty) 'result': result,
            if (reason != null && reason.isNotEmpty) 'reason': reason,
            'limit': limit,
            'offset': offset,
          },
        ),
        LogPage.fromJson,
      );

  // ---- face enrollment ---------------------------------------------

  Future<FaceEnrollmentStatus> faceStatus(String userId) => _call(
        () => _dio.get<dynamic>(_url('/api/admin/users/$userId/face'),
            options: _authOptions()),
        FaceEnrollmentStatus.fromJson,
      );

  /// All-or-nothing enrollment: 201 on success, otherwise a single
  /// HTTP error whose detail is the reason code. Multipart field name
  /// is `frames`, files `frame_<i>.jpg` (as face verify).
  Future<FaceEnrollResult> enrollFace(
    String userId,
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
        _url('/api/admin/users/$userId/face/enroll'),
        options: _authOptions(),
        data: form,
      ),
      FaceEnrollResult.fromJson,
    );
  }

  Future<FaceDeleteResult> deleteFace(String userId) => _call(
        () => _dio.delete<dynamic>(_url('/api/admin/users/$userId/face'),
            options: _authOptions()),
        FaceDeleteResult.fromJson,
      );
}
