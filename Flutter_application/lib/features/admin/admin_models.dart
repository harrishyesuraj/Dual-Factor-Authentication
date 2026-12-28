import '../../core/failures.dart';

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

List<T> _items<T>(Map<String, dynamic> j, T Function(Map<String, dynamic>) parse) {
  final raw = j['items'];
  if (raw is! List) throw const ParseFailure('Missing "items" in list response');
  return [
    for (final e in raw)
      if (e is Map<String, dynamic>) parse(e) else throw const ParseFailure('Invalid list item'),
  ];
}

int _total(Map<String, dynamic> j, int fallback) {
  final v = j['total'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return fallback;
}

class AdminLoginResponse {
  const AdminLoginResponse({
    required this.accessToken,
    required this.tokenType,
    required this.userId,
    required this.role,
  });
  final String accessToken;
  final String tokenType;
  final String userId;
  final String role;
  factory AdminLoginResponse.fromJson(Map<String, dynamic> j) =>
      AdminLoginResponse(
        accessToken: _reqString(j, 'access_token'),
        tokenType: _reqString(j, 'token_type'),
        userId: _reqString(j, 'user_id'),
        role: _reqString(j, 'role'),
      );
}

class AdminUser {
  const AdminUser({
    required this.userId,
    required this.employeeId,
    required this.name,
    required this.role,
    required this.status,
    this.createdAt,
  });
  final String userId;
  final String employeeId;
  final String name;
  final String role; // operator | admin
  final String status; // active | disabled
  final String? createdAt;
  bool get isActive => status == 'active';

  /// Deactivated accounts (backend status `disabled`) show an
  /// Inactive badge and cannot sign in / verify.
  bool get isInactive => !isActive;

  factory AdminUser.fromJson(Map<String, dynamic> j) => AdminUser(
        userId: _reqString(j, 'user_id'),
        employeeId: _reqString(j, 'employee_id'),
        name: _reqString(j, 'name'),
        role: _reqString(j, 'role'),
        status: _reqString(j, 'status'),
        createdAt: _optString(j, 'created_at'),
      );
}

class UserListPage {
  const UserListPage(this.items, this.total);
  final List<AdminUser> items;
  final int total;
  factory UserListPage.fromJson(Map<String, dynamic> j) {
    final items = _items(j, AdminUser.fromJson);
    return UserListPage(items, _total(j, items.length));
  }
}

class AdminCard {
  const AdminCard({
    required this.cardId,
    required this.userId,
    required this.cardUid,
    required this.status,
    this.createdAt,
  });
  final String cardId;
  final String userId;
  final String cardUid;
  final String status;
  final String? createdAt;
  bool get isActive => status == 'active';

  /// Revoked cards (backend status `disabled`) cannot be used for 2FA.
  bool get isRevoked => !isActive;

  factory AdminCard.fromJson(Map<String, dynamic> j) => AdminCard(
        cardId: _reqString(j, 'card_id'),
        userId: _reqString(j, 'user_id'),
        cardUid: _reqString(j, 'card_uid'),
        status: _reqString(j, 'status'),
        createdAt: _optString(j, 'created_at'),
      );
}

class CardListPage {
  const CardListPage(this.items, this.total);
  final List<AdminCard> items;
  final int total;
  factory CardListPage.fromJson(Map<String, dynamic> j) {
    final items = _items(j, AdminCard.fromJson);
    return CardListPage(items, _total(j, items.length));
  }
}

/// Public device view. Deliberately has NO secret field: list/get
/// responses never contain one, and the model cannot leak it into state.
class DeviceInfo {
  const DeviceInfo({
    required this.deviceId,
    required this.name,
    required this.status,
    required this.online,
    this.lastSeen,
    this.lastRelayState,
    this.lastIp,
  });
  final String deviceId;
  final String name;
  final String status;
  final bool online;
  final String? lastSeen;
  final String? lastRelayState;
  final String? lastIp;
  bool get isActive => status == 'active';

  factory DeviceInfo.fromJson(Map<String, dynamic> j) => DeviceInfo(
        deviceId: _reqString(j, 'device_id'),
        name: _reqString(j, 'name'),
        status: _reqString(j, 'status'),
        online: j['online'] == true,
        lastSeen: _optString(j, 'last_seen'),
        lastRelayState: _optString(j, 'last_relay_state'),
        lastIp: _optString(j, 'last_ip'),
      );
}

class DeviceListPage {
  const DeviceListPage(this.items, this.total);
  final List<DeviceInfo> items;
  final int total;
  factory DeviceListPage.fromJson(Map<String, dynamic> j) {
    final items = _items(j, DeviceInfo.fromJson);
    return DeviceListPage(items, _total(j, items.length));
  }
}

/// One-time secret issuance (creation/rotation ONLY). The secret must
/// be shown once and dropped; it is never stored anywhere.
class IssuedSecret {
  const IssuedSecret({required this.deviceId, required this.secret});
  final String deviceId;
  final String secret;

  factory IssuedSecret.fromCreateJson(Map<String, dynamic> j) =>
      IssuedSecret(deviceId: _reqString(j, 'device_id'), secret: _reqString(j, 'secret'));
  factory IssuedSecret.fromRotateJson(Map<String, dynamic> j) =>
      IssuedSecret(deviceId: _reqString(j, 'device_id'), secret: _reqString(j, 'secret'));
}

class DeviceCreation {
  const DeviceCreation(this.device, this.issued);
  final DeviceInfo device;
  final IssuedSecret issued;
}

class AccessLogEntry {
  const AccessLogEntry({
    required this.id,
    this.timestamp,
    this.userId,
    this.deviceId,
    this.sessionId,
    this.cardUid,
    this.faceResult,
    this.rfidResult,
    required this.result,
    this.reason,
    this.sourceIp,
  });
  final int id;
  final String? timestamp;
  final String? userId;
  final String? deviceId;
  final String? sessionId;
  final String? cardUid;
  final String? faceResult;
  final String? rfidResult;
  final String result;
  final String? reason;
  final String? sourceIp;

  factory AccessLogEntry.fromJson(Map<String, dynamic> j) => AccessLogEntry(
        id: _reqInt(j, 'id'),
        timestamp: _optString(j, 'timestamp'),
        userId: _optString(j, 'user_id'),
        deviceId: _optString(j, 'device_id'),
        sessionId: _optString(j, 'session_id'),
        cardUid: _optString(j, 'card_uid'),
        faceResult: _optString(j, 'face_result'),
        rfidResult: _optString(j, 'rfid_result'),
        result: _reqString(j, 'result'),
        reason: _optString(j, 'reason'),
        sourceIp: _optString(j, 'source_ip'),
      );
}

class LogPage {
  const LogPage(this.items, this.total, this.limit, this.offset);
  final List<AccessLogEntry> items;
  final int total;
  final int limit;
  final int offset;
  factory LogPage.fromJson(Map<String, dynamic> j) {
    final items = _items(j, AccessLogEntry.fromJson);
    return LogPage(
      items,
      _total(j, items.length),
      j['limit'] is num ? (j['limit'] as num).toInt() : items.length,
      j['offset'] is num ? (j['offset'] as num).toInt() : 0,
    );
  }
}

class FaceEnrollmentStatus {
  const FaceEnrollmentStatus({
    required this.userId,
    required this.enrolled,
    this.createdAt,
  });
  final String userId;
  final bool enrolled;
  final String? createdAt;
  // NOTE: the backend returns no template count; enrolment is a single
  // averaged template per user.
  factory FaceEnrollmentStatus.fromJson(Map<String, dynamic> j) =>
      FaceEnrollmentStatus(
        userId: _reqString(j, 'user_id'),
        enrolled: j['enrolled'] == true,
        createdAt: _optString(j, 'created_at'),
      );
}

class FaceEnrollResult {
  const FaceEnrollResult({
    required this.userId,
    required this.enrolled,
    this.createdAt,
  });
  final String userId;
  final bool enrolled;
  final String? createdAt;
  factory FaceEnrollResult.fromJson(Map<String, dynamic> j) => FaceEnrollResult(
        userId: _reqString(j, 'user_id'),
        enrolled: j['enrolled'] == true,
        createdAt: _optString(j, 'created_at'),
      );
}

class CardCapture {
  const CardCapture({
    required this.captureId,
    required this.status,
    required this.secondsLeft,
    this.cardUid,
    this.alreadyRegistered = false,
  });
  final String captureId;
  final String status;
  final int secondsLeft;
  final String? cardUid;
  final bool alreadyRegistered;
  factory CardCapture.fromJson(Map<String, dynamic> j) => CardCapture(
        captureId: _reqString(j, 'capture_id'),
        status: _reqString(j, 'status'),
        secondsLeft: _reqInt(j, 'seconds_left'),
        cardUid: _optString(j, 'card_uid'),
        alreadyRegistered: j['already_registered'] == true,
      );
}
class FaceDeleteResult {
  const FaceDeleteResult({
    required this.userId,
    required this.enrolled,
    required this.deleted,
  });
  final String userId;
  final bool enrolled;
  final bool deleted;
  factory FaceDeleteResult.fromJson(Map<String, dynamic> j) =>
      FaceDeleteResult(
        userId: _reqString(j, 'user_id'),
        enrolled: j['enrolled'] == true,
        deleted: j['deleted'] == true,
      );
}

class ResetResult {
  const ResetResult({
    required this.deletedUsers,
    required this.deletedCards,
    required this.deletedFaceTemplates,
    required this.deletedAuthAttempts,
    required this.deletedAccessLogs,
    required this.deletedDevices,
    required this.keptAdmins,
  });
  final int deletedUsers;
  final int deletedCards;
  final int deletedFaceTemplates;
  final int deletedAuthAttempts;
  final int deletedAccessLogs;
  final int deletedDevices;
  final int keptAdmins;

  int get totalDeleted =>
      deletedUsers +
      deletedCards +
      deletedFaceTemplates +
      deletedAuthAttempts +
      deletedAccessLogs +
      deletedDevices;

  factory ResetResult.fromJson(Map<String, dynamic> j) {
    final deleted = j['deleted'];
    if (deleted is! Map<String, dynamic>) {
      throw const ParseFailure('Missing "deleted" in reset response');
    }
    return ResetResult(
      deletedUsers: _reqInt(deleted, 'users'),
      deletedCards: _reqInt(deleted, 'cards'),
      deletedFaceTemplates: _reqInt(deleted, 'face_templates'),
      deletedAuthAttempts: _reqInt(deleted, 'auth_attempts'),
      deletedAccessLogs: _reqInt(deleted, 'access_logs'),
      deletedDevices: _reqInt(deleted, 'devices'),
      keptAdmins: _reqInt(j, 'kept_admins'),
    );
  }
}
