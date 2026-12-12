import 'dart:typed_data';

import '../../core/api_client.dart';
import '../../core/api_models.dart';

abstract interface class AuthRepository {
  Future<StartResponse> start(String employeeId, String deviceId);
  Future<AuthStatus> status(String sessionId);
  Future<CancelResponse> cancel(String sessionId);
  Future<FaceChallenge> faceChallenge(String sessionId);
  Future<FaceVerifyResult> faceVerify(String sessionId, List<Uint8List> frames);
}

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._client);
  final ApiClient _client;

  @override
  Future<StartResponse> start(String employeeId, String deviceId) =>
      _client.start(employeeId, deviceId);

  @override
  Future<AuthStatus> status(String sessionId) => _client.status(sessionId);

  @override
  Future<CancelResponse> cancel(String sessionId) => _client.cancel(sessionId);

  @override
  Future<FaceChallenge> faceChallenge(String sessionId) =>
      _client.faceChallenge(sessionId);

  @override
  Future<FaceVerifyResult> faceVerify(
          String sessionId, List<Uint8List> frames) =>
      _client.faceVerify(sessionId, frames);
}
