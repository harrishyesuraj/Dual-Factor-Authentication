import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart' show apiClientProvider;
import 'admin_api_client.dart';
import 'admin_models.dart';
import 'admin_session.dart';

export 'admin_session.dart';

/// Query object for the logs provider (value equality required for
/// family caching).
class LogsQuery {
  const LogsQuery({
    this.userId,
    this.deviceId,
    this.result,
    this.reason,
    this.limit = 50,
    this.offset = 0,
  });
  final String? userId;
  final String? deviceId;
  final String? result;
  final String? reason;
  final int limit;
  final int offset;

  @override
  bool operator ==(Object other) =>
      other is LogsQuery &&
      other.userId == userId &&
      other.deviceId == deviceId &&
      other.result == result &&
      other.reason == reason &&
      other.limit == limit &&
      other.offset == offset;

  @override
  int get hashCode =>
      Object.hash(userId, deviceId, result, reason, limit, offset);
}

/// Bump-invalidation epoch: incremented whenever the admin session is
/// cleared so every data provider rebuilds (and returns empty while
/// logged out, without calling the API).
final adminEpochProvider = StateProvider<int>((ref) => 0);

// ---- session + client ----------------------------------------------
// The session controller is created first; the API client then reads
// the token from its state per-request (in-memory only).

final adminSessionControllerProvider =
    StateNotifierProvider<AdminSessionController, AdminSessionState>((ref) {
  late AdminSessionController controller;
  final client = AdminApiClient(
    baseUrlProvider: () => ref.read(apiClientProvider).baseUrl,
    tokenProvider: () => controller.currentState.token,
    onUnauthorized: () => controller.handleUnauthorized(),
    onForbidden: () => controller.handleForbidden(),
  );
  controller = AdminSessionController(
    client: client,
    onSessionCleared: () {
      ref.read(adminEpochProvider.notifier).state++;
    },
  );
  ref.onDispose(client.dispose);
  return controller;
});

final adminClientProvider = Provider<AdminApiClient>(
  (ref) => ref.watch(adminSessionControllerProvider.notifier).client,
);

bool _loggedIn(Ref ref) =>
    ref.watch(adminSessionControllerProvider).isLoggedIn;

final adminUsersProvider = FutureProvider<List<AdminUser>>((ref) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) return const [];
  final page = await ref.read(adminClientProvider).listUsers();
  return page.items;
});

final adminUserDetailProvider =
    FutureProvider.family<AdminUser, String>((ref, userId) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) {
    throw StateError('not logged in');
  }
  return ref.read(adminClientProvider).getUser(userId);
});

final adminUserCardsProvider =
    FutureProvider.family<CardListPage, String>((ref, userId) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) return const CardListPage([], 0);
  return ref.read(adminClientProvider).listCards(userId);
});

final adminDevicesProvider = FutureProvider<DeviceListPage>((ref) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) return const DeviceListPage([], 0);
  return ref.read(adminClientProvider).listDevices();
});

final adminFaceStatusProvider =
    FutureProvider.family<FaceEnrollmentStatus, String>((ref, userId) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) {
    return FaceEnrollmentStatus(userId: userId, enrolled: false);
  }
  return ref.read(adminClientProvider).faceStatus(userId);
});

final adminLogsProvider =
    FutureProvider.family<LogPage, LogsQuery>((ref, query) async {
  ref.watch(adminEpochProvider);
  if (!_loggedIn(ref)) return const LogPage([], 0, 50, 0);
  return ref.read(adminClientProvider).listLogs(
        userId: query.userId,
        deviceId: query.deviceId,
        result: query.result,
        reason: query.reason,
        limit: query.limit,
        offset: query.offset,
      );
});
