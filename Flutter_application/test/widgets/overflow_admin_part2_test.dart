// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/enrollment_controller.dart';
import 'package:flutter_application_1/features/admin/screens/devices_screen.dart';
import 'package:flutter_application_1/features/admin/screens/face_enroll_screen.dart';
import 'package:flutter_application_1/features/admin/screens/logs_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import '../helpers/fakes.dart';
import '../helpers/size_matrix.dart';

class _MockEnrollmentController extends EnrollmentController {
  _MockEnrollmentController()
      : super(
          camera: FakeCameraService(),
          processFn: (frames, flip) async => [],
          enrollFn: (frames) async =>
              const FaceEnrollResult(userId: 'USR_1', enrolled: true),
          loadCameraSettings: () async => ('cam', false),
        );
}

List<Override> _adminOverrides() => [
  settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
  cameraServiceProvider.overrideWithValue(FakeCameraService()),
  apiClientProvider.overrideWithValue(
      ApiClient(baseUrl: 'http://127.0.0.1:8000')),
  appSettingsProvider.overrideWith((ref) async => AppSettings.defaults()),
  adminSessionControllerProvider.overrideWith((ref) => _sessionController()),
];

AdminSessionController _sessionController() {
  final session = AdminSessionController(
    client: AdminApiClient(
      baseUrlProvider: () => 'http://test:8000',
      tokenProvider: () => 'tok',
    ),
  );
  session.state = const AdminSessionState(
    token: 'tok',
    userId: 'USR_ADMIN',
    employeeId: 'ADMIN1',
    role: 'admin',
  );
  return session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'setup_completed': true});
  });

  // 1. Face enrollment - idle state
  testWidgets('overflow: face enrollment idle', (tester) async {
    final mock = _MockEnrollmentController();
    mock.state = const EnrollmentState(phase: EnrollmentPhase.idle);
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            enrollmentControllerProvider('USR_1').overrideWith((ref) => mock),
          ],
          child: const MaterialApp(
            home: Scaffold(body: FaceEnrollScreen(userId: 'USR_1')),
          ),
        ));
  });

  // 1. Face enrollment - capturing state
  testWidgets('overflow: face enrollment capturing', (tester) async {
    final mock = _MockEnrollmentController();
    mock.state = const EnrollmentState(
      phase: EnrollmentPhase.capturing,
      capturedCount: 3,
    );
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            enrollmentControllerProvider('USR_1').overrideWith((ref) => mock),
          ],
          child: const MaterialApp(
            home: Scaffold(body: FaceEnrollScreen(userId: 'USR_1')),
          ),
        ));
  });

  // 1. Face enrollment - error state
  testWidgets('overflow: face enrollment error', (tester) async {
    final mock = _MockEnrollmentController();
    mock.state = const EnrollmentState(
      phase: EnrollmentPhase.failed,
      message: 'Enrollment failed. No face detected.',
      reason: 'No face was found in the captured frames.',
    );
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            enrollmentControllerProvider('USR_1').overrideWith((ref) => mock),
          ],
          child: const MaterialApp(
            home: Scaffold(body: FaceEnrollScreen(userId: 'USR_1')),
          ),
        ));
  });

  // 2. Devices screen - loaded state
  testWidgets('overflow: devices loaded', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminDevicesProvider.overrideWith((ref) async => DeviceListPage([
              DeviceInfo(
                deviceId: 'ESP32_001',
                name: 'Main Entrance',
                status: 'active',
                online: true,
                lastSeen: '2026-01-15T10:30:00+00:00',
                lastRelayState: 'closed',
                lastIp: '192.168.1.50',
              ),
              DeviceInfo(
                deviceId: 'ESP32_002',
                name: 'Side Door',
                status: 'disabled',
                online: false,
              ),
            ], 2)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DevicesScreen()),
          ),
        ));
  });

  // 2. Devices screen - empty state
  testWidgets('overflow: devices empty', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminDevicesProvider.overrideWith((ref) async =>
                const DeviceListPage([], 0)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DevicesScreen()),
          ),
        ));
  });

  // 2. Devices screen - error state
  testWidgets('overflow: devices error', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminDevicesProvider.overrideWith((ref) async =>
                throw Exception('server error')),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DevicesScreen()),
          ),
        ));
  });

  // 3. Logs screen - loaded state
  testWidgets('overflow: logs loaded', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminUsersProvider.overrideWith((ref) async => [
              AdminUser(
                userId: 'USR_1',
                employeeId: 'E001',
                name: 'Ada Operator',
                role: 'operator',
                status: 'active',
                createdAt: '2026-01-01T00:00:00+00:00',
              ),
            ]),
            adminDevicesProvider.overrideWith((ref) async => DeviceListPage([
              DeviceInfo(
                deviceId: 'ESP32_001',
                name: 'Main Entrance',
                status: 'active',
                online: true,
              ),
            ], 1)),
            adminLogsProvider(const LogsQuery()).overrideWith((ref) async =>
                LogPage([
                  AccessLogEntry(
                    id: 1,
                    timestamp: '2026-01-15T10:30:00+00:00',
                    result: 'GRANTED',
                    reason: null,
                    userId: 'USR_1',
                    deviceId: 'ESP32_001',
                    sessionId: 'S1',
                    cardUid: 'A1B2C3D4',
                    faceResult: 'PASS',
                    rfidResult: 'PASS',
                    sourceIp: '192.168.1.50',
                  ),
                ], 100, 50, 0),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: LogsScreen()),
          ),
        ));
  });

  // 3. Logs screen - empty state
  testWidgets('overflow: logs empty', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminUsersProvider.overrideWith((ref) async => []),
            adminDevicesProvider.overrideWith((ref) async =>
                const DeviceListPage([], 0)),
            adminLogsProvider(const LogsQuery()).overrideWith((ref) async =>
                const LogPage([], 0, 50, 0),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: LogsScreen()),
          ),
        ));
  });

  // 3. Logs screen - error state
  testWidgets('overflow: logs error', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            ..._adminOverrides(),
            adminUsersProvider.overrideWith((ref) async => const <AdminUser>[]),
            adminDevicesProvider.overrideWith((ref) async =>
                const DeviceListPage([], 0)),
            adminLogsProvider(const LogsQuery()).overrideWith((ref) async =>
                throw Exception('server error')),
          ],
          child: const MaterialApp(
            home: Scaffold(body: LogsScreen()),
          ),
        ));
  });
}
