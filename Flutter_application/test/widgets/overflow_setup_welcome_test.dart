import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/features/settings/settings_repository.dart';
import '../helpers/size_matrix.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('overflow: setup wizard', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            setupCompletedProvider.overrideWith((ref) => false),
            settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
          ],
          child: const DualFactorApp(),
        ));
  });

  testWidgets('overflow: welcome', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            setupCompletedProvider.overrideWith((ref) => true),
            settingsRepositoryProvider.overrideWithValue(SettingsRepository()),
          ],
          child: const DualFactorApp(),
        ));
  });
}
