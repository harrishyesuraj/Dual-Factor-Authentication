// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/auth_flow/controller.dart';
import 'package:flutter_application_1/features/auth_flow/models.dart';
import 'package:flutter_application_1/features/auth_flow/repository.dart';
import 'package:flutter_application_1/features/auth_flow/screens/face_screen.dart';
import 'package:flutter_application_1/features/auth_flow/screens/result_screen.dart';
import 'package:flutter_application_1/features/auth_flow/screens/rfid_wait_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import '../helpers/fakes.dart';
import '../helpers/size_matrix.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

AuthFlowController _controllerFor(AuthFlowState state) {
  final controller = AuthFlowController(
    repository: MockAuthRepository(),
    camera: FakeCameraService(),
    loadSettings: () async => AppSettings.defaults(),
  );
  controller.state = state;
  return controller;
}

List<Override> _authFlowOverrides(AuthFlowState state) => [
      settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      cameraServiceProvider.overrideWithValue(FakeCameraService()),
      apiClientProvider.overrideWithValue(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
      appSettingsProvider.overrideWith((ref) async => AppSettings.defaults()),
      authFlowControllerProvider.overrideWith((ref) => _controllerFor(state)),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('overflow: face loading / camera preview placeholder',
      (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.preparingChallenge,
            sessionId: 'AUTH_1',
          )),
          child: const MaterialApp(home: FaceScreen()),
        ));
  });

  testWidgets('overflow: face active prompt', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.capturing,
            sessionId: 'AUTH_1',
            direction: 'TURN_LEFT',
            prompt: 'Turn your head to the left',
          )),
          child: const MaterialApp(home: FaceScreen()),
        ));
  });

  testWidgets('overflow: face error', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.error,
            sessionId: 'AUTH_1',
            message: 'Face verification failed. Please try again.',
          )),
          child: const MaterialApp(home: FaceScreen()),
        ));
  });

  testWidgets('overflow: face failed with attempts left', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.faceFailed,
            sessionId: 'AUTH_1',
            message: 'No face was detected. Center your face in the frame.',
            attemptsLeft: 2,
          )),
          child: const MaterialApp(home: FaceScreen()),
        ));
  });

  testWidgets('overflow: rfid wait waiting', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.awaitingCard,
            sessionId: 'AUTH_1',
          )),
          child: const MaterialApp(home: RfidWaitScreen()),
        ));
  });

  testWidgets('overflow: rfid wait countdown', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.awaitingCard,
            sessionId: 'AUTH_1',
            secondsLeft: 15,
          )),
          child: const MaterialApp(home: RfidWaitScreen()),
        ));
  });

  testWidgets('overflow: rfid wait error timeout', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.expired,
            sessionId: 'AUTH_1',
            message: 'This session expired before a card was scanned.',
          )),
          child: const MaterialApp(home: RfidWaitScreen()),
        ));
  });

  testWidgets('overflow: result granted', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.granted,
            sessionId: 'AUTH_1',
          )),
          child: const MaterialApp(home: ResultScreen()),
        ));
  });

  testWidgets('overflow: result denied', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.denied,
            sessionId: 'AUTH_1',
            message: 'Access was denied.',
          )),
          child: const MaterialApp(home: ResultScreen()),
        ));
  });

  testWidgets('overflow: result error', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _authFlowOverrides(const AuthFlowState(
            status: AuthFlowStatus.error,
            sessionId: 'AUTH_1',
            message: 'Something went wrong.',
          )),
          child: const MaterialApp(home: ResultScreen()),
        ));
  });
}
