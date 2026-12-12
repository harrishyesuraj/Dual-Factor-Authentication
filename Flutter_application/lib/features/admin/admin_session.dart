import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/failures.dart';
import 'admin_api_client.dart';
import 'admin_models.dart';

/// Auto-logout threshold when the app returns from the background.
const adminBackgroundTimeout = Duration(minutes: 5);

class AdminSessionState {
  const AdminSessionState({
    this.token,
    this.userId,
    this.employeeId,
    this.role,
    this.busy = false,
    this.message,
  });

  /// In-memory only. Never written to SharedPreferences/files/logs.
  final String? token;
  final String? userId;
  final String? employeeId;
  final String? role;
  final bool busy;
  final String? message;

  bool get isLoggedIn => token != null;

  AdminSessionState copyWith({
    String? token,
    String? userId,
    String? employeeId,
    String? role,
    bool? busy,
    String? message,
    bool clearToken = false,
    bool clearMessage = false,
  }) =>
      AdminSessionState(
        token: clearToken ? null : (token ?? this.token),
        userId: clearToken ? null : (userId ?? this.userId),
        employeeId: clearToken ? null : (employeeId ?? this.employeeId),
        role: clearToken ? null : (role ?? this.role),
        busy: busy ?? this.busy,
        message: clearMessage ? null : (message ?? this.message),
      );
}

/// Owns the admin session and the [AdminApiClient]. The token is held
/// only in [AdminSessionState] (Riverpod memory); the client reads it
/// per-request through a closure.
class AdminSessionController extends StateNotifier<AdminSessionState> {
  AdminSessionController({
    required this.client,
    DateTime Function()? clock,
    this.onSessionCleared,
  })  : _clock = clock ?? DateTime.now,
        super(const AdminSessionState());

  final AdminApiClient client;
  final DateTime Function() _clock;
  final void Function()? onSessionCleared;
  DateTime? _backgroundedAt;

  /// Read-only view of current state (for the token closure).
  AdminSessionState get currentState => state;

  Future<void> login(String employeeId, String password) async {
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final response = await client.login(employeeId, password);
      if (response.role != 'admin') {
        // Operator credentials authenticate, but are not admins: do
        // not store the token.
        state = state.copyWith(
          busy: false,
          message: 'Admin access required',
        );
        return;
      }
      _backgroundedAt = null;
      state = AdminSessionState(
        token: response.accessToken,
        userId: response.userId,
        employeeId: employeeId,
        role: response.role,
      );
    } on HttpFailure catch (e) {
      state = state.copyWith(
        busy: false,
        message: e.statusCode == 401
            ? 'Invalid employee ID or password'
            : adminErrorMessage(e),
      );
    } catch (e) {
      state = state.copyWith(busy: false, message: adminErrorMessage(e));
    }
  }

  void logout({String? message}) {
    _clear(message: message);
  }

  /// Called by the API client on any authenticated 401.
  void handleUnauthorized() {
    if (!state.isLoggedIn) return;
    _clear(message: 'Session expired. Please log in again.');
  }

  /// Called by the API client on any authenticated 403.
  void handleForbidden() {
    if (!state.isLoggedIn) return;
    _clear(message: 'Admin access required');
  }

  void _clear({String? message}) {
    _backgroundedAt = null;
    state = AdminSessionState(message: message);
    onSessionCleared?.call();
  }

  void onAppPaused() {
    if (state.isLoggedIn) {
      _backgroundedAt = _clock();
    }
  }

  void onAppResumed() {
    final at = _backgroundedAt;
    _backgroundedAt = null;
    if (!state.isLoggedIn || at == null) return;
    if (_clock().difference(at) > adminBackgroundTimeout) {
      _clear(message: 'Session expired. Please log in again.');
    }
  }

  /// Session info without the token (for tests/debugging UI only).
  AdminLoginResponse? get currentIdentityForTest {
    final s = state;
    if (s.token == null || s.userId == null || s.role == null) return null;
    return AdminLoginResponse(
      accessToken: s.token!,
      tokenType: 'bearer',
      userId: s.userId!,
      role: s.role!,
    );
  }
}
