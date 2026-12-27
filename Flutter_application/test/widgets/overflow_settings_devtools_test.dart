// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/api_client.dart';
import 'package:flutter_application_1/features/dev_tools/dev_tools_screen.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import 'package:flutter_application_1/features/settings/settings_screen.dart';
import '../helpers/fakes.dart';
import '../helpers/size_matrix.dart';

List<Override> _settingsOverrides() => [
      settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
      cameraServiceProvider.overrideWithValue(FakeCameraService()),
      apiClientProvider.overrideWithValue(ApiClient(baseUrl: 'http://127.0.0.1:8000')),
      appSettingsProvider.overrideWith((ref) async => AppSettings.defaults()),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('overflow: settings dev-tools off', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _settingsOverrides(),
          child: const MaterialApp(home: SettingsScreen()),
        ));
  });

  testWidgets('overflow: settings dev-tools on', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'show_dev_tools': true});
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _settingsOverrides(),
          child: const MaterialApp(home: SettingsScreen()),
        ));
  });

  testWidgets('overflow: dev tools default', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: _settingsOverrides(),
          child: const MaterialApp(home: DevToolsScreen()),
        ));
  });
}
