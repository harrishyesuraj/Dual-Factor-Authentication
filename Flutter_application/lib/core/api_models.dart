import 'failures.dart';

String _reqString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is String) return v;
  throw ParseFailure('Missing/invalid "$key" in server response');
}

String? _optString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is String) return v;
  throw ParseFailure('Invalid "$key" in server response');
}

int _reqInt(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is int) return v;
  if (v is num) return v.toInt();
  throw ParseFailure('Missing/invalid "$key" in server response');
}

class HealthStatus {
  const HealthStatus(this.status);
  final String status;
  factory HealthStatus.fromJson(Map<String, dynamic> j) =>
      HealthStatus(_reqString(j, 'status'));
}

class StartResponse {
  const StartResponse({required this.sessionId, required this.status, this.expiresAt});
  final String sessionId;
  final String status;
  final String? expiresAt;
  factory StartResponse.fromJson(Map<String, dynamic> j) => StartResponse(
        sessionId: _reqString(j, 'session_id'),
        status: _reqString(j, 'status'),
        expiresAt: _optString(j, 'expires_at'),
      );
}

class AuthStatus {
  const AuthStatus({
    required this.sessionId,
    required this.userId,
    required this.deviceId,
    required this.status,
    required this.faceResult,
    required this.rfidResult,
    required this.secondsLeft,
    required this.reason,
    this.expiresAt,
  });
  final String sessionId;
  final String userId;
  final String deviceId;
  final String status;
  final String faceResult;
  final String rfidResult;
  final int secondsLeft;
  final String reason;
  final String? expiresAt;

  factory AuthStatus.fromJson(Map<String, dynamic> j) => AuthStatus(
        sessionId: _reqString(j, 'session_id'),
        userId: _reqString(j, 'user_id'),
        deviceId: _reqString(j, 'device_id'),
        status: _reqString(j, 'status'),
        faceResult: _reqString(j, 'face_result'),
        rfidResult: _reqString(j, 'rfid_result'),
        secondsLeft: _reqInt(j, 'seconds_left'),
        reason: _reqString(j, 'reason'),
        expiresAt: _optString(j, 'expires_at'),
      );
}

class CancelResponse {
  const CancelResponse({required this.sessionId, required this.status});
  final String sessionId;
  final String status;
  factory CancelResponse.fromJson(Map<String, dynamic> j) => CancelResponse(
        sessionId: _reqString(j, 'session_id'),
        status: _reqString(j, 'status'),
      );
}

/// Face challenge. Note: the backend keys the challenge by session_id
/// in memory; there is NO challenge_id field in the real contract.
class FaceChallenge {
  const FaceChallenge({
    required this.sessionId,
    required this.mode,
    required this.direction,
    this.expiresAt,
    required this.ttlSeconds,
  });
  final String sessionId;
  final String mode; // "challenge" | "off"
  final String? direction; // "TURN_LEFT" | "TURN_RIGHT" | null when off
  final String? expiresAt;
  final int ttlSeconds;

  factory FaceChallenge.fromJson(Map<String, dynamic> j) => FaceChallenge(
        sessionId: _reqString(j, 'session_id'),
        mode: _reqString(j, 'mode'),
        direction: _optString(j, 'direction'),
        expiresAt: _optString(j, 'expires_at'),
        ttlSeconds: _reqInt(j, 'ttl_seconds'),
      );
}

/// A completed verify decision (backend returns these as HTTP 200 for
/// both pass and authentication failure).
class FaceVerifyResult {
  const FaceVerifyResult({
    required this.sessionId,
    required this.status,
    required this.passed,
    required this.faceResult,
    required this.reason,
    required this.attemptsLeft,
    this.expiresAt,
  });
  final String sessionId;
  final String status;
  final bool passed;
  final String faceResult;
  final String reason;
  final int attemptsLeft;
  final String? expiresAt;

  factory FaceVerifyResult.fromJson(Map<String, dynamic> j) {
    final passed = j['passed'];
    if (passed is! bool) {
      throw const ParseFailure('Missing/invalid "passed" in verify response');
    }
    return FaceVerifyResult(
      sessionId: _reqString(j, 'session_id'),
      status: _reqString(j, 'status'),
      passed: passed,
      faceResult: _reqString(j, 'face_result'),
      reason: _reqString(j, 'reason'),
      attemptsLeft: _reqInt(j, 'attempts_left'),
      expiresAt: _optString(j, 'expires_at'),
    );
  }
}
