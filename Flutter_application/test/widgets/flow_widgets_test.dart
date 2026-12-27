import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/auth_flow/controller.dart';
import 'package:flutter_application_1/features/auth_flow/models.dart';
import 'package:flutter_application_1/features/auth_flow/repository.dart';
import 'package:flutter_application_1/features/auth_flow/screens/face_screen.dart';
import 'package:flutter_application_1/features/auth_flow/screens/result_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fakes.dart';

class _TestController extends AuthFlowController {
  _TestController()
      : super(
          repository:
              ApiAuthRepository(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
          camera: FakeCameraService(),
          loadSettings: () async => AppSettings.defaults(),
        );

  void forceState(AuthFlowState s) => state = s;
}

List<Override> _overrides(_TestController controller, FakeCameraService camera) => [
      setupCompletedProvider.overrideWith((ref) => true),
      authFlowControllerProvider.overrideWith((ref) => controller),
      cameraServiceProvider.overrideWithValue(camera),
      settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      apiClientProvider
          .overrideWithValue(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
      appSettingsProvider
          .overrideWith((ref) async => AppSettings.defaults()),
    ];

Widget _app(_TestController controller, FakeCameraService camera) =>
    ProviderScope(
      overrides: _overrides(controller, camera),
      child: const DualFactorApp(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'setup_completed': true});
  });

  testWidgets('Welcome validates an empty employee ID', (tester) async {
    await tester.pumpWidget(_app(_TestController(), FakeCameraService()));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Start'));
    await tester.pump();
    expect(find.text('Enter your employee ID'), findsOneWidget);
  });

  testWidgets('Settings saves and reloads values', (tester) async {
    await tester.pumpWidget(_app(_TestController(), FakeCameraService()));
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Settings'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Device ID'),
      'ESP99',
    );
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Settings saved'), findsOneWidget);

    final reloaded = await SettingsRepository().load();
    expect(reloaded.deviceId, 'ESP99');
    expect(reloaded.flipUploadedFrames, isTrue);
  });

  testWidgets('Result screen granted text', (tester) async {
    final controller = _TestController()
      ..forceState(const AuthFlowState(status: AuthFlowStatus.granted));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(controller, FakeCameraService()),
        child: const MaterialApp(home: ResultScreen()),
      ),
    );
    expect(find.text('Access granted - the device has been authorized'),
        findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('Result screen denied text uses the friendly message',
      (tester) async {
    final controller = _TestController()
      ..forceState(const AuthFlowState(
        status: AuthFlowStatus.denied,
        message: 'Your face did not match. Please try again.',
        reason: 'FACE_NOT_RECOGNISED',
      ));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(controller, FakeCameraService()),
        child: const MaterialApp(home: ResultScreen()),
      ),
    );
    expect(find.text('Access denied'), findsOneWidget);
    expect(find.text('Your face did not match. Please try again.'),
        findsOneWidget);
  });

  testWidgets('Face screen arrow follows preview mirroring', (tester) async {
    final camera = FakeCameraService(mirrored: true);
    final controller = _TestController()
      ..forceState(const AuthFlowState(
        status: AuthFlowStatus.capturing,
        prompt: 'Turn your head to YOUR LEFT',
        direction: 'TURN_LEFT',
      ));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(controller, camera),
        child: const MaterialApp(home: FaceScreen()),
      ),
    );
    var icon = tester.widget<Icon>(find.byKey(const Key('turn-arrow')));
    expect(icon.icon, Icons.arrow_back); // mirrored: own left = screen left

    camera.mirrored = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(controller, camera),
        child: const MaterialApp(home: FaceScreen()),
      ),
    );
    icon = tester.widget<Icon>(find.byKey(const Key('turn-arrow')));
    expect(icon.icon, Icons.arrow_forward); // unmirrored: reversed
  });
}
